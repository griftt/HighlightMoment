use std::path::{Path, PathBuf};

use ort::session::Session;
use ort::value::TensorRef;

use crate::geometry::{Point, Rect};
use crate::inference::{create_ort_session, ExecutionProviderKind};
use crate::models::VideoAnalysisError;
use crate::preprocess::letterbox_rgb_to_nchw;
use crate::shooter_grouping::algorithms::{
    PoseDetection, PoseKeypoint, ShooterClusterer, SimpleIoUTracker,
};
use crate::shooter_grouping::mask::{
    apply_mask_neutral_gray, crop_rgb, decode_yolo_seg_person_masks, flip_rgb_horizontal,
    measure_center_instance_quality, resize_rgb_stretch_to_nchw, select_center_instance,
    CenterInstanceQuality, InstanceMask, RgbImage,
};

/// Paths to all ONNX models used by the serial shooter-grouping pipeline.
#[derive(Debug, Clone)]
pub struct ShooterModelPaths {
    pub detector: PathBuf,
    pub pose: PathBuf,
    pub seg: PathBuf,
    pub osnet: PathBuf,
    pub dinov2: Option<PathBuf>,
}

impl ShooterModelPaths {
    pub fn from_artifacts_dir(dir: impl AsRef<Path>, use_fp16: bool) -> Self {
        let dir = dir.as_ref();
        let suffix = if use_fp16 { "fp16" } else { "fp32" };
        let dinov2_path = dir.join(format!("dinov2_vits14_{suffix}.onnx"));
        Self {
            detector: dir.join(format!("yolo26s_4cls_v2_{suffix}.onnx")),
            pose: dir.join(format!("yolo11n_pose_{suffix}.onnx")),
            seg: dir.join(format!("yolo11n_seg_384_{suffix}.onnx")),
            osnet: dir.join(format!("osnet_x1_0_msmt17_{suffix}.onnx")),
            dinov2: dinov2_path.exists().then_some(dinov2_path),
        }
    }
}

/// ONNX YOLO11n-Pose estimator (`[1, 3, 640, 640]` stretch -> `[1, 56, 8400]`).
pub struct OnnxPoseEstimator {
    session: Session,
    active_ep: ExecutionProviderKind,
    input_buf: Vec<f32>,
}

impl OnnxPoseEstimator {
    pub const INPUT_SIZE: usize = 640;

    pub fn from_file(
        path: impl AsRef<Path>,
        preferred_ep: ExecutionProviderKind,
        intra_threads: usize,
    ) -> Result<Self, VideoAnalysisError> {
        let (session, active_ep) = create_ort_session(path.as_ref(), preferred_ep, intra_threads)?;
        Ok(Self {
            session,
            active_ep,
            input_buf: vec![0.0_f32; 3 * Self::INPUT_SIZE * Self::INPUT_SIZE],
        })
    }

    pub fn active_ep(&self) -> ExecutionProviderKind {
        self.active_ep
    }

    pub fn detect(
        &mut self,
        rgb: &[u8],
        width: usize,
        height: usize,
        conf_threshold: f32,
        iou_threshold: f64,
    ) -> Result<Vec<PoseDetection>, VideoAnalysisError> {
        resize_rgb_stretch_to_nchw(
            rgb,
            width,
            height,
            Self::INPUT_SIZE,
            Self::INPUT_SIZE,
            &mut self.input_buf,
        );

        let tensor = TensorRef::from_array_view((
            [1usize, 3, Self::INPUT_SIZE, Self::INPUT_SIZE],
            self.input_buf.as_slice(),
        ))
        .map_err(|e| VideoAnalysisError::Unknown(format!("pose tensor error: {e}")))?;

        let outputs = self
            .session
            .run(ort::inputs![tensor])
            .map_err(|e| VideoAnalysisError::Unknown(format!("pose inference failed: {e}")))?;

        let (shape, data) = outputs[0]
            .try_extract_tensor::<f32>()
            .map_err(|e| VideoAnalysisError::Unknown(format!("pose output extract failed: {e}")))?;

        let dims: Vec<usize> = shape.iter().map(|&d| d.max(0) as usize).collect();
        Ok(parse_yolo_pose_output(
            data,
            &dims,
            Self::INPUT_SIZE as f64,
            conf_threshold,
            iou_threshold,
        ))
    }

    /// Runs zoomed-in ROI Pose around `ball_center` and remaps keypoints/boxes back to full `[0, 1]`.
    pub fn detect_roi(
        &mut self,
        rgb: &[u8],
        width: usize,
        height: usize,
        ball_center: Point,
    ) -> Result<Vec<PoseDetection>, VideoAnalysisError> {
        let roi_w = 0.42;
        let roi_h = 0.56;
        let min_x = (ball_center.x - roi_w * 0.5).clamp(0.0, 1.0 - roi_w);
        let min_y = (ball_center.y - roi_h * 0.40).clamp(0.0, 1.0 - roi_h);
        let roi = Rect::new(min_x, min_y, roi_w, roi_h);

        let Some(crop) = crop_rgb(rgb, width, height, roi) else {
            return Ok(Vec::new());
        };
        if crop.width < 32 || crop.height < 32 {
            return Ok(Vec::new());
        }

        let local = self.detect(&crop.data, crop.width, crop.height, 0.20, 0.45)?;
        let mapped = local
            .into_iter()
            .map(|pose| {
                let mapped_box = Rect::new(
                    roi.min_x() + pose.box_rect.min_x() * roi.width,
                    roi.min_y() + pose.box_rect.min_y() * roi.height,
                    pose.box_rect.width * roi.width,
                    pose.box_rect.height * roi.height,
                );
                let mapped_kpts = pose
                    .keypoints
                    .into_iter()
                    .map(|kp| {
                        if kp.x > 0.0 || kp.y > 0.0 {
                            PoseKeypoint::new(
                                roi.min_x() + kp.x * roi.width,
                                roi.min_y() + kp.y * roi.height,
                                kp.conf,
                            )
                        } else {
                            kp
                        }
                    })
                    .collect();
                PoseDetection {
                    box_rect: mapped_box,
                    confidence: pose.confidence,
                    keypoints: mapped_kpts,
                }
            })
            .collect();
        Ok(mapped)
    }
}

pub fn parse_yolo_pose_output(
    data: &[f32],
    shape: &[usize],
    input_size: f64,
    conf_threshold: f32,
    iou_threshold: f64,
) -> Vec<PoseDetection> {
    if shape.len() < 3 || shape[1] < 56 || shape[2] == 0 {
        return Vec::new();
    }
    let channels = shape[1];
    let num_anchors = shape[2];
    if data.len() < channels * num_anchors {
        return Vec::new();
    }

    let mut raw = Vec::new();
    for a in 0..num_anchors {
        let conf = data[4 * num_anchors + a];
        if conf < conf_threshold {
            continue;
        }
        let cx = f64::from(data[a]) / input_size;
        let cy = f64::from(data[num_anchors + a]) / input_size;
        let bw = f64::from(data[2 * num_anchors + a]) / input_size;
        let bh = f64::from(data[3 * num_anchors + a]) / input_size;
        let rect = Rect::new(
            (cx - bw * 0.5).max(0.0),
            (cy - bh * 0.5).max(0.0),
            bw.min(1.0),
            bh.min(1.0),
        );

        let mut keypoints = Vec::with_capacity(17);
        for k in 0..17 {
            let base = 5 + k * 3;
            let kx = f64::from(data[base * num_anchors + a]) / input_size;
            let ky = f64::from(data[(base + 1) * num_anchors + a]) / input_size;
            let kc = data[(base + 2) * num_anchors + a];
            keypoints.push(PoseKeypoint::new(kx, ky, kc));
        }

        raw.push(PoseDetection {
            box_rect: rect,
            confidence: conf,
            keypoints,
        });
    }

    raw.sort_by(|a, b| b.confidence.total_cmp(&a.confidence));
    let mut kept: Vec<PoseDetection> = Vec::new();
    for cand in raw {
        if !kept
            .iter()
            .any(|k| SimpleIoUTracker::iou(k.box_rect, cand.box_rect) > iou_threshold)
        {
            kept.push(cand);
        }
    }
    kept
}

/// ONNX YOLO11n-seg-384 person instance segmenter replacing Apple Vision `PersonMaskHelper`.
pub struct OnnxPersonSegmenter {
    session: Session,
    active_ep: ExecutionProviderKind,
    input_buf: Vec<f32>,
}

impl OnnxPersonSegmenter {
    pub const INPUT_SIZE: usize = 384;

    pub fn from_file(
        path: impl AsRef<Path>,
        preferred_ep: ExecutionProviderKind,
        intra_threads: usize,
    ) -> Result<Self, VideoAnalysisError> {
        let (session, active_ep) = create_ort_session(path.as_ref(), preferred_ep, intra_threads)?;
        Ok(Self {
            session,
            active_ep,
            input_buf: vec![0.0_f32; 3 * Self::INPUT_SIZE * Self::INPUT_SIZE],
        })
    }

    pub fn active_ep(&self) -> ExecutionProviderKind {
        self.active_ep
    }

    pub fn segment_instances(&mut self, crop: &RgbImage) -> Result<Vec<InstanceMask>, VideoAnalysisError> {
        let lb = letterbox_rgb_to_nchw(
            &crop.data,
            crop.width,
            crop.height,
            None,
            Self::INPUT_SIZE,
            Self::INPUT_SIZE,
            &mut self.input_buf,
        );
        let tensor = TensorRef::from_array_view((
            [1usize, 3, Self::INPUT_SIZE, Self::INPUT_SIZE],
            self.input_buf.as_slice(),
        ))
        .map_err(|e| VideoAnalysisError::Unknown(format!("seg tensor error: {e}")))?;

        let outputs = self
            .session
            .run(ort::inputs![tensor])
            .map_err(|e| VideoAnalysisError::Unknown(format!("seg inference failed: {e}")))?;

        let (det_shape, det_data) = outputs[0]
            .try_extract_tensor::<f32>()
            .map_err(|e| VideoAnalysisError::Unknown(format!("seg det extract failed: {e}")))?;
        let (proto_shape, proto_data) = outputs[1]
            .try_extract_tensor::<f32>()
            .map_err(|e| VideoAnalysisError::Unknown(format!("seg proto extract failed: {e}")))?;

        let det_dims: Vec<usize> = det_shape.iter().map(|&d| d.max(0) as usize).collect();
        let proto_dims: Vec<usize> = proto_shape.iter().map(|&d| d.max(0) as usize).collect();

        Ok(decode_yolo_seg_person_masks(
            det_data,
            &det_dims,
            proto_data,
            &proto_dims,
            &lb,
            0.25,
            0.45,
        ))
    }

    /// Applies center-person instance mask and returns `(masked_crop, quality)`.
    pub fn apply_center_mask(
        &mut self,
        crop: &RgbImage,
    ) -> Result<Option<(RgbImage, CenterInstanceQuality)>, VideoAnalysisError> {
        let instances = self.segment_instances(crop)?;
        let Some(chosen_idx) = select_center_instance(&instances) else {
            return Ok(None);
        };
        let Some(quality) = measure_center_instance_quality(&instances) else {
            return Ok(None);
        };
        let masked = apply_mask_neutral_gray(crop, &instances[chosen_idx]);
        Ok(Some((masked, quality)))
    }
}

/// ONNX OSNet x1.0 MSMT17 ReID extractor (`[1, 3, 256, 128]` stretch -> `[1, 512]`) with horizontal flip TTA.
pub struct OnnxOsnetExtractor {
    session: Session,
    active_ep: ExecutionProviderKind,
    input_buf: Vec<f32>,
}

impl OnnxOsnetExtractor {
    pub const INPUT_W: usize = 128;
    pub const INPUT_H: usize = 256;

    pub fn from_file(
        path: impl AsRef<Path>,
        preferred_ep: ExecutionProviderKind,
        intra_threads: usize,
    ) -> Result<Self, VideoAnalysisError> {
        let (session, active_ep) = create_ort_session(path.as_ref(), preferred_ep, intra_threads)?;
        Ok(Self {
            session,
            active_ep,
            input_buf: vec![0.0_f32; 3 * Self::INPUT_W * Self::INPUT_H],
        })
    }

    pub fn active_ep(&self) -> ExecutionProviderKind {
        self.active_ep
    }

    fn run_single(&mut self, crop: &RgbImage) -> Result<Vec<f32>, VideoAnalysisError> {
        resize_rgb_stretch_to_nchw(
            &crop.data,
            crop.width,
            crop.height,
            Self::INPUT_W,
            Self::INPUT_H,
            &mut self.input_buf,
        );
        let tensor = TensorRef::from_array_view((
            [1usize, 3, Self::INPUT_H, Self::INPUT_W],
            self.input_buf.as_slice(),
        ))
        .map_err(|e| VideoAnalysisError::Unknown(format!("osnet tensor error: {e}")))?;

        let outputs = self
            .session
            .run(ort::inputs![tensor])
            .map_err(|e| VideoAnalysisError::Unknown(format!("osnet inference failed: {e}")))?;

        let (_, data) = outputs[0]
            .try_extract_tensor::<f32>()
            .map_err(|e| VideoAnalysisError::Unknown(format!("osnet output extract failed: {e}")))?;
        Ok(ShooterClusterer::l2_normalize(data))
    }

    /// Extracts L2-normalized 512-d embedding with horizontal-flip TTA.
    pub fn extract_tta(&mut self, crop: &RgbImage) -> Result<Vec<f32>, VideoAnalysisError> {
        let v_orig = self.run_single(crop)?;
        let flipped = flip_rgb_horizontal(crop);
        let v_flip = self.run_single(&flipped)?;
        Ok(ShooterClusterer::average_and_normalize(&[v_orig, v_flip]))
    }
}

/// ONNX DINOv2-Small (ViT-S/14) foundation ReID extractor (`[1, 3, 224, 224]` stretch -> `[1, 768]`).
pub struct OnnxDinov2Extractor {
    session: Session,
    active_ep: ExecutionProviderKind,
    input_buf: Vec<f32>,
}

impl OnnxDinov2Extractor {
    pub const INPUT_SIZE: usize = 224;

    pub fn from_file(
        path: impl AsRef<Path>,
        preferred_ep: ExecutionProviderKind,
        intra_threads: usize,
    ) -> Result<Self, VideoAnalysisError> {
        let (session, active_ep) = create_ort_session(path.as_ref(), preferred_ep, intra_threads)?;
        Ok(Self {
            session,
            active_ep,
            input_buf: vec![0.0_f32; 3 * Self::INPUT_SIZE * Self::INPUT_SIZE],
        })
    }

    pub fn active_ep(&self) -> ExecutionProviderKind {
        self.active_ep
    }

    pub fn extract(&mut self, crop: &RgbImage) -> Result<Vec<f32>, VideoAnalysisError> {
        resize_rgb_stretch_to_nchw(
            &crop.data,
            crop.width,
            crop.height,
            Self::INPUT_SIZE,
            Self::INPUT_SIZE,
            &mut self.input_buf,
        );
        let tensor = TensorRef::from_array_view((
            [1usize, 3, Self::INPUT_SIZE, Self::INPUT_SIZE],
            self.input_buf.as_slice(),
        ))
        .map_err(|e| VideoAnalysisError::Unknown(format!("dinov2 tensor error: {e}")))?;

        let outputs = self
            .session
            .run(ort::inputs![tensor])
            .map_err(|e| VideoAnalysisError::Unknown(format!("dinov2 inference failed: {e}")))?;

        let (_, data) = outputs[0]
            .try_extract_tensor::<f32>()
            .map_err(|e| VideoAnalysisError::Unknown(format!("dinov2 output extract failed: {e}")))?;
        Ok(ShooterClusterer::l2_normalize(data))
    }
}
