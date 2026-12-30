use std::collections::BTreeSet;

use serde::{Deserialize, Serialize};

use crate::geometry::Rect;
use crate::models::{DetectedObject, VideoAnalysisError};
use crate::pipeline::RgbFrameView;

/// Hardware / CPU execution provider selection.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ExecutionProviderKind {
    Auto,
    Cpu,
    CoreMl,
    DirectMl,
    Nnapi,
    Xnnpack,
}

impl ExecutionProviderKind {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Auto => "auto",
            Self::Cpu => "cpu",
            Self::CoreMl => "coreml",
            Self::DirectMl => "directml",
            Self::Nnapi => "nnapi",
            Self::Xnnpack => "xnnpack",
        }
    }
}

/// Probe result for a single execution provider on the current build/platform.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EpInfo {
    pub kind: ExecutionProviderKind,
    pub name: String,
    pub compiled: bool,
    pub available: bool,
}

/// Abstract object detector consumed by `GoalAnalysisPipeline`.
pub trait ObjectDetector: Send {
    fn detect(
        &mut self,
        frame: &RgbFrameView<'_>,
        roi: Option<Rect>,
        label_filter: Option<&BTreeSet<String>>,
    ) -> Result<Vec<DetectedObject>, VideoAnalysisError>;

    fn active_ep(&self) -> ExecutionProviderKind;
}

/// Probes compiled and runtime-available ONNX Runtime execution providers.
pub fn probe_execution_providers() -> Vec<EpInfo> {
    #[cfg(feature = "onnx")]
    {
        onnx_backend::probe_eps()
    }
    #[cfg(not(feature = "onnx"))]
    {
        vec![EpInfo {
            kind: ExecutionProviderKind::Cpu,
            name: "CPUExecutionProvider".to_string(),
            compiled: false,
            available: false,
        }]
    }
}

#[cfg(feature = "onnx")]
pub use onnx_backend::{OnnxDetectorOptions, OnnxGoalDetector};
#[cfg(feature = "onnx")]
pub(crate) use onnx_backend::create_ort_session;

#[cfg(feature = "onnx")]
mod onnx_backend {
    use std::collections::BTreeSet;
    use std::path::Path;
    use std::sync::OnceLock;

    use ort::ep;
    #[cfg(any(
        feature = "ep-coreml",
        feature = "ep-directml",
        feature = "ep-nnapi",
        feature = "ep-xnnpack"
    ))]
    use ort::ep::ExecutionProvider as _;
    use ort::session::builder::GraphOptimizationLevel;
    use ort::session::Session;
    use ort::value::TensorRef;

    use crate::geometry::Rect;
    use crate::inference::{EpInfo, ExecutionProviderKind, ObjectDetector};
    use crate::models::{DetectedObject, InferenceConfig, VideoAnalysisError};
    use crate::pipeline::RgbFrameView;
    use crate::preprocess::{letterbox_rgb_to_nchw, parse_yolo_output, DEFAULT_GOAL_CLASS_NAMES};

    static ORT_ENV: OnceLock<Result<ort::environment::Environment, String>> = OnceLock::new();

    fn get_ort_env() -> Result<ort::environment::Environment, VideoAnalysisError> {
        let res = ORT_ENV.get_or_init(|| {
            ort::init()
                .with_name("cliphoop")
                .build()
                .map_err(|e| e.to_string())
        });
        match res {
            Ok(env) => Ok(env.clone()),
            Err(msg) => Err(VideoAnalysisError::ModelLoadFailed(msg.clone())),
        }
    }

    pub fn probe_eps() -> Vec<EpInfo> {
        let mut eps = Vec::new();
        let cpu_avail = get_ort_env().is_ok();
        eps.push(EpInfo {
            kind: ExecutionProviderKind::Cpu,
            name: "CPUExecutionProvider".to_string(),
            compiled: true,
            available: cpu_avail,
        });

        #[cfg(feature = "ep-coreml")]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::CoreMl,
            name: ep::CoreML::NAME.to_string(),
            compiled: true,
            available: cpu_avail && ep::CoreML::is_available().unwrap_or(false),
        });
        #[cfg(not(feature = "ep-coreml"))]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::CoreMl,
            name: "CoreMLExecutionProvider".to_string(),
            compiled: false,
            available: false,
        });

        #[cfg(feature = "ep-directml")]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::DirectMl,
            name: ep::DirectML::NAME.to_string(),
            compiled: true,
            available: cpu_avail && ep::DirectML::is_available().unwrap_or(false),
        });
        #[cfg(not(feature = "ep-directml"))]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::DirectMl,
            name: "DmlExecutionProvider".to_string(),
            compiled: false,
            available: false,
        });

        #[cfg(feature = "ep-nnapi")]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::Nnapi,
            name: ep::NNAPI::NAME.to_string(),
            compiled: true,
            available: cpu_avail && ep::NNAPI::is_available().unwrap_or(false),
        });
        #[cfg(not(feature = "ep-nnapi"))]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::Nnapi,
            name: "NnapiExecutionProvider".to_string(),
            compiled: false,
            available: false,
        });

        #[cfg(feature = "ep-xnnpack")]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::Xnnpack,
            name: ep::XNNPACK::NAME.to_string(),
            compiled: true,
            available: cpu_avail && ep::XNNPACK::is_available().unwrap_or(false),
        });
        #[cfg(not(feature = "ep-xnnpack"))]
        eps.push(EpInfo {
            kind: ExecutionProviderKind::Xnnpack,
            name: "XnnpackExecutionProvider".to_string(),
            compiled: false,
            available: false,
        });

        eps
    }

    /// Options for initializing `OnnxGoalDetector`.
    #[derive(Debug, Clone)]
    pub struct OnnxDetectorOptions {
        pub inference_config: InferenceConfig,
        pub preferred_ep: ExecutionProviderKind,
        pub input_width: usize,
        pub input_height: usize,
        pub intra_threads: usize,
        pub class_names: Vec<String>,
    }

    impl Default for OnnxDetectorOptions {
        fn default() -> Self {
            let default_threads = std::thread::available_parallelism()
                .map(|n| n.get().clamp(1, 6))
                .unwrap_or(4);
            Self {
                inference_config: InferenceConfig::default(),
                preferred_ep: ExecutionProviderKind::Auto,
                input_width: 640,
                input_height: 640,
                intra_threads: default_threads,
                class_names: DEFAULT_GOAL_CLASS_NAMES
                    .iter()
                    .map(|s| (*s).to_string())
                    .collect(),
            }
        }
    }

    /// ONNX Runtime v2 goal detector supporting automatic EP probing & graceful CPU fallback.
    pub struct OnnxGoalDetector {
        session: Session,
        active_ep: ExecutionProviderKind,
        options: OnnxDetectorOptions,
        input_buf: Vec<f32>,
    }

    impl OnnxGoalDetector {
        pub fn from_file(
            model_path: impl AsRef<Path>,
            options: OnnxDetectorOptions,
        ) -> Result<Self, VideoAnalysisError> {
            let path = model_path.as_ref();
            if !path.exists() {
                return Err(VideoAnalysisError::ModelNotFound(
                    path.display().to_string(),
                ));
            }

            let (session, active_ep) =
                create_ort_session(path, options.preferred_ep, options.intra_threads)?;
            let input_buf = vec![0.0_f32; 3 * options.input_width * options.input_height];
            Ok(Self {
                session,
                active_ep,
                options,
                input_buf,
            })
        }
    }

    pub(crate) fn create_ort_session(
        model_path: &Path,
        preferred_ep: ExecutionProviderKind,
        intra_threads: usize,
    ) -> Result<(Session, ExecutionProviderKind), VideoAnalysisError> {
        if !model_path.exists() {
            return Err(VideoAnalysisError::ModelNotFound(
                model_path.display().to_string(),
            ));
        }
        let env = get_ort_env()?;
        let candidates = ep_fallback_chain(preferred_ep);
        let mut last_err = String::new();
        for ep_kind in candidates {
            match try_build_session(&env, model_path, ep_kind, intra_threads) {
                Ok(session) => return Ok((session, ep_kind)),
                Err(err) => last_err = err,
            }
        }
        Err(VideoAnalysisError::ModelLoadFailed(last_err))
    }

    fn try_build_session(
            env: &ort::environment::Environment,
            model_path: &Path,
            ep_kind: ExecutionProviderKind,
            intra_threads: usize,
        ) -> Result<Session, String> {
            let mut builder = Session::builder(env)
                .map_err(|e| e.to_string())?
                .with_optimization_level(GraphOptimizationLevel::Level3)
                .map_err(|e| e.to_string())?
                .with_intra_threads(intra_threads)
                .map_err(|e| e.to_string())?;

            match ep_kind {
                ExecutionProviderKind::Cpu | ExecutionProviderKind::Auto => {
                    builder = builder
                        .with_execution_providers([ep::CPU::default().build()])
                        .map_err(|e| e.to_string())?;
                }
                ExecutionProviderKind::CoreMl => {
                    #[cfg(feature = "ep-coreml")]
                    {
                        builder = builder
                            .with_execution_providers([
                                ep::CoreML::default()
                                    .with_model_format(ep::coreml::ModelFormat::MLProgram)
                                    .with_compute_units(ep::coreml::ComputeUnits::All)
                                    .build()
                                    .error_on_failure(),
                                ep::CPU::default().build(),
                            ])
                            .map_err(|e| e.to_string())?;
                    }
                    #[cfg(not(feature = "ep-coreml"))]
                    {
                        return Err("CoreML EP feature is not enabled in this build".to_string());
                    }
                }
                ExecutionProviderKind::DirectMl => {
                    #[cfg(feature = "ep-directml")]
                    {
                        builder = builder
                            .with_execution_providers([
                                ep::DirectML::default().build().error_on_failure(),
                                ep::CPU::default().build(),
                            ])
                            .map_err(|e| e.to_string())?;
                    }
                    #[cfg(not(feature = "ep-directml"))]
                    {
                        return Err("DirectML EP feature is not enabled in this build".to_string());
                    }
                }
                ExecutionProviderKind::Nnapi => {
                    #[cfg(feature = "ep-nnapi")]
                    {
                        builder = builder
                            .with_execution_providers([
                                ep::NNAPI::default().build().error_on_failure(),
                                ep::CPU::default().build(),
                            ])
                            .map_err(|e| e.to_string())?;
                    }
                    #[cfg(not(feature = "ep-nnapi"))]
                    {
                        return Err("NNAPI EP feature is not enabled in this build".to_string());
                    }
                }
                ExecutionProviderKind::Xnnpack => {
                    #[cfg(feature = "ep-xnnpack")]
                    {
                        builder = builder
                            .with_execution_providers([
                                ep::XNNPACK::default().build().error_on_failure(),
                                ep::CPU::default().build(),
                            ])
                            .map_err(|e| e.to_string())?;
                    }
                    #[cfg(not(feature = "ep-xnnpack"))]
                    {
                        return Err("XNNPACK EP feature is not enabled in this build".to_string());
                    }
                }
            }

        builder
            .commit_from_file(model_path)
            .map_err(|e| e.to_string())
    }

    impl ObjectDetector for OnnxGoalDetector {
        fn detect(
            &mut self,
            frame: &RgbFrameView<'_>,
            roi: Option<Rect>,
            label_filter: Option<&BTreeSet<String>>,
        ) -> Result<Vec<DetectedObject>, VideoAnalysisError> {
            let letterbox = letterbox_rgb_to_nchw(
                frame.data,
                frame.width,
                frame.height,
                roi,
                self.options.input_width,
                self.options.input_height,
                &mut self.input_buf,
            );

            let input_tensor = TensorRef::from_array_view((
                [
                    1usize,
                    3,
                    self.options.input_height,
                    self.options.input_width,
                ],
                self.input_buf.as_slice(),
            ))
            .map_err(|e| VideoAnalysisError::Unknown(format!("tensor creation failed: {e}")))?;

            let outputs = self
                .session
                .run(ort::inputs![input_tensor])
                .map_err(|e| VideoAnalysisError::Unknown(format!("onnx inference failed: {e}")))?;

            let (shape, data) = outputs[0]
                .try_extract_tensor::<f32>()
                .map_err(|e| VideoAnalysisError::Unknown(format!("output extract failed: {e}")))?;

            let dims: Vec<usize> = shape.iter().map(|&d| d.max(0) as usize).collect();
            let class_refs: Vec<&str> = self
                .options
                .class_names
                .iter()
                .map(String::as_str)
                .collect();
            let merged_filter = label_filter.or(self.options.inference_config.label_filter.as_ref());

            Ok(parse_yolo_output(
                data,
                &dims,
                &letterbox,
                &class_refs,
                &self.options.inference_config,
                merged_filter,
                Some(frame.timestamp),
            ))
        }

        fn active_ep(&self) -> ExecutionProviderKind {
            self.active_ep
        }
    }

    fn ep_fallback_chain(preferred: ExecutionProviderKind) -> Vec<ExecutionProviderKind> {
        match preferred {
            ExecutionProviderKind::Auto => vec![
                #[cfg(all(target_os = "macos", feature = "ep-coreml"))]
                ExecutionProviderKind::CoreMl,
                #[cfg(all(target_os = "windows", feature = "ep-directml"))]
                ExecutionProviderKind::DirectMl,
                #[cfg(all(target_os = "android", feature = "ep-nnapi"))]
                ExecutionProviderKind::Nnapi,
                #[cfg(all(target_os = "android", feature = "ep-xnnpack"))]
                ExecutionProviderKind::Xnnpack,
                ExecutionProviderKind::Cpu,
            ],
            ExecutionProviderKind::Cpu => vec![ExecutionProviderKind::Cpu],
            other => vec![other, ExecutionProviderKind::Cpu],
        }
    }
}
