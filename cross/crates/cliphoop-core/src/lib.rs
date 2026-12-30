pub mod export_planner;
pub mod geometry;
#[cfg(feature = "cloud-decision")]
pub mod goal_decision;
pub mod inference;
pub mod logic;
pub mod models;
pub mod net_motion;
pub mod pipeline;
pub mod preprocess;
pub mod review;
pub mod rim_mark;
pub mod shooter_grouping;
pub mod tracking;

pub use export_planner::{
    compute_vertical_9x16_framing, compute_vertical_framing, plan_merge_segments, ExportFile,
    ExportMode, ExportPlan, ExportPlanner, MergePlan, PreparedMergeSegment, VerticalFraming,
};
pub use geometry::{Point, Rect, Size};
#[cfg(feature = "cloud-decision")]
pub use goal_decision::{
    build_gemini_decision_payload, build_openai_vlm_payload, classify_http_error,
    cluster_candidate_hits, compute_rim_roi_crop, parse_gemini_decision_response,
    parse_openai_vlm_response, review_clip_window, review_output_fps, should_use_rim_roi,
    BatchReviewResult, CandidateReviewInput, CandidateReviewOutcome, DecisionHttpRequest,
    DecisionHttpResponse, DecisionTransport, GeminiDecisionClient, GoalCandidate,
    GoalDecisionAnswer, GoalDecisionCache, GoalDecisionCapabilities, GoalDecisionClient,
    GoalDecisionConfig, GoalDecisionError, GoalDecisionMedia, GoalDecisionMediaKind,
    GoalDecisionOutcome, GoalDecisionProvider, GoalDecisionRequest, GoalDecisionReviewMode,
    GoalDecisionReviewer, GoalDecisionStatus, OpenAiCompatibleClient, ReviewBatchSummary,
    ReviewClipPlan, RimDetectConfig, RimWindowScan, ScanConfig, ScanOutcome, UreqTransport,
    mark_scan_candidate, scan_dynamic_candidates, scan_fixed_candidates, scan_rim_window,
    select_stable_rim_box, GEMINI_DECISIONS_URL, GEMINI_DEFAULT_MODEL,
    GEMINI_DEFAULT_RESOLUTION, GEMINI_PROMPT_VERSION, OPENAI_DEFAULT_ENDPOINT,
    OPENAI_DEFAULT_MODEL, OPENAI_PROMPT_VERSION,
};
#[cfg(feature = "onnx")]
pub use inference::{OnnxDetectorOptions, OnnxGoalDetector};
pub use inference::{probe_execution_providers, EpInfo, ExecutionProviderKind, ObjectDetector};
pub use logic::{AnalysisLogicService, RimSource};
pub use models::{
    AnalysisEvent, AnalysisResult, BallTrackerKind, BoundingBox, CameraMode, ClipResult,
    DetectedObject, DetectionSensitivity, GoalEvidence, GoalStage2Outcome, GoalVerdict,
    InferenceConfig, VideoAnalysisConfig, VideoAnalysisError, VideoClipConfig,
};
pub use net_motion::{
    BallSighting, NetMotionDecision, NetMotionGate, NetMotionSample, NetMotionSampler,
};
pub use pipeline::{
    CancellationToken, FrameSource, GoalAnalysisPipeline, PipelineOptions, PipelineOutput,
    PipelineProgress, RgbFrameView, VideoFrame, VideoMetadata,
};
pub use preprocess::{
    apply_class_aware_nms, letterbox_rgb_to_nchw, parse_yolo_output, LetterboxParams,
    DEFAULT_GOAL_CLASS_NAMES,
};
pub use review::{
    AssignmentSnapshot, ClipNumbering, ClipSelectionStatus, HighlightClip, ManualPlayerGroup,
    PlayerAssignmentSource, ReviewAction, ReviewUndoStack, SessionNameResolver,
};
pub use rim_mark::{RimMark, RimMarkBox, RimMarkSet, RimMarkTier};
#[cfg(feature = "onnx")]
pub use shooter_grouping::{
    ClipFrameDecoder, OnnxDinov2Extractor, OnnxOsnetExtractor, OnnxPersonSegmenter,
    OnnxPoseEstimator, SerialGroupingStats, SerialShooterGroupingPipeline, ShooterModelPaths,
    StageTiming,
};
pub use shooter_grouping::{
    apply_mask_neutral_gray, crop_rgb, decode_yolo_seg_person_masks,
    extract_upper_jersey_color_fallback, flip_rgb_horizontal, measure_center_instance_quality,
    resize_rgb_stretch_to_nchw, sample_average_color, select_center_instance, BallSample,
    BallTrajectoryModel, BodyProfile, CenterInstanceQuality, ClipGroupingInput, ClusterInput,
    EnhancedReIDExtractor, InstanceMask, JerseyColorSample, LocalShooterStrategy,
    PerspectiveHeightModel, PerspectiveHeightSample, PlayerGroupingPolicy, PoseDetection,
    PoseKeypoint, RgbImage, SessionGroupingMeta, ShooterClusterer, ShooterEvent, ShooterFinder,
    ShooterGroupingConfig, ShooterGroupingItemResult, ShooterGroupingResult, ShooterPoseMatch,
    ShooterPoseScorer, ShooterSelection, ShootingMotionAnalyzer, ShootingMotionScore,
    SimpleIoUTracker, SlotInheritance, TrackedPerson, TrackedPoseSample,
};
pub use tracking::{
    make_ball_tracker, BallAxisKalman, BallKalmanFilter, BallTrackState, BallTracker,
    ByteTrackBallTracker, LegacyBallTracker, OCSortBallTracker,
};

pub const CORE_VERSION: &str = env!("CARGO_PKG_VERSION");
