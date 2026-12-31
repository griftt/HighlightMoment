mod decision;
mod estimate;
mod export;
mod ffmpeg;
mod frame;
mod jobs;
mod models;

use std::collections::{BTreeSet, HashMap};
use std::path::{Path, PathBuf};

use clap::{Args, Parser, Subcommand, ValueEnum};
use cliphoop_core::goal_decision::{
    mark_scan_candidate, scan_dynamic_candidates, scan_fixed_candidates, scan_rim_window,
    select_stable_rim_box, GoalCandidate, GoalDecisionConfig, GoalDecisionProvider,
    RimDetectConfig, ScanConfig, DEFAULT_BALL_CONFIDENCE_THRESHOLD, DEFAULT_CLIP_HEIGHT,
    DEFAULT_CONCURRENCY, DEFAULT_CONFIRM_THRESHOLD, DEFAULT_CROP_MARGIN_X, DEFAULT_CROP_MARGIN_Y,
    DEFAULT_MAX_ATTEMPTS, DEFAULT_MAX_CANDIDATES, DEFAULT_POST_SECONDS, DEFAULT_PRE_SECONDS,
    DEFAULT_REVIEW_THRESHOLD, DEFAULT_SAMPLE_FPS, DEFAULT_TIMEOUT_SECS, DEFAULT_TRIGGER_MARGIN_X,
    DEFAULT_TRIGGER_MARGIN_Y,
};
use cliphoop_core::{
    probe_execution_providers, AnalysisEvent, CameraMode, ClipGroupingInput, ClusterInput,
    DetectionSensitivity, EpInfo, ExecutionProviderKind, FrameSource, GoalAnalysisPipeline,
    GoalEvidence, GoalVerdict, InferenceConfig, LocalShooterStrategy, ObjectDetector,
    OnnxDetectorOptions, OnnxGoalDetector, PipelineOptions, Point, Rect, RimMarkBox,
    SerialShooterGroupingPipeline, ShooterClusterer, ShooterGroupingConfig, ShooterModelPaths,
    VideoAnalysisConfig, CORE_VERSION,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::decision::{
    event_ai_info_from_outcome, local_status_str, resolve_api_key, run_cloud_decision_review,
    run_cloud_decision_review_clips, should_emit_reviewed_event, EventAiDecisionInfo,
    ReviewClipSource, ScanReport,
};
use crate::ffmpeg::{FfmpegClipDecoder, FfmpegDecodeOptions, HwAccelMode};

#[derive(Debug, Parser)]
#[command(
    name = "cliphoop",
    version,
    about = "ClipHoop cross-platform basketball highlight analysis CLI"
)]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliCameraMode {
    Fixed,
    Dynamic,
}

impl From<CliCameraMode> for CameraMode {
    fn from(v: CliCameraMode) -> Self {
        match v {
            CliCameraMode::Fixed => Self::Fixed,
            CliCameraMode::Dynamic => Self::Dynamic,
        }
    }
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliSensitivity {
    Strict,
    Balanced,
    HighRecall,
}

impl From<CliSensitivity> for DetectionSensitivity {
    fn from(v: CliSensitivity) -> Self {
        match v {
            CliSensitivity::Strict => Self::Strict,
            CliSensitivity::Balanced => Self::Balanced,
            CliSensitivity::HighRecall => Self::HighRecall,
        }
    }
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliEp {
    Auto,
    Cpu,
    Coreml,
    Directml,
    Nnapi,
    Xnnpack,
}

impl From<CliEp> for ExecutionProviderKind {
    fn from(v: CliEp) -> Self {
        match v {
            CliEp::Auto => Self::Auto,
            CliEp::Cpu => Self::Cpu,
            CliEp::Coreml => Self::CoreMl,
            CliEp::Directml => Self::DirectMl,
            CliEp::Nnapi => Self::Nnapi,
            CliEp::Xnnpack => Self::Xnnpack,
        }
    }
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliHwAccel {
    Auto,
    None,
    Videotoolbox,
    D3d11va,
    Vaapi,
}

impl From<CliHwAccel> for HwAccelMode {
    fn from(v: CliHwAccel) -> Self {
        match v {
            CliHwAccel::Auto => Self::Auto,
            CliHwAccel::None => Self::None,
            CliHwAccel::Videotoolbox => Self::VideoToolbox,
            CliHwAccel::D3d11va => Self::D3d11va,
            CliHwAccel::Vaapi => Self::Vaapi,
        }
    }
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliStrategy {
    Standard,
    MaskDebackground,
    ClipMaskTracking,
    TeamUniform,
}

impl From<CliStrategy> for LocalShooterStrategy {
    fn from(v: CliStrategy) -> Self {
        match v {
            CliStrategy::Standard => Self::Standard,
            CliStrategy::MaskDebackground => Self::MaskDebackground,
            CliStrategy::ClipMaskTracking => Self::ClipMaskTracking,
            CliStrategy::TeamUniform => Self::TeamUniform,
        }
    }
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliPrecision {
    Fp16,
    Fp32,
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliAspect {
    Original,
    #[value(name = "vertical-9x16", alias = "vertical9x16")]
    Vertical9x16,
}

impl From<CliAspect> for export::MergeAspect {
    fn from(v: CliAspect) -> Self {
        match v {
            CliAspect::Original => Self::Original,
            CliAspect::Vertical9x16 => Self::Vertical9x16,
        }
    }
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliAiProvider {
    Gemini,
    Openai,
}

impl From<CliAiProvider> for GoalDecisionProvider {
    fn from(v: CliAiProvider) -> Self {
        match v {
            CliAiProvider::Gemini => Self::Gemini,
            CliAiProvider::Openai => Self::OpenAi,
        }
    }
}

#[derive(Debug, Clone, Copy, ValueEnum)]
enum CliAiResolution {
    High,
    Low,
}

impl CliAiResolution {
    const fn as_str(self) -> &'static str {
        match self {
            Self::High => "high",
            Self::Low => "low",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, ValueEnum)]
enum CliAiMode {
    /// Local detection first, then cloud review of local candidates
    Review,
    /// Wide-recall 8 fps ball scan + auto rim locate, then cloud adjudicates all candidates
    Scan,
}

impl CliAiMode {
    const fn as_str(self) -> &'static str {
        match self {
            Self::Review => "review",
            Self::Scan => "scan",
        }
    }
}

#[derive(Debug, Args)]
struct AnalyzeArgs {
    /// Path to input video file
    #[arg(long)]
    video: PathBuf,
    /// Path to ONNX goal detector model (defaults to cross/models/artifacts or OS cache dir)
    #[arg(long)]
    model: Option<PathBuf>,
    /// Camera mode
    #[arg(long, value_enum, default_value_t = CliCameraMode::Fixed)]
    mode: CliCameraMode,
    /// Detection sensitivity preset
    #[arg(long, value_enum, default_value_t = CliSensitivity::HighRecall)]
    sensitivity: CliSensitivity,
    /// ONNX execution provider preference
    #[arg(long, value_enum, default_value_t = CliEp::Auto)]
    ep: CliEp,
    /// FFmpeg hardware acceleration mode (falls back to CPU automatically)
    #[arg(long, value_enum, default_value_t = CliHwAccel::Auto)]
    hwaccel: CliHwAccel,
    /// Max FFmpeg decode threads (default 4)
    #[arg(long, default_value_t = 4)]
    ffmpeg_threads: usize,
    /// Rotate input video 180 degrees (for upside-down action camera footage)
    #[arg(long)]
    rotate180: bool,
    /// Optional analysis start time in seconds
    #[arg(long)]
    start: Option<f64>,
    /// Optional analysis end time in seconds
    #[arg(long)]
    end: Option<f64>,
    /// Frame skip interval (default 3)
    #[arg(long, default_value_t = 3)]
    frame_skip: usize,
    /// Calibration sample frames (default 30 for fixed, capped at 3 for dynamic)
    #[arg(long, default_value_t = 30)]
    calibration_frames: usize,
    /// Detection confidence threshold
    #[arg(long, default_value_t = 0.15)]
    conf: f32,
    /// Manual normalized rim box as "x,y,w,h"
    #[arg(long)]
    rim_box: Option<String>,
    /// Emit ambiguous goals in addition to confirmed made goals
    #[arg(long)]
    emit_ambiguous: bool,
    /// Intra-op CPU threads for ONNX Runtime
    #[arg(long)]
    threads: Option<usize>,
    /// Enable optional cloud AI decision review on on-device suspected goal candidates
    #[arg(long)]
    ai_decision: bool,
    /// Cloud AI mode when --ai-decision is enabled: review (local-first + cloud review) or scan (wide-recall ball scan -> cloud adjudication)
    #[arg(long, value_enum, default_value_t = CliAiMode::Review)]
    ai_mode: CliAiMode,
    /// Scan mode: sampled ball-scan frame rate (default 8.0)
    #[arg(long, default_value_t = DEFAULT_SAMPLE_FPS)]
    ai_scan_fps: f64,
    /// Scan mode: trigger zone horizontal margin around the rim box in rim widths (default 2.5)
    #[arg(long, default_value_t = DEFAULT_TRIGGER_MARGIN_X)]
    ai_scan_trigger_margin_x: f64,
    /// Scan mode: trigger zone vertical margin around the rim box in rim heights (default 3.0)
    #[arg(long, default_value_t = DEFAULT_TRIGGER_MARGIN_Y)]
    ai_scan_trigger_margin_y: f64,
    /// Scan mode: fixed-camera crop horizontal margin around the rim box in rim widths (default 4.0)
    #[arg(long, default_value_t = DEFAULT_CROP_MARGIN_X)]
    ai_scan_crop_margin_x: f64,
    /// Scan mode: fixed-camera crop vertical margin around the rim box in rim heights (default 5.0)
    #[arg(long, default_value_t = DEFAULT_CROP_MARGIN_Y)]
    ai_scan_crop_margin_y: f64,
    /// Scan mode: cluster ball hits separated by at most this many seconds (default 2.5)
    #[arg(long, default_value_t = cliphoop_core::goal_decision::DEFAULT_CLUSTER_GAP)]
    ai_scan_cluster_gap: f64,
    /// Scan mode: max span of one clustered candidate in seconds (default 3.5)
    #[arg(long, default_value_t = cliphoop_core::goal_decision::DEFAULT_MAX_CLUSTER_SPAN)]
    ai_scan_max_cluster_span: f64,
    /// Scan mode: min basketball detection confidence to trigger a hit (default 0.15)
    #[arg(long, default_value_t = DEFAULT_BALL_CONFIDENCE_THRESHOLD)]
    ai_scan_ball_conf: f64,
    /// Cloud decision provider (gemini for Decision 2 video clips, openai for multi-frame VLM)
    #[arg(long, value_enum, default_value_t = CliAiProvider::Gemini)]
    ai_provider: CliAiProvider,
    /// API key for cloud decision provider (defaults to GEMINI_API_KEY or OPENAI_API_KEY)
    #[arg(long)]
    api_key: Option<String>,
    /// Path to a UTF-8 file containing the cloud decision API key
    #[arg(long)]
    ai_api_key_file: Option<PathBuf>,
    /// Cloud decision model override (defaults to gemini-decision-2 or gpt-4o-mini)
    #[arg(long)]
    ai_model: Option<String>,
    /// Custom endpoint URL for Gemini Decision or OpenAI-compatible VLM gateway
    #[arg(long)]
    ai_base_url: Option<String>,
    /// Gemini Decision 2 video resolution (high or low)
    #[arg(long, value_enum, default_value_t = CliAiResolution::High)]
    ai_resolution: CliAiResolution,
    /// Seconds before candidate timestamp for review clip window (default 3.0)
    #[arg(long, default_value_t = DEFAULT_PRE_SECONDS)]
    ai_clip_pre: f64,
    /// Seconds after candidate timestamp for review clip window (default 3.0)
    #[arg(long, default_value_t = DEFAULT_POST_SECONDS)]
    ai_clip_post: f64,
    /// Max height for full-frame review clips (default 1080)
    #[arg(long, default_value_t = DEFAULT_CLIP_HEIGHT)]
    ai_clip_height: usize,
    /// Number of keyframes extracted per candidate for OpenAI-compatible VLM (default 6)
    #[arg(long, default_value_t = 6)]
    ai_frames: usize,
    /// Cloud decision confirmation probability threshold (default 0.85)
    #[arg(long, default_value_t = DEFAULT_CONFIRM_THRESHOLD)]
    ai_confirm_threshold: f64,
    /// Cloud decision review probability threshold (default 0.45)
    #[arg(long, default_value_t = DEFAULT_REVIEW_THRESHOLD)]
    ai_review_threshold: f64,
    /// Max concurrent cloud decision requests (default 4)
    #[arg(long, default_value_t = DEFAULT_CONCURRENCY)]
    ai_concurrency: usize,
    /// Max on-device candidates forwarded to cloud review (default 1000)
    #[arg(long, default_value_t = DEFAULT_MAX_CANDIDATES)]
    ai_max_candidates: usize,
    /// Per-request cloud decision timeout in seconds (default 180.0)
    #[arg(long, default_value_t = DEFAULT_TIMEOUT_SECS)]
    ai_timeout: f64,
    /// Max attempts per candidate on retryable errors or timeouts (default 3)
    #[arg(long, default_value_t = DEFAULT_MAX_ATTEMPTS)]
    ai_max_attempts: usize,
    /// Optional SHA-256 disk cache directory for cloud decision responses
    #[arg(long)]
    ai_cache_dir: Option<PathBuf>,
    /// Disable automatic fallback to on-device verdict when cloud review fails or times out
    #[arg(long)]
    ai_no_fallback: bool,
    /// Output directory for state.json, analyze.log, progress.html, and result.json
    #[arg(long = "out-dir")]
    out_dir: Option<PathBuf>,
    /// Run analysis in a detached background process (writes state.json and progress.html in --out-dir)
    #[arg(long)]
    background: bool,
    /// Internal flag set when spawned by --background
    #[arg(long, hide = true)]
    background_worker: bool,
    /// Optional output JSON file path (prints to stdout when omitted)
    #[arg(long, short = 'o')]
    output: Option<PathBuf>,
    /// Compact JSON output (analyze emits JSON by default)
    #[arg(long)]
    json: bool,
    /// Pretty-print JSON output
    #[arg(long)]
    pretty: bool,
}

#[derive(Debug, Args)]
struct FrameArgs {
    /// Input video path (positional; alternatively pass --video)
    #[arg(value_name = "VIDEO")]
    video_pos: Option<PathBuf>,
    /// Input video path (flag alternative to positional VIDEO)
    #[arg(long = "video", value_name = "VIDEO")]
    video_flag: Option<PathBuf>,
    /// Output directory for frame.jpg, frame-grid.jpg, frame-marked.jpg, and frame-multi-grid.jpg
    #[arg(long = "out-dir")]
    out_dir: Option<PathBuf>,
    /// Primary frame timestamp in seconds (defaults to min(1.0, duration/2))
    #[arg(long)]
    time: Option<f64>,
    /// Comma-separated timestamps in seconds for multi-timestamp grid reference sheet (e.g. 5,15,30,45)
    #[arg(long)]
    times: Option<String>,
    /// Auto-sample N evenly spaced timestamps (2..16) into frame-multi-grid.jpg
    #[arg(long)]
    grid_count: Option<usize>,
    /// Normalized coordinate grid step (default 0.1)
    #[arg(long, default_value_t = frame::DEFAULT_GRID_STEP)]
    grid_step: f64,
    /// Rotate frames 180 degrees before drawing grid/box
    #[arg(long)]
    rotate180: bool,
    /// Normalized rim box "x,y,w,h" to draw a clear red box on frame-marked.jpg
    #[arg(long)]
    rim_box: Option<String>,
    /// FFmpeg hardware acceleration mode
    #[arg(long, value_enum, default_value_t = CliHwAccel::Auto)]
    hwaccel: CliHwAccel,
    /// Max FFmpeg decode threads (default 4)
    #[arg(long, default_value_t = 4)]
    ffmpeg_threads: usize,
    /// Output JSON
    #[arg(long)]
    json: bool,
    /// Pretty-print JSON output
    #[arg(long)]
    pretty: bool,
}

#[derive(Debug, Args)]
struct EstimateArgs {
    /// Input video path (positional; alternatively pass --video)
    #[arg(value_name = "VIDEO")]
    video_pos: Option<PathBuf>,
    /// Input video path (flag alternative to positional VIDEO)
    #[arg(long = "video", value_name = "VIDEO")]
    video_flag: Option<PathBuf>,
    /// Camera mode (fixed or dynamic)
    #[arg(long, value_enum, default_value_t = CliCameraMode::Fixed)]
    mode: CliCameraMode,
    /// Optional analysis start time in seconds
    #[arg(long)]
    start: Option<f64>,
    /// Optional analysis end time in seconds
    #[arg(long)]
    end: Option<f64>,
    /// Frame skip interval (default 3)
    #[arg(long, default_value_t = 3)]
    frame_skip: usize,
    /// ONNX execution provider preference
    #[arg(long, value_enum, default_value_t = CliEp::Auto)]
    ep: CliEp,
    /// Estimate with cloud AI decision review enabled
    #[arg(long)]
    ai_decision: bool,
    /// Cloud AI mode when --ai-decision is enabled: review (local-first) or scan (wide-recall ball scan)
    #[arg(long, value_enum, default_value_t = CliAiMode::Review)]
    ai_mode: CliAiMode,
    /// Scan mode: sampled ball-scan frame rate (default 8.0)
    #[arg(long, default_value_t = DEFAULT_SAMPLE_FPS)]
    ai_scan_fps: f64,
    /// Cloud AI provider when --ai-decision is enabled
    #[arg(long, value_enum, default_value_t = CliAiProvider::Gemini)]
    ai_provider: CliAiProvider,
    /// Cloud AI concurrency (default 4)
    #[arg(long, default_value_t = DEFAULT_CONCURRENCY)]
    ai_concurrency: usize,
    /// Parallel clip cut workers (default 4)
    #[arg(long, default_value_t = 4)]
    clip_workers: usize,
    /// Output JSON
    #[arg(long)]
    json: bool,
    /// Pretty-print JSON output
    #[arg(long)]
    pretty: bool,
}

#[derive(Debug, Args)]
struct GroupArgs {
    /// Path to benchmark/session manifest.json
    #[arg(long)]
    manifest: PathBuf,
    /// Directory containing ONNX model artifacts (defaults to CLIPHOOP_MODELS_DIR, repo artifacts, or OS cache)
    #[arg(long)]
    models_dir: Option<PathBuf>,
    /// Model precision (fp16 default)
    #[arg(long, value_enum, default_value_t = CliPrecision::Fp16)]
    precision: CliPrecision,
    /// Local shooter grouping strategy
    #[arg(long, value_enum, default_value_t = CliStrategy::MaskDebackground)]
    strategy: CliStrategy,
    /// ONNX execution provider preference
    #[arg(long, value_enum, default_value_t = CliEp::Auto)]
    ep: CliEp,
    /// FFmpeg hardware acceleration mode (falls back to CPU automatically)
    #[arg(long, value_enum, default_value_t = CliHwAccel::Auto)]
    hwaccel: CliHwAccel,
    /// Max FFmpeg decode threads (default 4)
    #[arg(long, default_value_t = 4)]
    ffmpeg_threads: usize,
    /// Intra-op CPU threads for ONNX Runtime
    #[arg(long, default_value_t = 4)]
    threads: usize,
    /// Frame stride during clip decoding (default 2)
    #[arg(long, default_value_t = 2)]
    frame_stride: usize,
    /// Cosine similarity clustering threshold (uses ShooterGroupingConfig::default() when omitted)
    #[arg(long)]
    similarity_threshold: Option<f32>,
    /// Optional path to dump extracted Stage 4 ClusterInput features for fast threshold sweeps
    #[arg(long)]
    dump_features: Option<PathBuf>,
    /// Optional path to previously dumped features JSON to skip Stages 0-4 and only run clustering
    #[arg(long)]
    cluster_from_features: Option<PathBuf>,
    /// Optional clip count limit for smoke runs
    #[arg(long)]
    limit: Option<usize>,
    /// Optional output JSON file path (prints to stdout when omitted)
    #[arg(long, short = 'o')]
    output: Option<PathBuf>,
    /// Pretty-print JSON output
    #[arg(long)]
    pretty: bool,
}

#[derive(Debug, Args)]
struct ClipArgs {
    /// Path to source video file
    #[arg(long, short = 'i')]
    input: PathBuf,
    /// Path to output MP4 file
    #[arg(long, short = 'o')]
    output: PathBuf,
    /// Clip start timestamp in seconds (use with --duration)
    #[arg(long)]
    start: Option<f64>,
    /// Clip duration in seconds (use with --start)
    #[arg(long)]
    duration: Option<f64>,
    /// Goal timestamp in seconds (alternative to --start/--duration, combined with --lead/--trail)
    #[arg(long)]
    timestamp: Option<f64>,
    /// Seconds before --timestamp (default 4.0)
    #[arg(long, default_value_t = 4.0)]
    lead: f64,
    /// Seconds after --timestamp (default 2.0)
    #[arg(long, default_value_t = 2.0)]
    trail: f64,
    /// Embed 180-degree rotation metadata without re-encoding
    #[arg(long)]
    rotate180: bool,
    /// Max FFmpeg threads (default 4)
    #[arg(long, default_value_t = 4)]
    ffmpeg_threads: usize,
    /// Print JSON summary
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct MergeArgs {
    /// Path to JSON array of clip specs: [{"sourcePath","startSec","endSec","rimAnchorX","rimAnchorY","rotate180"}]
    #[arg(long)]
    spec: PathBuf,
    /// Path to merged output MP4 file
    #[arg(long, short = 'o')]
    output: PathBuf,
    /// Output aspect ratio
    #[arg(long, value_enum, default_value_t = CliAspect::Original)]
    aspect: CliAspect,
    /// FFmpeg hardware decode mode (auto falls back to CPU)
    #[arg(long, value_enum, default_value_t = CliHwAccel::Auto)]
    hwaccel: CliHwAccel,
    /// Force libx264 software encoder instead of hardware H.264 probe
    #[arg(long)]
    software_encoder: bool,
    /// Max FFmpeg threads (default 4)
    #[arg(long, default_value_t = 4)]
    ffmpeg_threads: usize,
    /// Print JSON summary
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct ReviewArgs {
    /// Path to clips_manifest.json describing currently existing clip files to review
    #[arg(long)]
    manifest: PathBuf,
    /// Cloud decision provider (gemini for Decision 2 video clips, openai for multi-frame VLM)
    #[arg(long, value_enum, default_value_t = CliAiProvider::Gemini)]
    ai_provider: CliAiProvider,
    /// API key for cloud decision provider (defaults to GEMINI_API_KEY or OPENAI_API_KEY)
    #[arg(long)]
    api_key: Option<String>,
    /// Path to a UTF-8 file containing the cloud decision API key
    #[arg(long)]
    ai_api_key_file: Option<PathBuf>,
    /// Cloud decision model override (defaults to gemini-decision-2 or gpt-4o-mini)
    #[arg(long)]
    ai_model: Option<String>,
    /// Custom endpoint URL for Gemini Decision or OpenAI-compatible VLM gateway
    #[arg(long)]
    ai_base_url: Option<String>,
    /// Gemini Decision 2 video resolution (high or low)
    #[arg(long, value_enum, default_value_t = CliAiResolution::High)]
    ai_resolution: CliAiResolution,
    /// Seconds before shot timestamp for review clip window (default 3.0)
    #[arg(long, default_value_t = DEFAULT_PRE_SECONDS)]
    ai_clip_pre: f64,
    /// Seconds after shot timestamp for review clip window (default 3.0)
    #[arg(long, default_value_t = DEFAULT_POST_SECONDS)]
    ai_clip_post: f64,
    /// Max height for full-frame review clips (default 1080)
    #[arg(long, default_value_t = DEFAULT_CLIP_HEIGHT)]
    ai_clip_height: usize,
    /// Number of keyframes extracted per clip for OpenAI-compatible VLM (default 6)
    #[arg(long, default_value_t = 6)]
    ai_frames: usize,
    /// Cloud decision confirmation probability threshold (default 0.85)
    #[arg(long, default_value_t = DEFAULT_CONFIRM_THRESHOLD)]
    ai_confirm_threshold: f64,
    /// Cloud decision review probability threshold (default 0.45)
    #[arg(long, default_value_t = DEFAULT_REVIEW_THRESHOLD)]
    ai_review_threshold: f64,
    /// Max concurrent cloud decision requests (default 4)
    #[arg(long, default_value_t = DEFAULT_CONCURRENCY)]
    ai_concurrency: usize,
    /// Max clip candidates forwarded to cloud review (default 1000)
    #[arg(long, default_value_t = DEFAULT_MAX_CANDIDATES)]
    ai_max_candidates: usize,
    /// Per-request cloud decision timeout in seconds (default 180.0)
    #[arg(long, default_value_t = DEFAULT_TIMEOUT_SECS)]
    ai_timeout: f64,
    /// Max attempts per candidate on retryable errors or timeouts (default 3)
    #[arg(long, default_value_t = DEFAULT_MAX_ATTEMPTS)]
    ai_max_attempts: usize,
    /// Optional SHA-256 disk cache directory for cloud decision responses
    #[arg(long)]
    ai_cache_dir: Option<PathBuf>,
    /// Disable automatic fallback to the manifest's local verdict when cloud review fails or times out
    #[arg(long)]
    ai_no_fallback: bool,
    /// Include review/ambiguous outcomes in emitted events (all outcomes remain in items[])
    #[arg(long)]
    emit_ambiguous: bool,
    /// FFmpeg hardware acceleration mode (falls back to CPU automatically)
    #[arg(long, value_enum, default_value_t = CliHwAccel::Auto)]
    hwaccel: CliHwAccel,
    /// Max FFmpeg decode threads (default 4)
    #[arg(long, default_value_t = 4)]
    ffmpeg_threads: usize,
    /// Optional output JSON file path (prints to stdout when omitted)
    #[arg(long, short = 'o')]
    output: Option<PathBuf>,
    /// Compact JSON output
    #[arg(long)]
    json: bool,
    /// Pretty-print JSON output
    #[arg(long)]
    pretty: bool,
}

#[derive(Debug, Args)]
struct ReviewUiArgs {
    /// Path to clips_manifest.json describing currently existing clip files
    #[arg(long)]
    manifest: PathBuf,
    /// Optional `cliphoop group` result JSON used to prefill groupId values
    #[arg(long)]
    groups: Option<PathBuf>,
    /// Output HTML path (defaults to review.html next to the manifest)
    #[arg(long, short = 'o')]
    output: Option<PathBuf>,
    /// Optional page title
    #[arg(long)]
    title: Option<String>,
}

#[derive(Debug, Args)]
struct ModelsListArgs {
    /// Optional path to manifest.json (defaults to repo or embedded manifest)
    #[arg(long)]
    manifest: Option<PathBuf>,
    /// Optional models directory override (defaults to CLIPHOOP_MODELS_DIR, repo artifacts, or OS cache)
    #[arg(long)]
    models_dir: Option<PathBuf>,
    /// Include non-bundled FP32 models in addition to the 5 bundled FP16 models
    #[arg(long)]
    all: bool,
    /// Output JSON
    #[arg(long)]
    json: bool,
    /// Pretty-print JSON output
    #[arg(long)]
    pretty: bool,
}

#[derive(Debug, Args)]
struct ModelsDownloadArgs {
    /// Optional path to manifest.json
    #[arg(long)]
    manifest: Option<PathBuf>,
    /// Optional destination directory override
    #[arg(long)]
    models_dir: Option<PathBuf>,
    /// Base Release URL override (falls back to CLIPHOOP_MODELS_BASE_URL or default GitHub Release URL)
    #[arg(long)]
    base_url: Option<String>,
    /// Download only a single model by name or filename
    #[arg(long)]
    model: Option<String>,
    /// Force re-download even when existing file matches SHA-256
    #[arg(long)]
    force: bool,
    /// Download timeout per model in seconds (default 600)
    #[arg(long, default_value_t = models::DEFAULT_DOWNLOAD_TIMEOUT_SECS)]
    timeout: f64,
    /// Output JSON
    #[arg(long)]
    json: bool,
    /// Pretty-print JSON output
    #[arg(long)]
    pretty: bool,
}

#[derive(Debug, Subcommand)]
enum ModelsSubcommand {
    /// List manifest models and local presence/size status
    List(Box<ModelsListArgs>),
    /// Verify SHA-256 checksums and byte sizes of local ONNX models
    Verify(Box<ModelsListArgs>),
    /// Stream-download the 5 bundled FP16 ONNX models with Range resume and strict SHA-256 verification
    Download(Box<ModelsDownloadArgs>),
}

#[derive(Debug, Subcommand)]
enum Commands {
    /// Inspect runtime environment, available ONNX EPs, FFmpeg version, and model manifest status
    Doctor {
        /// Output diagnostics as JSON
        #[arg(long)]
        json: bool,
        /// Optional path to cross/models/manifest.json
        #[arg(long)]
        manifest: Option<PathBuf>,
        /// Optional models directory override
        #[arg(long)]
        models_dir: Option<PathBuf>,
    },
    /// Extract single/multi-timestamp reference frames with normalized coordinate grid and optional red --rim-box
    Frame(Box<FrameArgs>),
    /// Estimate analysis runtime and candidate count range using ffprobe metadata and local EP probing
    Estimate(Box<EstimateArgs>),
    /// Manage ONNX models (list, verify SHA-256, and stream-download bundled FP16 weights)
    Models {
        #[command(subcommand)]
        action: ModelsSubcommand,
    },
    /// Poll status of a background analyze job directory (reads state.json)
    Status {
        /// Path to the background job directory (--out-dir)
        #[arg(value_name = "JOB_DIR")]
        job_dir: PathBuf,
        /// Output JSON
        #[arg(long)]
        json: bool,
        /// Pretty-print JSON output
        #[arg(long)]
        pretty: bool,
    },
    /// Wait for a background analyze job directory to finish and emit final JSON result
    Wait {
        /// Path to the background job directory (--out-dir)
        #[arg(value_name = "JOB_DIR")]
        job_dir: PathBuf,
        /// Optional timeout in seconds
        #[arg(long)]
        timeout: Option<f64>,
        /// Poll interval in milliseconds (default 500)
        #[arg(long, default_value_t = 500)]
        poll_ms: u64,
        /// Output JSON
        #[arg(long)]
        json: bool,
        /// Pretty-print JSON output
        #[arg(long)]
        pretty: bool,
    },
    /// Cancel a running background analyze job
    Cancel {
        /// Path to the background job directory (--out-dir)
        #[arg(value_name = "JOB_DIR")]
        job_dir: PathBuf,
        /// Output JSON
        #[arg(long)]
        json: bool,
        /// Pretty-print JSON output
        #[arg(long)]
        pretty: bool,
    },
    /// Analyze a basketball video and emit goal events in parity-compatible JSON
    Analyze(Box<AnalyzeArgs>),
    /// Review currently existing clip files with the cloud decision model (clips_manifest.json)
    Review(Box<ReviewArgs>),
    /// Generate a self-contained HTML page to preview clips, tag, mark correct/wrong, and edit groups
    ReviewUi(Box<ReviewUiArgs>),
    /// Group goal clips by shooter using serial on-device ONNX models (compatible with eval_metrics.py)
    Group(Box<GroupArgs>),
    /// Export a single lossless highlight clip (-c copy) with optional 180-degree rotation metadata
    Clip(Box<ClipArgs>),
    /// Merge clips with overlap deduplication and optional 9:16 rim-anchored vertical export
    Merge(Box<MergeArgs>),
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct ManifestCheck {
    path: String,
    exists: bool,
    valid_json: bool,
    schema_version: Option<u64>,
    bundled_expected: usize,
    bundled_present: usize,
    bundled_size_matched: usize,
    missing_files: Vec<String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct DoctorReport {
    cli_version: &'static str,
    core_version: &'static str,
    os: &'static str,
    arch: &'static str,
    ffmpeg_version: Option<String>,
    execution_providers: Vec<EpInfo>,
    manifest: ManifestCheck,
    default_sensitivity: &'static str,
    default_ball_tracker: String,
    default_calibration_frames: usize,
    default_recalibration_interval_s: Option<f64>,
    status: &'static str,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct ParityEvent {
    index: usize,
    timestamp: f64,
    start: f64,
    end: f64,
    status: &'static str,
    verdict: GoalVerdict,
    #[serde(skip_serializing_if = "Option::is_none")]
    evidence: Option<GoalEvidence>,
    #[serde(skip_serializing_if = "Option::is_none")]
    local_status: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    local_verdict: Option<GoalVerdict>,
    #[serde(skip_serializing_if = "Option::is_none")]
    ai_decision: Option<EventAiDecisionInfo>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct BenchmarkManifestClip {
    clip_id: String,
    clip_number: usize,
    file_name: String,
    clip_path: String,
    shot_in_clip: Option<f64>,
    source_video_path: Option<String>,
    goal_timestamp: Option<f64>,
    rim_x: Option<f64>,
    rim_y: Option<f64>,
    #[serde(default)]
    rotate180: bool,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ReviewManifestClip {
    #[serde(default)]
    clip_id: Option<String>,
    #[serde(default)]
    clip_number: Option<usize>,
    #[serde(default)]
    file_name: Option<String>,
    clip_path: String,
    #[serde(default)]
    shot_in_clip: Option<f64>,
    #[serde(default)]
    source_video_path: Option<String>,
    #[serde(default)]
    goal_timestamp: Option<f64>,
    #[serde(default)]
    rim_x: Option<f64>,
    #[serde(default)]
    rim_y: Option<f64>,
    #[serde(default)]
    rotate180: bool,
    #[serde(default)]
    local_verdict: Option<GoalVerdict>,
    #[serde(default)]
    local_status: Option<String>,
    #[serde(default)]
    group_id: Option<String>,
    #[serde(default)]
    review_verdict: Option<String>,
    #[serde(default)]
    tags: Vec<String>,
    #[serde(flatten)]
    extra: serde_json::Map<String, serde_json::Value>,
}

#[derive(Debug)]
struct ReviewClipMeta {
    clip_id: Option<String>,
    clip_number: Option<usize>,
    file_name: Option<String>,
    clip_path: String,
    source_video_path: Option<String>,
    goal_timestamp: Option<f64>,
    duration_sec: f64,
    width: usize,
    height: usize,
    fps: f64,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct GroupResultItem {
    #[serde(default)]
    clip_id: Option<String>,
    #[serde(default)]
    file_name: Option<String>,
    #[serde(default)]
    group_id: Option<String>,
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DumpedFeaturesFile {
    strategy: String,
    items: Vec<GroupOutputItem>,
    features: Vec<ClusterInput>,
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct GroupOutputItem {
    clip_id: String,
    clip_number: usize,
    file_name: String,
    group_id: Option<String>,
    needs_review: bool,
    shot_timestamp: Option<f64>,
    best_overlap: f64,
}

fn check_manifest(explicit: Option<&Path>, models_dir: Option<&Path>) -> ManifestCheck {
    let Ok((doc, source)) = models::load_manifest(explicit) else {
        let path_str = explicit
            .map(|p| p.display().to_string())
            .unwrap_or_else(|| "cross/models/manifest.json".to_string());
        return ManifestCheck {
            path: path_str,
            exists: explicit.is_some_and(Path::exists),
            valid_json: false,
            schema_version: None,
            bundled_expected: 0,
            bundled_present: 0,
            bundled_size_matched: 0,
            missing_files: Vec::new(),
        };
    };

    let artifacts_dir = models::resolve_models_dir(models_dir, explicit);
    let mut bundled_expected = 0usize;
    let mut bundled_present = 0usize;
    let mut bundled_size_matched = 0usize;
    let mut missing_files = Vec::new();

    for m in &doc.models {
        if !m.bundled {
            continue;
        }
        bundled_expected += 1;
        let file_path = artifacts_dir.join(&m.filename);
        if let Ok(meta) = std::fs::metadata(&file_path) {
            bundled_present += 1;
            if m.size_bytes.is_none_or(|b| b == meta.len()) {
                bundled_size_matched += 1;
            }
        } else {
            missing_files.push(m.filename.clone());
        }
    }

    ManifestCheck {
        path: source,
        exists: true,
        valid_json: true,
        schema_version: Some(doc.schema_version),
        bundled_expected,
        bundled_present,
        bundled_size_matched,
        missing_files,
    }
}

fn run_doctor(as_json: bool, manifest: Option<&Path>, models_dir: Option<&Path>) {
    let default_cfg = VideoAnalysisConfig::default();
    let eps = probe_execution_providers();
    let ffmpeg_ver = ffmpeg::ffmpeg_version();
    let manifest_check = check_manifest(manifest, models_dir);
    let status =
        if ffmpeg_ver.is_some() && eps.iter().any(|e| e.available) && manifest_check.valid_json {
            "ok"
        } else {
            "degraded"
        };

    let report = DoctorReport {
        cli_version: env!("CARGO_PKG_VERSION"),
        core_version: CORE_VERSION,
        os: std::env::consts::OS,
        arch: std::env::consts::ARCH,
        ffmpeg_version: ffmpeg_ver,
        execution_providers: eps,
        manifest: manifest_check,
        default_sensitivity: default_cfg.sensitivity.as_str(),
        default_ball_tracker: format!("{:?}", default_cfg.ball_tracker),
        default_calibration_frames: default_cfg.calibration_frames,
        default_recalibration_interval_s: default_cfg.periodic_recalibration_interval,
        status,
    };

    if as_json {
        println!(
            "{}",
            serde_json::to_string_pretty(&report).expect("doctor report is serializable")
        );
    } else {
        println!("cliphoop CLI v{}", report.cli_version);
        println!("  core_version       : {}", report.core_version);
        println!("  platform           : {}/{}", report.os, report.arch);
        println!(
            "  ffmpeg             : {}",
            report.ffmpeg_version.as_deref().unwrap_or("not found")
        );
        println!("  execution_providers:");
        for ep in &report.execution_providers {
            println!(
                "    - {:<8} ({:<24}) compiled={} available={}",
                ep.kind.as_str(),
                ep.name,
                ep.compiled,
                ep.available
            );
        }
        println!(
            "  manifest           : {} (valid={}, bundled={}/{}, size_ok={})",
            report.manifest.path,
            report.manifest.valid_json,
            report.manifest.bundled_present,
            report.manifest.bundled_expected,
            report.manifest.bundled_size_matched
        );
        println!("  status             : {}", report.status);
    }
}

fn parse_rim_box(spec: &str) -> Result<RimMarkBox, String> {
    let parts: Vec<f64> = spec
        .split(',')
        .map(|s| s.trim().parse::<f64>())
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("invalid --rim-box '{spec}': {e}"))?;
    if parts.len() != 4 {
        return Err(format!(
            "invalid --rim-box '{spec}': expected 4 comma-separated floats x,y,w,h"
        ));
    }
    let mark = RimMarkBox::new(Rect::new(parts[0], parts[1], parts[2], parts[3]));
    if !mark.is_usable() {
        return Err(format!("--rim-box '{spec}' is smaller than minimum side"));
    }
    Ok(mark)
}

fn resolve_video_arg(pos: Option<PathBuf>, flag: Option<PathBuf>) -> Result<PathBuf, String> {
    match (pos, flag) {
        (Some(p), None) | (None, Some(p)) => Ok(p),
        (Some(p), Some(_)) => Ok(p),
        (None, None) => Err("video path is required (pass <VIDEO> or --video <VIDEO>)".to_string()),
    }
}

fn default_out_dir_for_video(video: &Path, suffix: &str) -> PathBuf {
    let stem = video
        .file_stem()
        .and_then(|s| s.to_str())
        .filter(|s| !s.is_empty())
        .unwrap_or("video");
    let parent = video
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    parent.join(format!("{stem}_{suffix}"))
}

fn validate_scan_request(args: &AnalyzeArgs) -> Result<(), String> {
    if args.ai_mode == CliAiMode::Scan && !args.ai_decision {
        return Err("--ai-mode scan requires --ai-decision".to_string());
    }
    if !args.ai_decision || args.ai_mode != CliAiMode::Scan {
        return Ok(());
    }
    let positive = [
        ("--ai-scan-fps", args.ai_scan_fps),
        ("--ai-scan-trigger-margin-x", args.ai_scan_trigger_margin_x),
        ("--ai-scan-trigger-margin-y", args.ai_scan_trigger_margin_y),
        ("--ai-scan-crop-margin-x", args.ai_scan_crop_margin_x),
        ("--ai-scan-crop-margin-y", args.ai_scan_crop_margin_y),
        ("--ai-scan-cluster-gap", args.ai_scan_cluster_gap),
        ("--ai-scan-max-cluster-span", args.ai_scan_max_cluster_span),
    ];
    for (flag, value) in positive {
        if !value.is_finite() || value <= 0.0 {
            return Err(format!("{flag} must be a positive number, got {value}"));
        }
    }
    if !args.ai_scan_ball_conf.is_finite()
        || args.ai_scan_ball_conf <= 0.0
        || args.ai_scan_ball_conf > 1.0
    {
        return Err(format!(
            "--ai-scan-ball-conf must be in (0, 1], got {}",
            args.ai_scan_ball_conf
        ));
    }
    Ok(())
}

fn manifest_local_verdict(clip: &ReviewManifestClip) -> GoalVerdict {
    if let Some(v) = clip.local_verdict {
        return v;
    }
    match clip.local_status.as_deref() {
        Some("confirmed") => GoalVerdict::Made,
        Some("pending") => GoalVerdict::Ambiguous,
        Some("rejected") => GoalVerdict::Missed,
        _ => GoalVerdict::Ambiguous,
    }
}

fn run_review(args: ReviewArgs) -> Result<(), String> {
    let provider: GoalDecisionProvider = args.ai_provider.into();
    let decision_cfg = GoalDecisionConfig {
        provider,
        model: args.ai_model.clone(),
        resolution: args.ai_resolution.as_str().to_string(),
        base_url: args.ai_base_url.clone(),
        pre_seconds: args.ai_clip_pre,
        post_seconds: args.ai_clip_post,
        clip_height: args.ai_clip_height,
        keyframe_count: args.ai_frames,
        confirm_threshold: args.ai_confirm_threshold,
        review_threshold: args.ai_review_threshold,
        concurrency: args.ai_concurrency,
        max_candidates: args.ai_max_candidates,
        timeout_secs: args.ai_timeout,
        max_attempts: args.ai_max_attempts,
        fallback_on_error: !args.ai_no_fallback,
        cache_dir: args.ai_cache_dir.clone(),
        ..GoalDecisionConfig::default()
    };
    decision_cfg.validate()?;
    let api_key = resolve_api_key(
        provider,
        args.api_key.as_deref(),
        args.ai_api_key_file.as_deref(),
        args.ai_base_url.as_deref(),
    )?;

    let raw = std::fs::read_to_string(&args.manifest)
        .map_err(|e| format!("failed to read manifest {}: {e}", args.manifest.display()))?;
    let clips: Vec<ReviewManifestClip> = serde_json::from_str(&raw).map_err(|e| {
        format!(
            "failed to parse manifest JSON {}: {e}",
            args.manifest.display()
        )
    })?;
    if clips.is_empty() {
        return Err(format!(
            "manifest {} contains no clips",
            args.manifest.display()
        ));
    }
    let base_dir = args
        .manifest
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .map(Path::to_path_buf);

    let mut resolved_clips = Vec::with_capacity(clips.len());
    let mut missing = Vec::new();
    for clip in clips {
        let raw_path = PathBuf::from(&clip.clip_path);
        let resolved = if raw_path.is_file() {
            raw_path
        } else if raw_path.is_relative() {
            base_dir
                .as_ref()
                .map(|dir| dir.join(&raw_path))
                .filter(|p| p.is_file())
                .unwrap_or(raw_path)
        } else {
            raw_path
        };
        if resolved.is_file() {
            resolved_clips.push((clip, resolved));
        } else {
            missing.push(clip.clip_path.clone());
        }
    }
    if !missing.is_empty() {
        return Err(format!(
            "clip files not found (review requires currently existing clips): {}",
            missing.join(", ")
        ));
    }

    let total_clips = resolved_clips.len();
    let mut warnings = Vec::new();
    if total_clips > decision_cfg.max_candidates {
        warnings.push(format!(
            "candidate cap reached ({total_clips} > {}); extra clips skipped from cloud review",
            decision_cfg.max_candidates
        ));
        resolved_clips.truncate(decision_cfg.max_candidates);
    }

    let mut sources = Vec::with_capacity(resolved_clips.len());
    let mut metas = Vec::with_capacity(resolved_clips.len());
    for (idx, (clip, path)) in resolved_clips.into_iter().enumerate() {
        let probe = ffmpeg::probe_video(&path)
            .map_err(|e| format!("failed to probe clip {}: {e}", path.display()))?;
        if !probe.duration.is_finite() || probe.duration <= 0.0 {
            return Err(format!(
                "clip {} has no usable duration ({:.3}s)",
                path.display(),
                probe.duration
            ));
        }
        let shot_ts = clip.shot_in_clip.unwrap_or(probe.duration / 2.0);
        if !shot_ts.is_finite() {
            return Err(format!(
                "clip {} has an invalid shotInClip value",
                path.display()
            ));
        }
        let local_verdict = manifest_local_verdict(&clip);
        let confidence = match local_verdict {
            GoalVerdict::Made => 0.9,
            GoalVerdict::Ambiguous => 0.5,
            GoalVerdict::Missed => 0.0,
        };
        let clip_path_display = path.display().to_string();
        sources.push(ReviewClipSource {
            candidate: GoalCandidate {
                index: idx + 1,
                timestamp: shot_ts,
                confidence,
                distance: 0.0,
                rim_box: None,
                local_verdict,
                local_evidence: None,
            },
            clip_path: path,
            video_meta: probe.clone(),
            rotate180: clip.rotate180,
        });
        metas.push(ReviewClipMeta {
            clip_id: clip.clip_id,
            clip_number: clip.clip_number,
            file_name: clip.file_name,
            clip_path: clip_path_display,
            source_video_path: clip.source_video_path,
            goal_timestamp: clip.goal_timestamp,
            duration_sec: probe.duration,
            width: probe.width,
            height: probe.height,
            fps: probe.fps,
        });
    }

    let hwaccel: HwAccelMode = args.hwaccel.into();
    let ffmpeg_threads = args.ffmpeg_threads.max(1);
    let (batch, mut report, model_name) = run_cloud_decision_review_clips(
        sources,
        decision_cfg,
        api_key,
        hwaccel,
        ffmpeg_threads,
        |_, _, _| {},
    )?;
    warnings.extend(batch.warnings);
    report.candidate_source = "clip_files";

    let mut items = Vec::with_capacity(batch.items.len());
    let mut made_count = 0usize;
    let mut ambiguous_count = 0usize;
    let mut emitted_count = 0usize;
    for item in &batch.items {
        let meta = metas.get(item.candidate.index.saturating_sub(1));
        let emitted = should_emit_reviewed_event(item, args.emit_ambiguous);
        if emitted {
            emitted_count += 1;
            match item.final_verdict {
                GoalVerdict::Made => made_count += 1,
                GoalVerdict::Ambiguous => ambiguous_count += 1,
                GoalVerdict::Missed => {}
            }
        }
        let ai_info = event_ai_info_from_outcome(provider, &model_name, item);
        let clip_id = meta.and_then(|m| m.clip_id.clone());
        let clip_number = meta.and_then(|m| m.clip_number);
        let file_name = meta.and_then(|m| m.file_name.clone());
        let clip_path = meta.map(|m| m.clip_path.clone()).unwrap_or_default();
        let source_video_path = meta.and_then(|m| m.source_video_path.clone());
        let goal_timestamp = meta.and_then(|m| m.goal_timestamp);
        let duration_sec = meta.map(|m| m.duration_sec).unwrap_or(0.0);
        let width = meta.map(|m| m.width).unwrap_or(0);
        let height = meta.map(|m| m.height).unwrap_or(0);
        let fps = meta.map(|m| m.fps).unwrap_or(0.0);
        items.push(json!({
            "index": item.candidate.index,
            "clipId": clip_id,
            "clipNumber": clip_number,
            "fileName": file_name,
            "clipPath": clip_path,
            "sourceVideoPath": source_video_path,
            "goalTimestamp": goal_timestamp,
            "shotInClip": item.candidate.timestamp,
            "durationSec": duration_sec,
            "width": width,
            "height": height,
            "fps": fps,
            "status": local_status_str(item.final_verdict),
            "verdict": item.final_verdict,
            "localStatus": local_status_str(item.candidate.local_verdict),
            "localVerdict": item.candidate.local_verdict,
            "emitted": emitted,
            "aiDecision": ai_info,
        }));
    }

    let summary = json!({
        "clipCount": total_clips,
        "reviewedClipCount": metas.len(),
        "candidateCount": report.candidate_count,
        "confirmedCount": report.confirmed_count,
        "reviewCount": report.review_count,
        "rejectedCount": report.rejected_count,
        "fallbackCount": report.fallback_count,
        "errorCount": report.error_count,
        "madeCount": made_count,
        "ambiguousCount": ambiguous_count,
        "emittedCount": emitted_count,
    });
    let payload = json!({
        "schemaVersion": 1,
        "manifest": args.manifest.display().to_string(),
        "config": {
            "aiMode": "review",
            "candidateSource": "clip_files",
            "provider": provider.as_str(),
            "emitAmbiguous": args.emit_ambiguous,
            "clipPre": args.ai_clip_pre,
            "clipPost": args.ai_clip_post,
            "clipHeight": args.ai_clip_height,
            "frames": args.ai_frames,
            "fallbackOnError": report.fallback_on_error,
        },
        "summary": summary,
        "items": items,
        "warnings": warnings,
        "aiDecision": report,
    });
    write_json(&payload, args.output.as_deref(), args.pretty || !args.json)
}

fn escape_html_text(input: &str) -> String {
    input
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#39;")
}

fn relative_clip_src(base_dir: &Path, target: &Path) -> String {
    let base = std::fs::canonicalize(base_dir).unwrap_or_else(|_| base_dir.to_path_buf());
    let target = std::fs::canonicalize(target).unwrap_or_else(|_| target.to_path_buf());
    let base_parts: Vec<_> = base.components().collect();
    let target_parts: Vec<_> = target.components().collect();
    if base_parts.is_empty() || target_parts.is_empty() || base_parts[0] != target_parts[0] {
        return target.to_string_lossy().replace('\\', "/");
    }
    let mut common = 0usize;
    while common < base_parts.len()
        && common < target_parts.len()
        && base_parts[common] == target_parts[common]
    {
        common += 1;
    }
    let mut parts: Vec<String> = Vec::new();
    for _ in common..base_parts.len() {
        parts.push("..".to_string());
    }
    for part in &target_parts[common..] {
        parts.push(part.as_os_str().to_string_lossy().to_string());
    }
    parts.join("/")
}

fn run_review_ui(args: ReviewUiArgs) -> Result<(), String> {
    let raw = std::fs::read_to_string(&args.manifest)
        .map_err(|e| format!("failed to read manifest {}: {e}", args.manifest.display()))?;
    let clips: Vec<ReviewManifestClip> = serde_json::from_str(&raw).map_err(|e| {
        format!(
            "failed to parse manifest JSON {}: {e}",
            args.manifest.display()
        )
    })?;
    if clips.is_empty() {
        return Err(format!(
            "manifest {} contains no clips",
            args.manifest.display()
        ));
    }

    let mut group_map: HashMap<String, String> = HashMap::new();
    if let Some(ref groups_path) = args.groups {
        let group_raw = std::fs::read_to_string(groups_path)
            .map_err(|e| format!("failed to read groups {}: {e}", groups_path.display()))?;
        let group_value: Value = serde_json::from_str(&group_raw)
            .map_err(|e| format!("failed to parse groups JSON {}: {e}", groups_path.display()))?;
        let items_value = if group_value.is_array() {
            group_value
        } else if let Some(items) = group_value.get("items") {
            items.clone()
        } else {
            return Err(format!(
                "groups JSON {} must be an array or contain an items array",
                groups_path.display()
            ));
        };
        let items: Vec<GroupResultItem> = serde_json::from_value(items_value).map_err(|e| {
            format!(
                "failed to parse groups items {}: {e}",
                groups_path.display()
            )
        })?;
        for item in items {
            let Some(group_id) = item.group_id.filter(|g| !g.trim().is_empty()) else {
                continue;
            };
            if let Some(clip_id) = item.clip_id.filter(|c| !c.trim().is_empty()) {
                group_map.insert(clip_id, group_id.clone());
            }
            if let Some(file_name) = item.file_name.filter(|f| !f.trim().is_empty()) {
                group_map.insert(format!("file:{file_name}"), group_id);
            }
        }
    }

    let output_path = args.output.unwrap_or_else(|| {
        args.manifest
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or_else(|| Path::new("."))
            .join("review.html")
    });
    if let Some(parent) = output_path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("failed to create output dir {}: {e}", parent.display()))?;
        }
    }
    let html_dir = output_path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    let base_dir = args
        .manifest
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .map(Path::to_path_buf);

    let mut missing = Vec::new();
    let mut clip_values = Vec::with_capacity(clips.len());
    let mut group_names: BTreeSet<String> = BTreeSet::new();
    for (index, clip) in clips.into_iter().enumerate() {
        let raw_path = PathBuf::from(&clip.clip_path);
        let resolved = if raw_path.is_file() {
            raw_path
        } else if raw_path.is_relative() {
            base_dir
                .as_ref()
                .map(|dir| dir.join(&raw_path))
                .filter(|p| p.is_file())
                .unwrap_or(raw_path)
        } else {
            raw_path
        };
        if !resolved.is_file() {
            missing.push(clip.clip_path.clone());
            continue;
        }
        let src = relative_clip_src(html_dir, &resolved);
        let group_id = clip
            .group_id
            .clone()
            .filter(|g| !g.trim().is_empty())
            .or_else(|| {
                clip.clip_id
                    .as_ref()
                    .and_then(|id| group_map.get(id).cloned())
            })
            .or_else(|| {
                clip.file_name
                    .as_ref()
                    .and_then(|name| group_map.get(&format!("file:{name}")).cloned())
            })
            .unwrap_or_default();
        if !group_id.is_empty() {
            group_names.insert(group_id.clone());
        }
        let review_verdict = clip
            .review_verdict
            .clone()
            .filter(|v| matches!(v.as_str(), "correct" | "wrong" | "unset"))
            .unwrap_or_else(|| "unset".to_string());
        let mut obj = serde_json::Map::new();
        for (key, value) in clip.extra {
            obj.insert(key, value);
        }
        obj.insert("clipId".to_string(), json!(clip.clip_id));
        obj.insert("clipNumber".to_string(), json!(clip.clip_number));
        obj.insert("fileName".to_string(), json!(clip.file_name));
        obj.insert("clipPath".to_string(), json!(clip.clip_path));
        obj.insert("shotInClip".to_string(), json!(clip.shot_in_clip));
        obj.insert("sourceVideoPath".to_string(), json!(clip.source_video_path));
        obj.insert("goalTimestamp".to_string(), json!(clip.goal_timestamp));
        obj.insert("rimX".to_string(), json!(clip.rim_x));
        obj.insert("rimY".to_string(), json!(clip.rim_y));
        obj.insert("rotate180".to_string(), json!(clip.rotate180));
        obj.insert("localVerdict".to_string(), json!(clip.local_verdict));
        obj.insert("localStatus".to_string(), json!(clip.local_status));
        obj.insert("groupId".to_string(), json!(group_id));
        obj.insert("reviewVerdict".to_string(), json!(review_verdict));
        obj.insert("tags".to_string(), json!(clip.tags));
        obj.insert("_src".to_string(), json!(src));
        obj.insert("_index".to_string(), json!(index + 1));
        clip_values.push(Value::Object(obj));
    }
    if !missing.is_empty() {
        return Err(format!(
            "clip files not found (review UI requires currently existing clips): {}",
            missing.join(", ")
        ));
    }

    let title = args
        .title
        .clone()
        .unwrap_or_else(|| "ClipHoop 审片工作台".to_string());
    let data = json!({
        "manifest": args.manifest.display().to_string(),
        "title": title,
        "clips": clip_values,
    });
    let data_json = serde_json::to_string(&data)
        .map_err(|e| e.to_string())?
        .replace('<', "\\u003c");

    let logo_uri = jobs::brand_logo_data_uri();
    let template = r#####"<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<link rel="icon" type="image/svg+xml" href="__LOGO_DATA_URI__" />
<title>__TITLE__</title>
<link rel="preconnect" href="https://fonts.googleapis.com" />
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
<link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Mono:wght@400;500&family=IBM+Plex+Sans:wght@400;500;600&display=swap" rel="stylesheet" />
<style>
:root {
  --ground: #f4f6f8;
  --surface: #ffffff;
  --raised: #f7f8fa;
  --active: #e9ecef;
  --border: #e8eaec;
  --rule: #f0f1f2;
  --control: #cdced1;
  --text: #131416;
  --muted: #52575e;
  --subtle: #5f666d;
  --accent: #1b6c80;
  --accent-soft: #e8f2f5;
  --positive: #1e7b4f;
  --negative: #c4242a;
  --pill-pos-bg: #dcfae5; --pill-pos-ink: #04250e;
  --pill-neg-bg: #ffedea; --pill-neg-ink: #831c1e;
  --pill-neutral-bg: #ebedee; --pill-neutral-ink: #353736;
  --radius-card: 8px;
  --radius-control: 6px;
  --radius-sheet: 14px;
  --sidebar-w: 224px;
  --topbar-h: 48px;
  --font-sans: "IBM Plex Sans", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", system-ui, -apple-system, sans-serif;
  --font-mono: "IBM Plex Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
}
* { box-sizing: border-box; }
html, body { margin: 0; padding: 0; min-height: 100%; background: var(--ground); color: var(--text); font: 14px/1.45 var(--font-sans); -webkit-font-smoothing: antialiased; }
button, input, select { font: inherit; color: inherit; }
.mono { font-family: var(--font-mono); font-variant-numeric: tabular-nums; }
.num { font-variant-numeric: tabular-nums; }
.hidden { display: none !important; }

.app-shell { display: grid; grid-template-columns: var(--sidebar-w) 1fr; grid-template-rows: var(--topbar-h) 1fr; min-height: 100vh; }
.brand-bar { grid-column: 1; grid-row: 1; display: flex; align-items: center; gap: 8px; padding: 0 16px; background: var(--ground); }
.brand-mark { width: 28px; height: 28px; flex: none; display: block; }
.mobile-logo { display: none; width: 24px; height: 24px; flex: none; }
.brand-name { font-weight: 600; font-size: 14px; letter-spacing: -0.01em; }
.topbar { grid-column: 2; grid-row: 1; display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 0 16px 0 6px; background: var(--ground); min-width: 0; }
.breadcrumb { display: flex; align-items: center; gap: 8px; min-width: 0; font-size: 13px; color: var(--muted); }
.breadcrumb > span:first-of-type { white-space: nowrap; flex: none; }
.breadcrumb-file { color: var(--text); font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.topbar-actions { display: flex; align-items: center; gap: 8px; flex: none; }

.sidebar { grid-column: 1; grid-row: 2; display: flex; flex-direction: column; padding: 10px 10px 16px; background: var(--ground); gap: 2px; }
.nav-group-label { font-size: 12px; color: var(--subtle); padding: 10px 10px 6px; font-weight: 500; }
.nav-item { display: flex; align-items: center; gap: 9px; height: 34px; padding: 0 10px; border: 0; border-radius: var(--radius-control); background: transparent; color: var(--muted); font-size: 13px; cursor: pointer; text-align: left; width: 100%; }
.nav-item.active { background: var(--active); color: var(--text); font-weight: 500; }
.nav-item svg { width: 15px; height: 15px; flex: none; }
.nav-count { margin-left: auto; font-size: 12px; color: var(--text); font-variant-numeric: tabular-nums; }
.sidebar-foot { margin-top: auto; padding: 12px 10px 0; border-top: 1px solid var(--border); display: flex; flex-direction: column; gap: 4px; font-size: 11px; color: var(--subtle); }
.kbd-row { display: flex; justify-content: space-between; }
kbd { font-family: var(--font-mono); font-size: 11px; color: var(--text); background: var(--surface); border: 1px solid var(--border); border-radius: 4px; padding: 0 4px; }

.sheet { grid-column: 2; grid-row: 2; background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius-sheet); margin: 0 8px 8px 0; padding: 18px 26px 32px; min-width: 0; overflow-x: hidden; }
.page-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 16px; flex-wrap: wrap; margin-bottom: 14px; }
h1 { margin: 0; font-size: 22px; font-weight: 600; letter-spacing: -0.02em; line-height: 1.25; }
.manifest { margin: 3px 0 0; font-size: 12px; color: var(--muted); font-family: var(--font-mono); overflow-wrap: anywhere; }
.page-head-actions { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }

.btn { display: inline-flex; align-items: center; justify-content: center; gap: 6px; height: 32px; padding: 0 11px; border-radius: var(--radius-control); border: 1px solid var(--control); background: var(--surface); color: var(--text); font-size: 13px; font-weight: 500; cursor: pointer; white-space: nowrap; }
.btn:hover { background: var(--raised); }
.btn:focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }
.btn-primary { background: var(--text); border-color: var(--text); color: #ffffff; }
.btn-primary:hover { background: #26282c; }
.btn-ghost { border-color: transparent; background: transparent; color: var(--muted); padding: 0 8px; }
.btn-ghost:hover { background: var(--raised); color: var(--text); }
.btn-sm { height: 28px; padding: 0 9px; font-size: 12px; }
.btn-pos.active { background: var(--pill-pos-bg); border-color: #93d6ac; color: var(--pill-pos-ink); }
.btn-neg.active { background: var(--pill-neg-bg); border-color: #f3b5b2; color: var(--pill-neg-ink); }
.btn-neutral.active { background: var(--active); border-color: var(--control); color: var(--text); }

.top-summary { background: var(--raised); border: 1px solid var(--border); border-radius: 10px; padding: 6px; margin-bottom: 14px; }
.kpi-strip { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius-card); overflow: hidden; }
.kpi-cell { padding: 11px 16px; border-right: 1px solid var(--rule); min-width: 0; }
.kpi-cell:last-child { border-right: 0; }
.kpi-label { font-size: 12px; font-weight: 500; color: var(--muted); margin-bottom: 3px; }
.kpi-value { font-size: 22px; font-weight: 500; letter-spacing: -0.02em; font-variant-numeric: tabular-nums; line-height: 1.15; }
.kpi-value.accent { color: var(--accent); }

/* Signature: Group distribution strip + review progress bar pinned at top */
.dist-bar-wrap { margin-top: 6px; background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius-card); padding: 10px 14px; display: flex; flex-direction: column; gap: 7px; }
.dist-head { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; font-size: 12px; color: var(--muted); }
.dist-head strong { color: var(--text); font-weight: 600; }
.dist-track { display: flex; height: 10px; border-radius: 4px; overflow: hidden; background: var(--active); gap: 1px; }
.dist-seg { height: 100%; border: 0; padding: 0; cursor: pointer; background: var(--accent); }
.dist-seg:hover { opacity: 0.85; }
.dist-legend { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; font-size: 11px; color: var(--muted); }
.dist-chip { display: inline-flex; align-items: center; gap: 4px; border: 0; background: transparent; padding: 0; color: var(--muted); font-size: 11px; cursor: pointer; }
.dist-chip:hover { color: var(--text); }
.dist-chip i { display: inline-block; width: 8px; height: 8px; border-radius: 2px; background: var(--accent); }

.utabs { display: flex; align-items: center; gap: 20px; border-bottom: 1px solid var(--border); margin-bottom: 16px; overflow-x: auto; }
.utab { position: relative; padding: 0 0 10px; border: 0; background: transparent; color: var(--muted); font-size: 13px; font-weight: 500; cursor: pointer; white-space: nowrap; display: inline-flex; align-items: center; gap: 6px; }
.utab:hover { color: var(--text); }
.utab.active { color: var(--text); }
.utab.active::after { content: ""; position: absolute; left: 0; right: 0; bottom: -1px; height: 2px; background: var(--accent); }
.utab-count { font-size: 12px; color: var(--subtle); font-variant-numeric: tabular-nums; }
.utab.active .utab-count { color: var(--accent); }

.toolbar { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-bottom: 16px; }
.toolbar-left, .toolbar-right { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.input, .select { height: 32px; padding: 0 10px; border: 1px solid var(--control); border-radius: var(--radius-control); background: var(--surface); font-size: 13px; }
.search-input { width: 256px; }
.seg { display: inline-flex; border: 1px solid var(--control); border-radius: var(--radius-control); overflow: hidden; height: 32px; }
.seg button { border: 0; background: var(--surface); padding: 0 10px; font-size: 12px; color: var(--muted); cursor: pointer; }
.seg button + button { border-left: 1px solid var(--border); }
.seg button.active { background: var(--active); color: var(--text); font-weight: 500; }

.pill { display: inline-flex; align-items: center; height: 22px; padding: 0 8px; border-radius: 999px; font-size: 12px; font-weight: 500; white-space: nowrap; flex: none; }
.pill-ok { background: var(--pill-pos-bg); color: var(--pill-pos-ink); }
.pill-bad { background: var(--pill-neg-bg); color: var(--pill-neg-ink); }
.pill-neutral { background: var(--pill-neutral-bg); color: var(--pill-neutral-ink); }

.grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(316px, 1fr)); gap: 16px; }
.card { border: 1px solid var(--border); border-radius: var(--radius-card); background: var(--surface); overflow: hidden; display: flex; flex-direction: column; min-width: 0; }
.card.selected { border-color: var(--accent); }
.card.correct { border-color: #93d6ac; }
.card.wrong { border-color: #f3b5b2; }
.video-wrap { position: relative; aspect-ratio: 16 / 9; background: #131416; }
.video-wrap video { width: 100%; height: 100%; object-fit: contain; display: block; }
.video-wrap.is-error { background: var(--raised); border-bottom: 1px solid var(--border); }
.video-wrap.is-error video { display: none; }
.video-error { position: absolute; inset: 0; display: none; flex-direction: column; align-items: center; justify-content: center; gap: 6px; text-align: center; padding: 12px; font-size: 12px; color: var(--muted); background: var(--raised); line-height: 1.45; }
.video-wrap.is-error .video-error { display: flex; }
.video-error svg { width: 22px; height: 22px; color: var(--subtle); }
.video-err-title { font-weight: 500; color: var(--text); font-size: 12px; }
.video-err-sub { font-size: 11px; color: var(--subtle); max-width: 90%; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.card-body { padding: 11px 13px 12px; display: flex; flex-direction: column; gap: 8px; }
.card-head { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-width: 0; }
.card-title { flex: 1; min-width: 0; font-family: var(--font-mono); font-size: 13px; font-weight: 500; color: var(--text); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.card-submeta { display: flex; align-items: center; justify-content: space-between; gap: 8px; font-size: 12px; color: var(--muted); font-variant-numeric: tabular-nums; }
.card-submeta-left { display: flex; align-items: center; gap: 6px; min-width: 0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.verdict-row { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.r-fields { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
.group-input, .tag-input { height: 28px; padding: 0 8px; font-size: 12px; border: 1px solid var(--border); border-radius: 5px; background: var(--surface); width: 100%; min-width: 0; }
.tag-list { display: flex; flex-wrap: wrap; gap: 4px; }
.tag { display: inline-flex; align-items: center; gap: 4px; height: 22px; padding: 0 7px; font-size: 12px; border-radius: 4px; background: var(--accent-soft); color: var(--accent); }
.tag button { border: 0; background: transparent; color: inherit; cursor: pointer; padding: 0; line-height: 1; font-size: 13px; }
.path { color: var(--subtle); font-size: 11px; font-family: var(--font-mono); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }

.table-wrap { width: 100%; overflow-x: auto; border: 1px solid var(--border); border-radius: var(--radius-card); }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
th { text-align: left; font-size: 12px; font-weight: 500; color: var(--muted); padding: 7px 12px; background: var(--raised); white-space: nowrap; }
td { padding: 7px 12px; border-top: 1px solid var(--rule); vertical-align: middle; }
.td-ellipsis { max-width: 240px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.tr { text-align: right; }

.handoff-bar { margin: 0 0 14px; border: 1px solid var(--border); border-radius: var(--radius-card); padding: 9px 12px; background: var(--raised); display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
.handoff-copy { flex: 1; min-width: 220px; display: flex; align-items: baseline; gap: 8px; flex-wrap: wrap; }
.handoff-title { font-size: 12px; font-weight: 600; color: var(--text); white-space: nowrap; flex: none; }
.cmd-hint { font-family: var(--font-mono); font-size: 12px; color: var(--muted); word-break: break-all; line-height: 1.4; }
.empty { border: 1px dashed var(--control); border-radius: var(--radius-card); padding: 36px 20px; text-align: center; color: var(--muted); font-size: 13px; }
.toast { position: fixed; right: 20px; bottom: 20px; background: var(--text); color: #ffffff; padding: 9px 14px; border-radius: 8px; font-size: 13px; opacity: 0; pointer-events: none; transition: opacity 0.18s; }
.toast.show { opacity: 1; }

@media (max-width: 900px) {
  .app-shell { grid-template-columns: 1fr; grid-template-rows: var(--topbar-h) 1fr; }
  .brand-bar, .sidebar { display: none; }
  .mobile-logo { display: block; }
  .breadcrumb > span:not(.breadcrumb-file) { display: none; }
  .topbar { grid-column: 1; padding: 0 16px; }
  .sheet { grid-column: 1; margin: 0; border-radius: 0; border-left: 0; border-right: 0; padding: 18px 16px 32px; }
  .kpi-strip { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .kpi-cell { border-bottom: 1px solid var(--rule); }
  .kpi-cell:nth-child(2n) { border-right: 0; }
  .kpi-cell:last-child { grid-column: 1 / -1; border-right: 0; border-bottom: 0; display: flex; align-items: baseline; justify-content: space-between; gap: 12px; }
  .kpi-cell:last-child .kpi-label { margin-bottom: 0; }
  .search-input { width: 100%; }
  .toolbar-left, .toolbar-right { width: 100%; }
  .r-fields { grid-template-columns: 1fr; }
}
</style>
</head>
<body>
<div class="app-shell">
  <div class="brand-bar">
    <img class="brand-mark" src="__LOGO_DATA_URI__" alt="ClipHoop" />
    <span class="brand-name">ClipHoop</span>
  </div>
  <header class="topbar">
    <div class="breadcrumb">
      <img class="mobile-logo" src="__LOGO_DATA_URI__" alt="ClipHoop" />
      <span>审片工作台</span>
      <span>/</span>
      <span class="breadcrumb-file" id="topbar-title">片段</span>
    </div>
    <div class="topbar-actions">
      <span class="pill pill-neutral" id="top-queue-pill">待审 0</span>
    </div>
  </header>
  <aside class="sidebar">
    <div class="nav-group-label">工作区</div>
    <div class="nav-item active">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="14" rx="2"/><path d="M10 9l5 2.5-5 2.5V9z"/></svg>
      <span>全部片段</span>
      <span class="nav-count" id="nav-count">0</span>
    </div>
    <div class="sidebar-foot">
      <div class="kbd-row"><span>切换片段</span><span><kbd>J</kbd> <kbd>K</kbd></span></div>
      <div class="kbd-row"><span>播放 / 暂停</span><span><kbd>Space</kbd></span></div>
      <div class="kbd-row"><span>正确 / 错误</span><span><kbd>Y</kbd> <kbd>N</kbd></span></div>
      <div class="kbd-row"><span>跳到进球点</span><span><kbd>R</kbd></span></div>
    </div>
  </aside>
  <main class="sheet">
    <div class="page-head">
      <div>
        <h1 id="page-title"></h1>
        <p class="manifest" id="manifest-path"></p>
      </div>
      <div class="page-head-actions">
        <button type="button" class="btn" id="export-ai-btn">导出 AI 复核数据 JSON</button>
        <button type="button" class="btn btn-primary" id="export-btn">导出更新后的 manifest</button>
      </div>
    </div>

    <div class="top-summary">
      <div class="kpi-strip">
        <div class="kpi-cell"><div class="kpi-label">待审核</div><div class="kpi-value accent" id="stat-unset">0</div></div>
        <div class="kpi-cell"><div class="kpi-label">正确</div><div class="kpi-value" id="stat-correct">0</div></div>
        <div class="kpi-cell"><div class="kpi-label">错误</div><div class="kpi-value" id="stat-wrong">0</div></div>
        <div class="kpi-cell"><div class="kpi-label">片段总数</div><div class="kpi-value" id="stat-total">0</div></div>
        <div class="kpi-cell"><div class="kpi-label">分组数</div><div class="kpi-value" id="stat-groups">0</div></div>
      </div>
      <div class="dist-bar-wrap" id="group-dist-wrap">
        <div class="dist-head">
          <span><strong>分组分布</strong> · 点击色块可筛选</span>
          <span class="num" id="reviewed-progress-label">已复核 0 / 0</span>
        </div>
        <div class="dist-track" id="group-dist-track"></div>
        <div class="dist-legend" id="group-dist-legend"></div>
      </div>
    </div>

    <div class="handoff-bar">
      <div class="handoff-copy">
        <span class="handoff-title">AI 复核命令</span>
        <span class="cmd-hint" id="cmd-hint"></span>
      </div>
      <button type="button" class="btn btn-sm" id="copy-cmd-btn">复制命令</button>
    </div>

    <div class="utabs" role="tablist">
      <button type="button" class="utab active" data-filter="all">全部 <span class="utab-count" id="c-all">0</span></button>
      <button type="button" class="utab" data-filter="correct">正确 <span class="utab-count" id="c-correct">0</span></button>
      <button type="button" class="utab" data-filter="wrong">错误 <span class="utab-count" id="c-wrong">0</span></button>
      <button type="button" class="utab" data-filter="unset">未判定 <span class="utab-count" id="c-unset">0</span></button>
    </div>

    <div class="toolbar">
      <div class="toolbar-left">
        <input id="search" class="input search-input" type="search" placeholder="搜索文件名、标签或分组" />
        <select id="group-filter" class="select"><option value="all">全部分组</option></select>
      </div>
      <div class="toolbar-right">
        <div class="seg" role="group" aria-label="视图模式">
          <button type="button" class="active" id="mode-grid">网格</button>
          <button type="button" id="mode-list">列表</button>
        </div>
        <label class="btn" style="cursor:pointer;">导入标注<input id="import-input" type="file" accept="application/json" style="display:none" /></label>
        <button type="button" class="btn btn-ghost" id="reset-btn">重置</button>
      </div>
    </div>

    <datalist id="group-options"></datalist>
    <div id="empty-hint" class="empty hidden">没有符合筛选条件的片段</div>
    <div class="grid" id="grid"></div>
    <div class="table-wrap hidden" id="list-wrap">
      <table>
        <thead>
          <tr>
            <th>文件名</th>
            <th>目录</th>
            <th>判定</th>
            <th>分组</th>
            <th class="tr">进球点</th>
            <th>操作</th>
          </tr>
        </thead>
        <tbody id="list-tbody"></tbody>
      </table>
    </div>
  </main>
</div>
<div class="toast" id="toast" role="status"></div>
<script id="clip-data" type="application/json">__DATA_JSON__</script>
<script>
(function () {
  const DATA = JSON.parse(document.getElementById('clip-data').textContent);
  const clips = DATA.clips.map(c => ({
    ...c,
    groupId: c.groupId || '',
    reviewVerdict: (c.reviewVerdict === 'correct' || c.reviewVerdict === 'wrong') ? c.reviewVerdict : 'unset',
    tags: Array.isArray(c.tags) ? c.tags.filter(t => typeof t === 'string' && t.trim()) : [],
  }));
  const original = clips.map(c => ({ reviewVerdict: c.reviewVerdict, tags: c.tags.slice(), groupId: c.groupId }));
  const storageKey = 'cliphoop-review-ui:' + DATA.manifest + ':' + clips.length;
  const clipKey = c => String(c.clipId || c.fileName || ('clip_' + c._index));
  const grid = document.getElementById('grid');
  const tbody = document.getElementById('list-tbody');
  const groupOptions = document.getElementById('group-options');
  const groupFilter = document.getElementById('group-filter');
  const searchInput = document.getElementById('search');
  let statusFilter = 'all';
  let layoutMode = 'grid';
  let selectedIdx = 0;

  function toast(msg) {
    const el = document.getElementById('toast');
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toast._t);
    toast._t = setTimeout(() => el.classList.remove('show'), 2000);
  }
  function loadOverrides() {
    try {
      const raw = localStorage.getItem(storageKey);
      if (!raw) return;
      const map = JSON.parse(raw);
      clips.forEach(c => {
        const o = map[clipKey(c)];
        if (!o) return;
        if (o.reviewVerdict === 'correct' || o.reviewVerdict === 'wrong' || o.reviewVerdict === 'unset') c.reviewVerdict = o.reviewVerdict;
        if (Array.isArray(o.tags)) c.tags = o.tags.filter(t => typeof t === 'string' && t.trim());
        if (typeof o.groupId === 'string') c.groupId = o.groupId;
      });
    } catch (_) {}
  }
  function saveOverrides() {
    const map = {};
    clips.forEach(c => { map[clipKey(c)] = { reviewVerdict: c.reviewVerdict, tags: c.tags, groupId: c.groupId }; });
    try { localStorage.setItem(storageKey, JSON.stringify(map)); } catch (_) {}
  }
  function escapeHtml(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, ch => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
  }
  function clipSrc(c) {
    if (!c._src) return '';
    return c._src.split('/').map(seg => seg === '..' || seg === '.' ? seg : encodeURIComponent(seg)).join('/');
  }
  function verdictPill(v) {
    if (v === 'correct') return '<span class="pill pill-ok">正确</span>';
    if (v === 'wrong') return '<span class="pill pill-bad">错误</span>';
    return '<span class="pill pill-neutral">未判定</span>';
  }
  function groupList() {
    const seen = new Set();
    clips.forEach(c => { if (c.groupId && c.groupId.trim()) seen.add(c.groupId.trim()); });
    return Array.from(seen).sort((a, b) => a.localeCompare(b, 'zh-CN'));
  }
  function refreshGroupOptions() {
    const groups = groupList();
    groupOptions.innerHTML = groups.map(g => '<option value="' + escapeHtml(g) + '"></option>').join('');
    const current = groupFilter.value || 'all';
    groupFilter.innerHTML = '<option value="all">全部分组</option>' + groups.map(g => '<option value="' + escapeHtml(g) + '">' + escapeHtml(g) + '</option>').join('');
    groupFilter.value = groups.includes(current) ? current : 'all';
  }
  function renderGroupDist() {
    const wrap = document.getElementById('group-dist-wrap');
    const track = document.getElementById('group-dist-track');
    const legend = document.getElementById('group-dist-legend');
    const countsByGroup = {};
    clips.forEach(c => {
      const k = (c.groupId && c.groupId.trim()) ? c.groupId.trim() : '未分组';
      countsByGroup[k] = (countsByGroup[k] || 0) + 1;
    });
    const entries = Object.entries(countsByGroup).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0], 'zh-CN'));
    if (!clips.length) { wrap.classList.add('hidden'); return; }
    wrap.classList.remove('hidden');
    const shades = ['#1b6c80', '#2c8296', '#4697a9', '#64adbd', '#84c2cf', '#a6d5df', '#c6e5ec'];
    track.innerHTML = '';
    legend.innerHTML = '';
    entries.forEach(([name, count], i) => {
      const col = shades[Math.min(i, shades.length - 1)];
      const seg = document.createElement('button');
      seg.type = 'button';
      seg.className = 'dist-seg';
      seg.style.flexGrow = String(count);
      seg.style.background = col;
      seg.title = name + ' (' + count + ' 条)';
      seg.addEventListener('click', () => {
        if (name !== '未分组') { groupFilter.value = groupFilter.value === name ? 'all' : name; applyFilters(); }
      });
      track.appendChild(seg);
      if (i < 8) {
        const chip = document.createElement('button');
        chip.type = 'button';
        chip.className = 'dist-chip';
        chip.innerHTML = '<i style="background:' + col + '"></i><span>' + escapeHtml(name) + ' ' + count + '</span>';
        chip.addEventListener('click', () => {
          if (name !== '未分组') { groupFilter.value = groupFilter.value === name ? 'all' : name; applyFilters(); }
        });
        legend.appendChild(chip);
      }
    });
  }
  function updateStats() {
    const counts = { correct: 0, wrong: 0, unset: 0 };
    clips.forEach(c => counts[c.reviewVerdict]++);
    const reviewed = counts.correct + counts.wrong;
    document.getElementById('stat-total').textContent = clips.length;
    document.getElementById('stat-correct').textContent = counts.correct;
    document.getElementById('stat-wrong').textContent = counts.wrong;
    document.getElementById('stat-unset').textContent = counts.unset;
    document.getElementById('stat-groups').textContent = groupList().length;
    document.getElementById('nav-count').textContent = clips.length;
    document.getElementById('top-queue-pill').textContent = '待审 ' + counts.unset;
    document.getElementById('reviewed-progress-label').textContent = '已复核 ' + reviewed + ' / ' + clips.length;
    document.getElementById('c-all').textContent = clips.length;
    document.getElementById('c-correct').textContent = counts.correct;
    document.getElementById('c-wrong').textContent = counts.wrong;
    document.getElementById('c-unset').textContent = counts.unset;
    renderGroupDist();
  }
  function filteredIndices() {
    const q = (searchInput.value || '').trim().toLowerCase();
    const group = groupFilter.value || 'all';
    const out = [];
    clips.forEach((c, idx) => {
      const hay = [c.clipId, c.fileName, c.groupId, c.clipPath, ...c.tags].filter(Boolean).join(' ').toLowerCase();
      if ((statusFilter === 'all' || c.reviewVerdict === statusFilter) && (group === 'all' || c.groupId === group) && (!q || hay.includes(q))) out.push(idx);
    });
    return out;
  }
  function applyFilters() {
    const vis = filteredIndices();
    const set = new Set(vis);
    grid.querySelectorAll('.card').forEach(el => el.style.display = set.has(Number(el.dataset.index)) ? '' : 'none');
    tbody.querySelectorAll('tr').forEach(el => el.style.display = set.has(Number(el.dataset.index)) ? '' : 'none');
    document.getElementById('empty-hint').classList.toggle('hidden', vis.length > 0);
    grid.classList.toggle('hidden', layoutMode !== 'grid' || !vis.length);
    document.getElementById('list-wrap').classList.toggle('hidden', layoutMode !== 'list' || !vis.length);
  }
  function selectIdx(idx, scroll) {
    selectedIdx = idx;
    grid.querySelectorAll('.card').forEach(el => el.classList.toggle('selected', Number(el.dataset.index) === idx));
    tbody.querySelectorAll('tr').forEach(el => el.style.background = Number(el.dataset.index) === idx ? 'var(--raised)' : '');
    const el = document.querySelector((layoutMode === 'grid' ? '#grid .card' : '#list-tbody tr') + '[data-index="' + idx + '"]');
    if (el && scroll) el.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }
  function setVerdict(idx, v) {
    const c = clips[idx];
    if (!c) return;
    c.reviewVerdict = v;
    const card = grid.querySelector('.card[data-index="' + idx + '"]');
    if (card) {
      card.classList.remove('correct', 'wrong');
      if (v === 'correct' || v === 'wrong') card.classList.add(v);
      card.querySelector('.verdict-slot').innerHTML = verdictPill(v);
      card.querySelectorAll('[data-verdict]').forEach(b => b.classList.toggle('active', b.dataset.verdict === v));
    }
    const row = tbody.querySelector('tr[data-index="' + idx + '"]');
    if (row) {
      row.querySelector('.verdict-slot').innerHTML = verdictPill(v);
      row.querySelectorAll('[data-verdict]').forEach(b => b.classList.toggle('active', b.dataset.verdict === v));
    }
    saveOverrides();
    updateStats();
    applyFilters();
  }
  function seekClip(idx) {
    const c = clips[idx];
    if (layoutMode !== 'grid') setLayout('grid');
    const el = grid.querySelector('.card[data-index="' + idx + '"] video');
    if (el) {
      try { el.currentTime = c && c.shotInClip != null ? Math.max(0, Number(c.shotInClip) - 2.0) : 0; el.play().catch(() => {}); } catch (_) {}
    }
    selectIdx(idx, true);
  }
  function setLayout(mode) {
    layoutMode = mode;
    document.getElementById('mode-grid').classList.toggle('active', mode === 'grid');
    document.getElementById('mode-list').classList.toggle('active', mode === 'list');
    applyFilters();
  }
  function renderTags(card, c) {
    card.querySelector('.tag-list').innerHTML = c.tags.map((t, i) =>
      '<span class="tag">' + escapeHtml(t) + '<button type="button" aria-label="移除标签" data-remove-tag="' + i + '">×</button></span>'
    ).join('');
  }
  function render() {
    grid.innerHTML = '';
    tbody.innerHTML = '';
    clips.forEach((c, idx) => {
      const card = document.createElement('article');
      card.className = 'card' + (c.reviewVerdict === 'correct' || c.reviewVerdict === 'wrong' ? ' ' + c.reviewVerdict : '') + (idx === selectedIdx ? ' selected' : '');
      card.dataset.index = String(idx);
      const displayName = c.fileName || (c.clipId ? c.clipId.split('/').pop() : ('clip_' + (idx + 1)));
      card.innerHTML =
        '<div class="video-wrap">' +
          '<video controls preload="metadata" playsinline></video>' +
          '<div class="video-error">' +
            '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="4" width="20" height="16" rx="2"/><path d="M10 9l5 3-5 3V9z"/></svg>' +
            '<div class="video-err-title">浏览器暂不支持预览该编码</div>' +
            '<div class="video-err-sub">' + escapeHtml(displayName) + '</div>' +
            '<button type="button" class="btn btn-sm" data-copy-path="1">复制路径</button>' +
          '</div>' +
        '</div>' +
        '<div class="card-body">' +
          '<div class="card-head">' +
            '<strong class="card-title" title="' + escapeHtml(c.clipId || c.clipPath || displayName) + '">' + escapeHtml(displayName) + '</strong>' +
            '<span class="verdict-slot">' + verdictPill(c.reviewVerdict) + '</span>' +
          '</div>' +
          '<div class="card-submeta">' +
            '<div class="card-submeta-left">' +
              (c.shotInClip != null ? '<span>进球点 ' + Number(c.shotInClip).toFixed(2) + 's</span>' : '<span>–</span>') +
              '<span class="duration"></span>' +
            '</div>' +
            '<button type="button" class="btn btn-sm btn-ghost" data-seek="1" style="height:24px;padding:0 6px;">跳到进球</button>' +
          '</div>' +
          '<div class="verdict-row">' +
            '<button type="button" class="btn btn-sm btn-pos' + (c.reviewVerdict === 'correct' ? ' active' : '') + '" data-verdict="correct">正确</button>' +
            '<button type="button" class="btn btn-sm btn-neg' + (c.reviewVerdict === 'wrong' ? ' active' : '') + '" data-verdict="wrong">错误</button>' +
            '<button type="button" class="btn btn-sm btn-neutral' + (c.reviewVerdict === 'unset' ? ' active' : '') + '" data-verdict="unset">未定</button>' +
          '</div>' +
          '<div class="r-fields">' +
            '<input class="tag-input" maxlength="40" placeholder="添加标签后回车" />' +
            '<input class="group-input" list="group-options" maxlength="80" placeholder="分组名称" />' +
          '</div>' +
          '<div class="tag-list"></div>' +
        '</div>';
      const video = card.querySelector('video');
      video.src = clipSrc(c);
      video.addEventListener('loadedmetadata', () => {
        if (Number.isFinite(video.duration)) card.querySelector('.duration').textContent = '· ' + video.duration.toFixed(1) + 's';
      });
      video.addEventListener('error', () => { card.querySelector('.video-wrap').classList.add('is-error'); });
      card.querySelector('[data-copy-path]').addEventListener('click', ev => {
        ev.stopPropagation();
        const p = c.clipPath || c.fileName || '';
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(p).then(() => toast('已复制路径')).catch(() => toast(p));
        } else toast(p);
      });
      card.addEventListener('click', () => selectIdx(idx, false));
      card.querySelector('[data-seek]').addEventListener('click', () => seekClip(idx));
      card.querySelectorAll('[data-verdict]').forEach(btn => btn.addEventListener('click', () => setVerdict(idx, btn.dataset.verdict)));
      const tagInput = card.querySelector('.tag-input');
      tagInput.addEventListener('keydown', ev => {
        if (ev.key !== 'Enter') return;
        ev.preventDefault();
        const val = tagInput.value.trim();
        if (!val) return;
        if (!c.tags.includes(val)) c.tags.push(val);
        tagInput.value = '';
        renderTags(card, c);
        saveOverrides();
        applyFilters();
      });
      card.querySelector('.tag-list').addEventListener('click', ev => {
        const btn = ev.target.closest('[data-remove-tag]');
        if (!btn) return;
        c.tags.splice(Number(btn.dataset.removeTag), 1);
        renderTags(card, c);
        saveOverrides();
        applyFilters();
      });
      const groupInput = card.querySelector('.group-input');
      groupInput.value = c.groupId || '';
      groupInput.addEventListener('change', () => {
        c.groupId = groupInput.value.trim();
        saveOverrides();
        refreshGroupOptions();
        updateStats();
        applyFilters();
      });
      renderTags(card, c);
      grid.appendChild(card);

      const tr = document.createElement('tr');
      tr.dataset.index = String(idx);
      tr.innerHTML =
        '<td class="mono td-ellipsis" title="' + escapeHtml(c.clipId || '') + '">' + escapeHtml(c.fileName || c.clipId || ('#' + (idx + 1))) + '</td>' +
        '<td class="td-ellipsis" title="' + escapeHtml(c.clipPath || '') + '">' + escapeHtml(c.clipPath ? c.clipPath.split('/').slice(-2, -1)[0] || '–' : '–') + '</td>' +
        '<td><span class="verdict-slot">' + verdictPill(c.reviewVerdict) + '</span></td>' +
        '<td>' + escapeHtml(c.groupId || '–') + '</td>' +
        '<td class="tr mono">' + (c.shotInClip != null ? Number(c.shotInClip).toFixed(2) + 's' : '–') + '</td>' +
        '<td><div class="verdict-row">' +
          '<button type="button" class="btn btn-sm btn-pos' + (c.reviewVerdict === 'correct' ? ' active' : '') + '" data-verdict="correct">正确</button>' +
          '<button type="button" class="btn btn-sm btn-neg' + (c.reviewVerdict === 'wrong' ? ' active' : '') + '" data-verdict="wrong">错误</button>' +
          '<button type="button" class="btn btn-sm btn-ghost" data-seek="1">定位</button>' +
        '</div></td>';
      tr.querySelectorAll('[data-verdict]').forEach(btn => btn.addEventListener('click', () => setVerdict(idx, btn.dataset.verdict)));
      tr.querySelector('[data-seek]').addEventListener('click', () => seekClip(idx));
      tbody.appendChild(tr);
    });
    refreshGroupOptions();
    updateStats();
    applyFilters();
  }
  function downloadJson(obj, name) {
    const blob = new Blob([JSON.stringify(obj, null, 2)], { type: 'application/json' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = name;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 2000);
  }
  function exportManifest() {
    downloadJson(clips.map(c => { const o = {}; Object.keys(c).forEach(k => { if (!k.startsWith('_')) o[k] = c[k]; }); return o; }), 'clips_manifest_reviewed.json');
    toast('已导出 clips_manifest_reviewed.json');
  }
  function exportAiReview() {
    const counts = { total: clips.length, correct: 0, wrong: 0, unset: 0 };
    const items = clips.map(c => { counts[c.reviewVerdict]++; const o = {}; Object.keys(c).forEach(k => { if (!k.startsWith('_')) o[k] = c[k]; }); return o; });
    downloadJson({
      schemaVersion: 1,
      manifest: DATA.manifest || '',
      exportedAt: new Date().toISOString(),
      summary: counts,
      promptHint: '请基于 clipPath/shotInClip/localVerdict 逐条复核进球真伪（排查砸筐弹飞、擦板未进、三不沾误检），并回填 reviewVerdict (correct|wrong)。',
      items,
    }, 'ai_review_manifest.json');
    toast('已导出 ai_review_manifest.json');
  }
  const cmdHintText = 'cliphoop review --manifest "' + (DATA.manifest || 'clips_manifest.json') + '" --json';
  document.getElementById('cmd-hint').textContent = cmdHintText;
  document.getElementById('page-title').textContent = DATA.title || 'ClipHoop 审片工作台';
  document.getElementById('topbar-title').textContent = DATA.title || '审片工作台';
  document.getElementById('manifest-path').textContent = DATA.manifest || '';
  document.getElementById('export-btn').addEventListener('click', exportManifest);
  document.getElementById('export-ai-btn').addEventListener('click', exportAiReview);
  document.getElementById('copy-cmd-btn').addEventListener('click', () => {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(cmdHintText).then(() => toast('已复制命令')).catch(() => toast('请手动复制'));
    }
  });
  document.getElementById('mode-grid').addEventListener('click', () => setLayout('grid'));
  document.getElementById('mode-list').addEventListener('click', () => setLayout('list'));
  document.querySelectorAll('.utabs .utab[data-filter]').forEach(tab => {
    tab.addEventListener('click', () => {
      statusFilter = tab.dataset.filter;
      document.querySelectorAll('.utabs .utab[data-filter]').forEach(t => t.classList.toggle('active', t === tab));
      applyFilters();
    });
  });
  document.addEventListener('keydown', e => {
    const tag = (e.target && e.target.tagName) ? e.target.tagName.toLowerCase() : '';
    if (tag === 'input' || tag === 'textarea' || tag === 'select') return;
    const vis = filteredIndices();
    if (!vis.length) return;
    if (e.key === 'ArrowRight' || e.key === 'j' || e.key === 'J') { e.preventDefault(); selectIdx(vis[(vis.indexOf(selectedIdx) + 1) % vis.length], true); }
    else if (e.key === 'ArrowLeft' || e.key === 'k' || e.key === 'K') { e.preventDefault(); selectIdx(vis[(vis.indexOf(selectedIdx) - 1 + vis.length) % vis.length], true); }
    else if (e.key === ' ') {
      e.preventDefault();
      const el = grid.querySelector('.card[data-index="' + selectedIdx + '"] video');
      if (el) { if (el.paused) el.play().catch(() => {}); else el.pause(); }
    }
    else if (e.key === '1' || e.key === 'y' || e.key === 'Y') { e.preventDefault(); setVerdict(selectedIdx, 'correct'); }
    else if (e.key === '2' || e.key === 'n' || e.key === 'N') { e.preventDefault(); setVerdict(selectedIdx, 'wrong'); }
    else if (e.key === '0') { e.preventDefault(); setVerdict(selectedIdx, 'unset'); }
    else if (e.key === 'r' || e.key === 'R') { e.preventDefault(); seekClip(selectedIdx); }
  });
  searchInput.addEventListener('input', applyFilters);
  groupFilter.addEventListener('change', applyFilters);
  document.getElementById('reset-btn').addEventListener('click', () => {
    if (!window.confirm('确定重置本页所有判定、标签和分组修改吗？')) return;
    try { localStorage.removeItem(storageKey); } catch (_) {}
    clips.forEach((c, i) => { c.reviewVerdict = original[i].reviewVerdict; c.tags = original[i].tags.slice(); c.groupId = original[i].groupId; });
    render();
    toast('已重置标注');
  });
  document.getElementById('import-input').addEventListener('change', async ev => {
    const file = ev.target.files && ev.target.files[0];
    if (!file) return;
    try {
      const parsed = JSON.parse(await file.text());
      const arr = Array.isArray(parsed) ? parsed : (Array.isArray(parsed.clips) ? parsed.clips : (Array.isArray(parsed.items) ? parsed.items : []));
      const byKey = {};
      arr.forEach(item => { if (item && (item.clipId || item.fileName)) byKey[String(item.clipId || item.fileName)] = item; });
      clips.forEach(c => {
        const item = byKey[clipKey(c)];
        if (!item) return;
        if (item.reviewVerdict === 'correct' || item.reviewVerdict === 'wrong' || item.reviewVerdict === 'unset') c.reviewVerdict = item.reviewVerdict;
        if (Array.isArray(item.tags)) c.tags = item.tags.filter(t => typeof t === 'string' && t.trim());
        if (typeof item.groupId === 'string') c.groupId = item.groupId;
      });
      saveOverrides();
      render();
      toast('已导入标注');
    } catch (err) { window.alert('导入失败：' + err.message); }
  });
  loadOverrides();
  render();
})();
</script>
</body>
</html>
"#####;
    let html = template
        .replace("__LOGO_DATA_URI__", &logo_uri)
        .replace("__TITLE__", &escape_html_text(&title))
        .replace("__DATA_JSON__", &data_json);
    std::fs::write(&output_path, html)
        .map_err(|e| format!("failed to write review UI {}: {e}", output_path.display()))?;
    let groups: Vec<String> = group_names.into_iter().collect();
    let payload = json!({
        "html": output_path.display().to_string(),
        "manifest": args.manifest.display().to_string(),
        "clipCount": data["clips"].as_array().map(Vec::len).unwrap_or(0),
        "groups": groups,
    });
    write_json(&payload, None, true)
}

fn run_analyze(args: AnalyzeArgs) -> Result<(), String> {
    validate_scan_request(&args)?;
    let manual_rim_mark = args.rim_box.as_deref().map(parse_rim_box).transpose()?;
    let ai_enabled = args.ai_decision;
    let ai_mode_label = if ai_enabled {
        args.ai_mode.as_str()
    } else {
        "local"
    };
    let effective_ai_model = args.ai_model.clone();
    let camera_mode: CameraMode = args.mode.into();
    let mode_label = match camera_mode {
        CameraMode::Fixed => "fixed",
        CameraMode::Dynamic => "dynamic",
    };

    // Validate cloud decision settings and API key before spawning background worker or decoding video.
    let decision_setup = if ai_enabled {
        let provider: GoalDecisionProvider = args.ai_provider.into();
        let decision_cfg = GoalDecisionConfig {
            provider,
            model: effective_ai_model,
            resolution: args.ai_resolution.as_str().to_string(),
            base_url: args.ai_base_url.clone(),
            pre_seconds: args.ai_clip_pre,
            post_seconds: args.ai_clip_post,
            clip_height: args.ai_clip_height,
            keyframe_count: args.ai_frames,
            confirm_threshold: args.ai_confirm_threshold,
            review_threshold: args.ai_review_threshold,
            concurrency: args.ai_concurrency,
            max_candidates: args.ai_max_candidates,
            timeout_secs: args.ai_timeout,
            max_attempts: args.ai_max_attempts,
            // Wide-recall scan has no on-device verdict to fall back to; failures stay errors.
            fallback_on_error: args.ai_mode != CliAiMode::Scan && !args.ai_no_fallback,
            cache_dir: args.ai_cache_dir.clone(),
            ..GoalDecisionConfig::default()
        };
        decision_cfg.validate()?;
        let api_key = resolve_api_key(
            provider,
            args.api_key.as_deref(),
            args.ai_api_key_file.as_deref(),
            args.ai_base_url.as_deref(),
        )?;
        Some((decision_cfg, api_key))
    } else {
        None
    };

    // Detached background launcher (--background)
    if args.background && !args.background_worker {
        let job_dir = args
            .out_dir
            .clone()
            .unwrap_or_else(|| default_out_dir_for_video(&args.video, "cliphoop"));
        let raw_args: Vec<String> = std::env::args().collect();
        let state = jobs::spawn_background_analyze(
            &job_dir,
            &args.video,
            mode_label,
            ai_enabled,
            ai_mode_label,
            &raw_args,
        )?;
        let val = serde_json::to_value(&state).map_err(|e| e.to_string())?;
        return write_json(&val, args.output.as_deref(), args.pretty || !args.json);
    }

    let mut reporter = if let Some(ref out_dir) = args.out_dir {
        Some(jobs::JobProgressReporter::init_with_ai_mode(
            out_dir,
            &args.video,
            mode_label,
            ai_enabled,
            ai_mode_label,
            Some(std::process::id()),
        )?)
    } else {
        None
    };

    let run_result = run_analyze_inner(
        &args,
        manual_rim_mark,
        decision_setup,
        camera_mode,
        reporter.as_mut(),
    );

    match run_result {
        Ok(payload) => {
            if let Some(ref mut rep) = reporter {
                let result_text =
                    serde_json::to_string_pretty(&payload).map_err(|e| e.to_string())?;
                jobs::write_atomic(&rep.result_path, result_text.as_bytes())?;
                rep.mark_completed()?;
            }
            if args.background_worker {
                if let Some(ref out_path) = args.output {
                    write_json(&payload, Some(out_path.as_path()), args.pretty)?;
                }
                Ok(())
            } else {
                write_json(&payload, args.output.as_deref(), args.pretty)
            }
        }
        Err(err) => {
            if let Some(ref mut rep) = reporter {
                let _ = rep.mark_failed(&err);
            }
            Err(err)
        }
    }
}

fn run_analyze_inner(
    args: &AnalyzeArgs,
    manual_rim_mark: Option<RimMarkBox>,
    decision_setup: Option<(GoalDecisionConfig, String)>,
    camera_mode: CameraMode,
    mut reporter: Option<&mut jobs::JobProgressReporter>,
) -> Result<Value, String> {
    let model_path = args
        .model
        .clone()
        .unwrap_or_else(models::resolve_default_goal_model_path);
    let sensitivity_mode: DetectionSensitivity = args.sensitivity.into();
    let ep_kind: ExecutionProviderKind = args.ep.into();

    let mut cfg = VideoAnalysisConfig {
        inference_config: InferenceConfig {
            confidence_threshold: args.conf,
            ..InferenceConfig::default()
        },
        frame_skip: args.frame_skip,
        calibration_frames: args.calibration_frames,
        start_time: args.start,
        end_time: args.end,
        camera_mode,
        sensitivity: sensitivity_mode,
        periodic_recalibration_interval: if camera_mode == CameraMode::Dynamic {
            None
        } else {
            Some(60.0)
        },
        rotate180: args.rotate180,
        // When cloud decision review is active, forward local Ambiguous candidates as well so
        // the cloud model can rescue borderline goals while fallback still honors --emit-ambiguous.
        emit_ambiguous_goals: args.emit_ambiguous || decision_setup.is_some(),
        ..VideoAnalysisConfig::default()
    };
    if let Some(mark) = manual_rim_mark {
        cfg.initial_calibrated_box = Some(mark.rect);
    }

    let mut det_opts = OnnxDetectorOptions {
        inference_config: cfg.inference_config.clone(),
        preferred_ep: ep_kind,
        ..OnnxDetectorOptions::default()
    };
    if let Some(t) = args.threads {
        det_opts.intra_threads = t.max(1);
    }

    if let Some(ref mut rep) = reporter {
        rep.set_stage(
            "opening",
            0.01,
            format!("加载检测模型 {}", model_path.display()),
        );
    }
    let mut detector =
        OnnxGoalDetector::from_file(&model_path, det_opts).map_err(|e| e.to_string())?;
    let decode_opts = FfmpegDecodeOptions {
        hwaccel: args.hwaccel.into(),
        threads: args.ffmpeg_threads.max(1),
    };
    if args.ai_mode == CliAiMode::Scan {
        let Some((decision_cfg, api_key)) = decision_setup else {
            return Err("--ai-mode scan requires --ai-decision".to_string());
        };
        return run_analyze_scan_mode(
            args,
            manual_rim_mark,
            &cfg,
            &model_path,
            ep_kind,
            detector,
            decode_opts,
            decision_cfg,
            api_key,
            reporter,
        );
    }
    let source_probe = if decision_setup.is_some() {
        Some(ffmpeg::probe_video(&args.video).map_err(|e| e.to_string())?)
    } else {
        None
    };
    if let Some(ref mut rep) = reporter {
        rep.set_stage(
            "opening",
            0.02,
            format!("打开视频 {}", args.video.display()),
        );
    }
    let mut source = ffmpeg::FfmpegFrameSource::open(
        &args.video,
        args.start,
        args.end,
        args.rotate180,
        decode_opts,
    )
    .map_err(|e| e.to_string())?;
    let active_hwaccel = source.active_hwaccel().unwrap_or("cpu");
    let video_meta = source.metadata().clone();

    if let Some(ref mut rep) = reporter {
        rep.set_stage(
            "calibrating",
            0.03,
            if manual_rim_mark.is_some() {
                "使用手动篮筐坐标开始检测".to_string()
            } else {
                format!(
                    "开始自动校准与端侧检测（{}×{} @ {:.1}fps，时长 {:.1}s）",
                    video_meta.width, video_meta.height, video_meta.fps, video_meta.duration
                )
            },
        );
    }

    let reporter_cell = std::cell::RefCell::new(reporter);
    let last_progress_ts = std::cell::Cell::new(args.start.unwrap_or(0.0));
    let mut initial_calibrated_logged = false;
    let mut live_event_idx = 0usize;
    let pipeline_out = GoalAnalysisPipeline::run(
        &mut source,
        &mut detector,
        PipelineOptions {
            config: cfg,
            manual_rim_mark,
            cancel_token: None,
        },
        |prog| {
            last_progress_ts.set(prog.timestamp);
            if let Some(rep) = reporter_cell.borrow_mut().as_deref_mut() {
                rep.update_pipeline_progress(
                    prog.frames_read,
                    prog.frames_inferred,
                    prog.timestamp,
                    prog.progress,
                );
            }
        },
        |ev| {
            if let Some(rep) = reporter_cell.borrow_mut().as_deref_mut() {
                match ev {
                    AnalysisEvent::Calibrated { box_rect } => {
                        let msg = if !initial_calibrated_logged {
                            initial_calibrated_logged = true;
                            format!(
                                "rim calibrated x={:.3} y={:.3} w={:.3} h={:.3}",
                                box_rect.x, box_rect.y, box_rect.width, box_rect.height
                            )
                        } else if camera_mode == CameraMode::Dynamic {
                            format!(
                                "dynamic rim snap t~{:.1}s x={:.3} y={:.3} w={:.3} h={:.3}",
                                last_progress_ts.get(),
                                box_rect.x,
                                box_rect.y,
                                box_rect.width,
                                box_rect.height
                            )
                        } else {
                            format!(
                                "rim recalibrated t~{:.1}s x={:.3} y={:.3} w={:.3} h={:.3}",
                                last_progress_ts.get(),
                                box_rect.x,
                                box_rect.y,
                                box_rect.width,
                                box_rect.height
                            )
                        };
                        rep.append_log("calibrating", &msg);
                    }
                    AnalysisEvent::EventDetected {
                        timestamp, verdict, ..
                    } if *verdict != GoalVerdict::Missed => {
                        live_event_idx += 1;
                        rep.record_event(jobs::ProgressEventItem {
                            index: live_event_idx,
                            timestamp: *timestamp,
                            start: Some((*timestamp - 4.0).max(0.0)),
                            end: Some(*timestamp + 2.0),
                            status: local_status_str(*verdict).to_string(),
                            verdict: Some(format!("{verdict:?}").to_lowercase()),
                            probability: None,
                            outcome: None,
                            clip: None,
                            evidence: None,
                        });
                    }
                    _ => {}
                }
            }
        },
    )
    .map_err(|e| e.to_string())?;
    let mut reporter = reporter_cell.into_inner();

    let mut parity_events = Vec::new();
    let mut warnings: Vec<String> = Vec::new();
    let mut made_count = 0usize;
    let mut ambiguous_count = 0usize;
    let lead_time = 4.0;
    let trail_time = 2.0;

    let ai_decision_report = if let Some((decision_cfg, api_key)) = decision_setup {
        let mut latest_rim = pipeline_out.locked_rim_box;
        let mut candidates = Vec::new();
        for ev in &pipeline_out.result.events {
            match ev {
                AnalysisEvent::Calibrated { box_rect } => {
                    latest_rim = Some(*box_rect);
                }
                AnalysisEvent::EventDetected {
                    timestamp,
                    verdict,
                    evidence,
                    ..
                } => {
                    if *verdict == GoalVerdict::Missed {
                        continue;
                    }
                    let confidence = match verdict {
                        GoalVerdict::Made => 0.9,
                        GoalVerdict::Ambiguous => 0.5,
                        GoalVerdict::Missed => 0.0,
                    };
                    let distance = evidence
                        .as_ref()
                        .and_then(|e| e.entry_offset)
                        .unwrap_or(0.0);
                    candidates.push(GoalCandidate {
                        index: candidates.len() + 1,
                        timestamp: *timestamp,
                        confidence,
                        distance,
                        rim_box: latest_rim,
                        local_verdict: *verdict,
                        local_evidence: evidence.clone(),
                    });
                }
                _ => {}
            }
        }

        if candidates.len() > decision_cfg.max_candidates {
            warnings.push(format!(
                "candidate cap reached ({} > {}); extra candidates skipped from cloud review",
                candidates.len(),
                decision_cfg.max_candidates
            ));
            candidates.truncate(decision_cfg.max_candidates);
        }

        if let Some(ref mut rep) = reporter {
            rep.set_stage(
                "reviewing",
                0.70,
                format!(
                    "正在切候选片段并调用云端 AI 复核（共 {} 个候选）",
                    candidates.len()
                ),
            );
        }

        let probed = source_probe.as_ref().unwrap_or(&video_meta);
        let provider = decision_cfg.provider;
        let (batch, report, model_name) = run_cloud_decision_review(
            &args.video,
            &video_meta,
            (probed.width, probed.height),
            probed.fps,
            pipeline_out.locked_rim_box,
            camera_mode == CameraMode::Dynamic,
            args.rotate180,
            decode_opts.hwaccel,
            decode_opts.threads,
            candidates,
            decision_cfg,
            api_key,
            |_, _, _| {},
        )?;
        warnings.extend(batch.warnings);

        for item in &batch.items {
            if !should_emit_reviewed_event(item, args.emit_ambiguous) {
                continue;
            }
            match item.final_verdict {
                GoalVerdict::Made => made_count += 1,
                GoalVerdict::Ambiguous => ambiguous_count += 1,
                GoalVerdict::Missed => continue,
            }
            let status = local_status_str(item.final_verdict);
            parity_events.push(ParityEvent {
                index: parity_events.len() + 1,
                timestamp: item.candidate.timestamp,
                start: (item.candidate.timestamp - lead_time).max(0.0),
                end: item.candidate.timestamp + trail_time,
                status,
                verdict: item.final_verdict,
                evidence: item.candidate.local_evidence.clone(),
                local_status: Some(local_status_str(item.candidate.local_verdict)),
                local_verdict: Some(item.candidate.local_verdict),
                ai_decision: Some(event_ai_info_from_outcome(provider, &model_name, item)),
            });
        }

        Some(report)
    } else {
        for ev in &pipeline_out.result.events {
            if let AnalysisEvent::EventDetected {
                timestamp,
                verdict,
                evidence,
                ..
            } = ev
            {
                match verdict {
                    GoalVerdict::Made => made_count += 1,
                    GoalVerdict::Ambiguous => ambiguous_count += 1,
                    GoalVerdict::Missed => continue,
                }
                let status = local_status_str(*verdict);
                parity_events.push(ParityEvent {
                    index: parity_events.len() + 1,
                    timestamp: *timestamp,
                    start: (*timestamp - lead_time).max(0.0),
                    end: *timestamp + trail_time,
                    status,
                    verdict: *verdict,
                    evidence: evidence.clone(),
                    local_status: None,
                    local_verdict: None,
                    ai_decision: None,
                });
            }
        }
        None
    };

    if let Some(ref mut rep) = reporter {
        let final_items: Vec<jobs::ProgressEventItem> = parity_events
            .iter()
            .map(|e| jobs::ProgressEventItem {
                index: e.index,
                timestamp: e.timestamp,
                start: Some(e.start),
                end: Some(e.end),
                status: e.status.to_string(),
                verdict: Some(format!("{:?}", e.verdict).to_lowercase()),
                probability: e.ai_decision.as_ref().and_then(|a| a.probability),
                outcome: e
                    .ai_decision
                    .as_ref()
                    .and_then(|a| a.outcome)
                    .map(|o| format!("{o:?}")),
                clip: None,
                evidence: e
                    .evidence
                    .as_ref()
                    .and_then(|v| serde_json::to_value(v).ok()),
            })
            .collect();
        let ai_counters = ai_decision_report
            .as_ref()
            .map(|r| jobs::ProgressAiCounters {
                total: r.candidate_count,
                confirmed: r.confirmed_count,
                review: r.review_count,
                rejected: r.rejected_count,
                fallback: r.fallback_count,
                errors: r.error_count,
            });
        rep.replace_final_events(final_items, made_count, ambiguous_count, ai_counters);
        rep.set_stage("finalizing", 0.98, "正在保存分析结果");
    }

    let fps = if pipeline_out.wall_seconds > 0.0 {
        pipeline_out.frames_inferred as f64 / pipeline_out.wall_seconds
    } else {
        0.0
    };

    let rim_box_source = if manual_rim_mark.is_some() {
        Some("manual")
    } else if pipeline_out.locked_rim_box.is_some() {
        Some("auto")
    } else {
        None
    };

    let mut summary_obj = json!({
        "calibrated": pipeline_out.locked_rim_box.is_some(),
        "rimBox": pipeline_out.locked_rim_box,
        "framesRead": pipeline_out.frames_read,
        "framesInferred": pipeline_out.frames_inferred,
        "wallSeconds": pipeline_out.wall_seconds,
        "inferFps": fps,
        "madeCount": made_count,
        "ambiguousCount": ambiguous_count,
        "eventCount": parity_events.len(),
    });
    if let Some(ref rep) = reporter {
        if let Some(map) = summary_obj.as_object_mut() {
            map.insert("log".to_string(), json!(rep.log_path.display().to_string()));
            map.insert(
                "progressHtml".to_string(),
                json!(rep.html_path.display().to_string()),
            );
            map.insert(
                "stateJson".to_string(),
                json!(rep.state_path.display().to_string()),
            );
            map.insert(
                "resultJson".to_string(),
                json!(rep.result_path.display().to_string()),
            );
        }
    }

    let mut payload = json!({
        "schemaVersion": 1,
        "video": {
            "path": args.video.display().to_string(),
            "width": video_meta.width,
            "height": video_meta.height,
            "fps": video_meta.fps,
            "duration": video_meta.duration,
            "hwaccel": active_hwaccel,
            "ffmpegThreads": decode_opts.threads,
        },
        "config": {
            "aiMode": if args.ai_decision { args.ai_mode.as_str() } else { "local" },
            "cameraMode": camera_mode,
            "sensitivity": sensitivity_mode,
            "frameSkip": args.frame_skip,
            "calibrationFrames": args.calibration_frames,
            "rotate180": args.rotate180,
            "startTime": args.start,
            "endTime": args.end,
            "conf": args.conf,
            "emitAmbiguous": args.emit_ambiguous,
            "rimBox": pipeline_out.locked_rim_box,
            "rimBoxSource": rim_box_source,
        },
        "model": {
            "path": model_path.display().to_string(),
            "requestedEp": ep_kind.as_str(),
            "activeEp": pipeline_out.active_ep.as_str(),
        },
        "summary": summary_obj,
        "events": parity_events,
        "warnings": warnings,
    });

    if let Some(report) = ai_decision_report {
        if let Some(obj) = payload.as_object_mut() {
            obj.insert(
                "aiDecision".to_string(),
                serde_json::to_value(report).map_err(|e| e.to_string())?,
            );
        }
    }

    Ok(payload)
}

fn lowercase_label_set(labels: &BTreeSet<String>) -> BTreeSet<String> {
    labels.iter().map(|s| s.to_lowercase()).collect()
}

/// Runs the wide-recall ball scan -> cloud adjudication mode (the legacy `--decision-model`
/// pipeline): auto rim locate (fixed) or dynamic tracking, 8 fps basketball scan, hit clustering,
/// then cloud adjudication of every candidate with no on-device verdict fallback.
#[allow(clippy::too_many_arguments)]
fn run_analyze_scan_mode(
    args: &AnalyzeArgs,
    manual_rim_mark: Option<RimMarkBox>,
    cfg: &VideoAnalysisConfig,
    model_path: &Path,
    ep_kind: ExecutionProviderKind,
    mut detector: OnnxGoalDetector,
    decode_opts: FfmpegDecodeOptions,
    decision_cfg: GoalDecisionConfig,
    api_key: String,
    mut reporter: Option<&mut jobs::JobProgressReporter>,
) -> Result<Value, String> {
    let started = std::time::Instant::now();
    let probed = ffmpeg::probe_video(&args.video).map_err(|e| e.to_string())?;
    if !probed.duration.is_finite() || probed.duration <= 0.0 {
        return Err(format!(
            "cannot determine a positive video duration for {}",
            args.video.display()
        ));
    }
    let range_start = args.start.unwrap_or(0.0);
    if !range_start.is_finite() || range_start < 0.0 || range_start >= probed.duration {
        return Err(format!(
            "invalid --start {range_start}s for video duration {:.3}s",
            probed.duration
        ));
    }
    let range_end = args.end.unwrap_or(probed.duration).min(probed.duration);
    if !range_end.is_finite() || range_end <= range_start {
        return Err(format!(
            "invalid time range: start={range_start:.3}s end={range_end:.3}s"
        ));
    }

    let active_ep = detector.active_ep();
    let camera_mode: CameraMode = args.mode.into();
    let sensitivity_mode: DetectionSensitivity = args.sensitivity.into();
    let scan_cfg = ScanConfig {
        sample_fps: args.ai_scan_fps,
        trigger_margin_x: args.ai_scan_trigger_margin_x,
        trigger_margin_y: args.ai_scan_trigger_margin_y,
        crop_margin_x: args.ai_scan_crop_margin_x,
        crop_margin_y: args.ai_scan_crop_margin_y,
        cluster_gap: args.ai_scan_cluster_gap,
        max_cluster_span: args.ai_scan_max_cluster_span,
        ball_confidence_threshold: args.ai_scan_ball_conf,
    };
    let rim_cfg = RimDetectConfig::default();
    let target_labels = lowercase_label_set(&cfg.target_labels);
    let hoop_labels = lowercase_label_set(&cfg.hoop_fallback_labels);
    let ball_labels = lowercase_label_set(&cfg.object_labels);

    let manual_rim = manual_rim_mark.map(|m| m.rect);
    let mut rim_windows = 0usize;
    let mut rim_samples = 0usize;
    let mut rim_detections = 0usize;
    let mut calibration_hwaccel: Option<&'static str> = None;
    let fixed_rim_box = if let Some(rim) = manual_rim {
        Some(rim)
    } else if camera_mode == CameraMode::Fixed {
        if let Some(ref mut rep) = reporter {
            rep.set_stage(
                "calibrating",
                0.03,
                format!(
                    "正在自动定位篮筐（{}fps 采样，每窗 {:.0}s，最多 {} 窗）",
                    rim_cfg.sample_fps, rim_cfg.window_seconds, rim_cfg.max_windows
                ),
            );
        }
        let mut cursor = range_start;
        let mut found = None;
        while cursor < range_end - 1e-3 && rim_windows < rim_cfg.max_windows {
            let window_end = (cursor + rim_cfg.window_seconds).min(range_end);
            rim_windows += 1;
            let mut win_src = ffmpeg::FfmpegFrameSource::open_sampled(
                &args.video,
                Some(cursor),
                Some(window_end),
                args.rotate180,
                decode_opts,
                Some(720),
                Some(rim_cfg.sample_fps),
            )
            .map_err(|e| e.to_string())?;
            if let Some(hw) = win_src.active_hwaccel() {
                calibration_hwaccel = Some(hw);
            }
            let win = scan_rim_window(
                &mut win_src,
                &mut detector,
                &rim_cfg,
                &target_labels,
                &hoop_labels,
            )
            .map_err(|e| e.to_string())?;
            rim_samples += win.samples;
            rim_detections += win.boxes.len();
            if let Some(rim) = select_stable_rim_box(&win.boxes, rim_cfg.min_detections) {
                if let Some(ref mut rep) = reporter {
                    rep.append_log(
                        "calibrating",
                        &format!(
                            "auto rim located x={:.3} y={:.3} w={:.3} h={:.3} (windows={}, samples={}, detections={})",
                            rim.x, rim.y, rim.width, rim.height, rim_windows, rim_samples, rim_detections
                        ),
                    );
                }
                found = Some(rim);
                break;
            }
            cursor = window_end;
        }
        if found.is_none() {
            if let Some(ref mut rep) = reporter {
                rep.append_log(
                    "calibrating",
                    &format!(
                        "auto rim failed (windows={}, samples={}, detections={})",
                        rim_windows, rim_samples, rim_detections
                    ),
                );
            }
            return Err(format!(
                "cannot locate the rim automatically after {} calibration window(s) ({} samples, {} detections); pass --rim-box x,y,w,h, check --rotate180, or try --mode dynamic",
                rim_windows, rim_samples, rim_detections
            ));
        }
        found
    } else {
        None
    };

    if let Some(ref mut rep) = reporter {
        let strategy_text = match camera_mode {
            CameraMode::Fixed => "固定机位：篮筐邻域裁剪宽召回扫球",
            CameraMode::Dynamic => "动态机位：全帧宽召回扫球并逐帧追踪篮筐",
        };
        rep.set_stage(
            "scanning",
            0.05,
            format!(
                "{}（{}fps，触发区 {}×{}，聚类间隔 {:.1}s）",
                strategy_text,
                scan_cfg.sample_fps,
                scan_cfg.trigger_margin_x,
                scan_cfg.trigger_margin_y,
                scan_cfg.cluster_gap
            ),
        );
    }

    let mut scan_src = ffmpeg::FfmpegFrameSource::open_sampled(
        &args.video,
        Some(range_start),
        Some(range_end),
        args.rotate180,
        decode_opts,
        Some(720),
        Some(scan_cfg.sample_fps),
    )
    .map_err(|e| e.to_string())?;
    let active_hwaccel = scan_src
        .active_hwaccel()
        .or(calibration_hwaccel)
        .unwrap_or("cpu");

    let scan_started = std::time::Instant::now();
    let outcome = match camera_mode {
        CameraMode::Fixed => {
            let rim = fixed_rim_box.expect("fixed mode rim is resolved above");
            scan_fixed_candidates(
                &mut scan_src,
                &mut detector,
                rim,
                &scan_cfg,
                &ball_labels,
                |ts, frames, hits| {
                    if let Some(rep) = reporter.as_deref_mut() {
                        rep.update_scan_progress(frames, hits, ts, range_start, range_end);
                    }
                },
            )
            .map_err(|e| e.to_string())?
        }
        CameraMode::Dynamic => scan_dynamic_candidates(
            &mut scan_src,
            &mut detector,
            manual_rim,
            &scan_cfg,
            cfg,
            |ts, frames, hits| {
                if let Some(rep) = reporter.as_deref_mut() {
                    rep.update_scan_progress(frames, hits, ts, range_start, range_end);
                }
            },
        )
        .map_err(|e| e.to_string())?,
    };
    let scan_wall = scan_started.elapsed().as_secs_f64();
    drop(scan_src);

    let effective_rim = match camera_mode {
        CameraMode::Fixed => fixed_rim_box,
        CameraMode::Dynamic => outcome.rim_box,
    };
    if camera_mode == CameraMode::Dynamic && effective_rim.is_none() {
        return Err(format!(
            "cannot locate the rim during dynamic wide-recall scan ({} frames scanned); pass --rim-box x,y,w,h or check --rotate180",
            outcome.frames
        ));
    }

    let mut candidates = outcome.candidates;
    for cand in &mut candidates {
        mark_scan_candidate(cand);
    }
    let total_candidates = candidates.len();
    let candidates_truncated = total_candidates > decision_cfg.max_candidates;
    let mut warnings: Vec<String> = Vec::new();
    if candidates_truncated {
        warnings.push(format!(
            "candidate cap reached ({} > {}); extra candidates skipped from cloud adjudication",
            total_candidates, decision_cfg.max_candidates
        ));
        candidates.truncate(decision_cfg.max_candidates);
    }
    let candidates_forwarded = candidates.len();
    let rim_box_source = if manual_rim.is_some() {
        "manual"
    } else if camera_mode == CameraMode::Dynamic {
        "dynamic"
    } else {
        "auto"
    };
    let scan_report = ScanReport {
        strategy: match camera_mode {
            CameraMode::Fixed => "fixed_wide_recall",
            CameraMode::Dynamic => "dynamic_wide_recall",
        },
        rim_box_source,
        sample_fps: scan_cfg.sample_fps,
        trigger_margin_x: scan_cfg.trigger_margin_x,
        trigger_margin_y: scan_cfg.trigger_margin_y,
        crop_margin_x: scan_cfg.crop_margin_x,
        crop_margin_y: scan_cfg.crop_margin_y,
        cluster_gap: scan_cfg.cluster_gap,
        max_cluster_span: scan_cfg.max_cluster_span,
        ball_confidence_threshold: scan_cfg.ball_confidence_threshold,
        rim_calibration_windows: rim_windows,
        rim_calibration_samples: rim_samples,
        rim_calibration_detections: rim_detections,
        scan_frames: outcome.frames,
        scan_hits: outcome.hits,
        total_candidates,
        candidates_forwarded,
        candidates_truncated,
        trigger_zone: outcome.trigger_zone,
        crop_box: outcome.crop_box,
    };

    if let Some(ref mut rep) = reporter {
        let prep_progress = if candidates.is_empty() { 0.92 } else { 0.68 };
        rep.set_stage(
            "reviewing",
            prep_progress,
            format!(
                "宽召回扫球完成：扫描 {} 帧，触发 {} 次，聚类 {} 个候选（送审 {} 个）",
                outcome.frames, outcome.hits, total_candidates, candidates_forwarded
            ),
        );
    }

    let provider = decision_cfg.provider;
    let (batch, mut report, model_name) = run_cloud_decision_review(
        &args.video,
        &probed,
        (probed.width, probed.height),
        probed.fps,
        effective_rim,
        camera_mode == CameraMode::Dynamic,
        args.rotate180,
        decode_opts.hwaccel,
        decode_opts.threads,
        candidates,
        decision_cfg,
        api_key,
        |stage, progress, activity| {
            if let Some(rep) = reporter.as_deref_mut() {
                rep.set_stage(stage, progress, activity);
            }
        },
    )?;
    if let Some(ref fatal) = batch.fatal_error {
        return Err(format!(
            "cloud decision API aborted: {fatal}; check the provider API key/quota or --ai-base-url, then rerun (completed candidates reuse --ai-cache-dir when configured)"
        ));
    }
    warnings.extend(batch.warnings);
    report.mode = "scan";
    report.candidate_source = "ball_scan";
    report.scan = Some(scan_report);

    let mut parity_events = Vec::new();
    let mut made_count = 0usize;
    let mut ambiguous_count = 0usize;
    let lead_time = 4.0;
    let trail_time = 2.0;
    for item in &batch.items {
        if !should_emit_reviewed_event(item, args.emit_ambiguous) {
            continue;
        }
        match item.final_verdict {
            GoalVerdict::Made => made_count += 1,
            GoalVerdict::Ambiguous => ambiguous_count += 1,
            GoalVerdict::Missed => continue,
        }
        let status = local_status_str(item.final_verdict);
        parity_events.push(ParityEvent {
            index: parity_events.len() + 1,
            timestamp: item.candidate.timestamp,
            start: (item.candidate.timestamp - lead_time).max(0.0),
            end: item.candidate.timestamp + trail_time,
            status,
            verdict: item.final_verdict,
            evidence: item.candidate.local_evidence.clone(),
            local_status: None,
            local_verdict: None,
            ai_decision: Some(event_ai_info_from_outcome(provider, &model_name, item)),
        });
    }

    if let Some(ref mut rep) = reporter {
        let final_items: Vec<jobs::ProgressEventItem> = parity_events
            .iter()
            .map(|e| jobs::ProgressEventItem {
                index: e.index,
                timestamp: e.timestamp,
                start: Some(e.start),
                end: Some(e.end),
                status: e.status.to_string(),
                verdict: Some(format!("{:?}", e.verdict).to_lowercase()),
                probability: e.ai_decision.as_ref().and_then(|a| a.probability),
                outcome: e
                    .ai_decision
                    .as_ref()
                    .and_then(|a| a.outcome)
                    .map(|o| format!("{o:?}")),
                clip: None,
                evidence: e
                    .evidence
                    .as_ref()
                    .and_then(|v| serde_json::to_value(v).ok()),
            })
            .collect();
        let ai_counters = Some(jobs::ProgressAiCounters {
            total: report.candidate_count,
            confirmed: report.confirmed_count,
            review: report.review_count,
            rejected: report.rejected_count,
            fallback: report.fallback_count,
            errors: report.error_count,
        });
        rep.replace_final_events(final_items, made_count, ambiguous_count, ai_counters);
        rep.set_stage("finalizing", 0.98, "正在保存分析结果");
    }

    let total_wall = started.elapsed().as_secs_f64();
    let infer_fps = if scan_wall > 0.0 {
        outcome.frames as f64 / scan_wall
    } else {
        0.0
    };
    let mut summary_obj = json!({
        "calibrated": effective_rim.is_some(),
        "rimBox": effective_rim,
        "framesRead": outcome.frames,
        "framesInferred": outcome.frames,
        "wallSeconds": total_wall,
        "inferFps": infer_fps,
        "madeCount": made_count,
        "ambiguousCount": ambiguous_count,
        "eventCount": parity_events.len(),
    });
    if let Some(ref rep) = reporter {
        if let Some(map) = summary_obj.as_object_mut() {
            map.insert("log".to_string(), json!(rep.log_path.display().to_string()));
            map.insert(
                "progressHtml".to_string(),
                json!(rep.html_path.display().to_string()),
            );
            map.insert(
                "stateJson".to_string(),
                json!(rep.state_path.display().to_string()),
            );
            map.insert(
                "resultJson".to_string(),
                json!(rep.result_path.display().to_string()),
            );
        }
    }

    let payload = json!({
        "schemaVersion": 1,
        "video": {
            "path": args.video.display().to_string(),
            "width": probed.width,
            "height": probed.height,
            "fps": probed.fps,
            "duration": probed.duration,
            "hwaccel": active_hwaccel,
            "ffmpegThreads": decode_opts.threads,
        },
        "config": {
            "aiMode": "scan",
            "cameraMode": camera_mode,
            "sensitivity": sensitivity_mode,
            "frameSkip": args.frame_skip,
            "calibrationFrames": args.calibration_frames,
            "rotate180": args.rotate180,
            "startTime": args.start,
            "endTime": args.end,
            "conf": args.conf,
            "emitAmbiguous": args.emit_ambiguous,
            "rimBox": effective_rim,
            "rimBoxSource": effective_rim.is_some().then_some(rim_box_source),
        },
        "model": {
            "path": model_path.display().to_string(),
            "requestedEp": ep_kind.as_str(),
            "activeEp": active_ep.as_str(),
        },
        "summary": summary_obj,
        "events": parity_events,
        "warnings": warnings,
        "aiDecision": report,
    });

    Ok(payload)
}

#[allow(clippy::too_many_arguments)]
fn run_group(
    manifest_path: PathBuf,
    models_dir: PathBuf,
    precision: CliPrecision,
    strategy: CliStrategy,
    ep: CliEp,
    hwaccel: CliHwAccel,
    ffmpeg_threads: usize,
    threads: usize,
    frame_stride: usize,
    similarity_threshold: Option<f32>,
    dump_features: Option<PathBuf>,
    cluster_from_features: Option<PathBuf>,
    limit: Option<usize>,
    output: Option<PathBuf>,
    pretty: bool,
) -> Result<(), String> {
    let local_strategy: LocalShooterStrategy = strategy.into();
    let default_cfg = ShooterGroupingConfig::default();
    let cfg = ShooterGroupingConfig {
        similarity_threshold: similarity_threshold.unwrap_or(default_cfg.similarity_threshold),
        frame_stride: frame_stride.max(1),
        local_strategy,
        ..default_cfg
    };

    if let Some(ref feat_path) = cluster_from_features {
        let raw = std::fs::read_to_string(feat_path)
            .map_err(|e| format!("failed to read features {}: {e}", feat_path.display()))?;
        let dumped: DumpedFeaturesFile = serde_json::from_str(&raw)
            .map_err(|e| format!("failed to parse features JSON: {e}"))?;
        let t0 = std::time::Instant::now();
        let (assignments, group_count) = match cfg.local_strategy {
            LocalShooterStrategy::TeamUniform => {
                ShooterClusterer::cluster_team_uniform(&dumped.features)
            }
            _ => ShooterClusterer::cluster(
                &dumped.features,
                cfg.similarity_threshold,
                cfg.height_tolerance,
                cfg.height_penalty_weight,
                cfg.build_tolerance,
                cfg.build_penalty_weight,
                10,
            ),
        };
        let out_items: Vec<GroupOutputItem> = dumped
            .items
            .into_iter()
            .map(|mut item| {
                let gid = assignments.get(&item.clip_id).cloned();
                item.needs_review = item.needs_review || gid.is_none();
                item.group_id = gid;
                item
            })
            .collect();
        let payload = json!({
            "strategy": local_strategy.as_str(),
            "strategyTitle": local_strategy.title(),
            "similarityThreshold": cfg.similarity_threshold,
            "groupCount": group_count,
            "clipCount": out_items.len(),
            "elapsedSeconds": t0.elapsed().as_secs_f64(),
            "items": out_items,
        });
        return write_json(&payload, output.as_deref(), pretty);
    }

    let raw = std::fs::read_to_string(&manifest_path)
        .map_err(|e| format!("failed to read manifest {}: {e}", manifest_path.display()))?;
    let mut clips: Vec<BenchmarkManifestClip> =
        serde_json::from_str(&raw).map_err(|e| format!("failed to parse manifest JSON: {e}"))?;
    clips.sort_by_key(|c| c.clip_number);
    if let Some(lim) = limit {
        clips.truncate(lim);
    }

    let existing: Vec<BenchmarkManifestClip> = clips
        .into_iter()
        .filter(|c| Path::new(&c.clip_path).exists())
        .collect();
    if existing.is_empty() {
        return Err("no existing clip files found in manifest".to_string());
    }

    let inputs: Vec<ClipGroupingInput> = existing
        .iter()
        .map(|c| ClipGroupingInput {
            clip_id: c.clip_id.clone(),
            video_path: c.clip_path.clone(),
            goal_timestamp_in_clip: c.shot_in_clip,
            source_video_path: c.source_video_path.clone(),
            source_goal_timestamp: c.goal_timestamp,
            rotate180: c.rotate180,
            rim_anchor: match (c.rim_x, c.rim_y) {
                (Some(x), Some(y)) => Some(Point::new(x, y)),
                _ => None,
            },
        })
        .collect();

    let use_fp16 = matches!(precision, CliPrecision::Fp16);
    let model_paths = ShooterModelPaths::from_artifacts_dir(&models_dir, use_fp16);
    let decoder = FfmpegClipDecoder::new(FfmpegDecodeOptions {
        hwaccel: hwaccel.into(),
        threads: ffmpeg_threads.max(1),
    });

    let (result, stats, features) = SerialShooterGroupingPipeline::run_with_features(
        &inputs,
        &model_paths,
        &cfg,
        &decoder,
        ep.into(),
        threads.max(1),
    )
    .map_err(|e| e.to_string())?;

    let out_items: Vec<GroupOutputItem> = existing
        .iter()
        .zip(result.items.iter())
        .map(|(meta, item)| GroupOutputItem {
            clip_id: item.clip_id.clone(),
            clip_number: meta.clip_number,
            file_name: meta.file_name.clone(),
            group_id: item.group_id.clone(),
            needs_review: item.needs_review,
            shot_timestamp: item.shot_timestamp,
            best_overlap: item.best_overlap,
        })
        .collect();

    if let Some(ref dump_path) = dump_features {
        let dumped = DumpedFeaturesFile {
            strategy: local_strategy.as_str().to_string(),
            items: out_items
                .iter()
                .map(|it| GroupOutputItem {
                    clip_id: it.clip_id.clone(),
                    clip_number: it.clip_number,
                    file_name: it.file_name.clone(),
                    group_id: None,
                    needs_review: it.needs_review,
                    shot_timestamp: it.shot_timestamp,
                    best_overlap: it.best_overlap,
                })
                .collect(),
            features,
        };
        if let Some(parent) = dump_path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
        }
        let s = serde_json::to_string(&dumped).map_err(|e| e.to_string())?;
        std::fs::write(dump_path, s).map_err(|e| e.to_string())?;
    }

    let payload = json!({
        "strategy": local_strategy.as_str(),
        "strategyTitle": local_strategy.title(),
        "similarityThreshold": cfg.similarity_threshold,
        "groupCount": result.group_count,
        "clipCount": out_items.len(),
        "elapsedSeconds": stats.elapsed_seconds,
        "stageTimings": stats.stage_timings,
        "items": out_items,
    });

    write_json(&payload, output.as_deref(), pretty)
}

fn write_json(payload: &Value, output: Option<&Path>, pretty: bool) -> Result<(), String> {
    let serialized = if pretty {
        serde_json::to_string_pretty(payload).map_err(|e| e.to_string())?
    } else {
        serde_json::to_string(payload).map_err(|e| e.to_string())?
    };

    if let Some(out_path) = output {
        if let Some(parent) = out_path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
        }
        std::fs::write(out_path, serialized).map_err(|e| e.to_string())?;
    } else {
        println!("{serialized}");
    }
    Ok(())
}

#[inline(never)]
fn handle_frame(args: FrameArgs) -> Result<(), String> {
    let video = resolve_video_arg(args.video_pos, args.video_flag)?;
    let parsed_times = args
        .times
        .as_deref()
        .map(frame::parse_times_list)
        .transpose()?;
    let parsed_rim = args.rim_box.as_deref().map(parse_rim_box).transpose()?;
    let resolved_out = args
        .out_dir
        .unwrap_or_else(|| default_out_dir_for_video(&video, "frames"));
    let report = frame::run_frame_export(&frame::FrameExportOptions {
        video,
        out_dir: resolved_out,
        time: args.time,
        times: parsed_times,
        grid_count: args.grid_count,
        grid_step: args.grid_step,
        rotate180: args.rotate180,
        rim_box: parsed_rim,
        hwaccel: args.hwaccel.into(),
        ffmpeg_threads: args.ffmpeg_threads.max(1),
    })?;
    let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
    write_json(&val, None, args.pretty || !args.json)
}

#[inline(never)]
fn handle_estimate(args: EstimateArgs) -> Result<(), String> {
    let video = resolve_video_arg(args.video_pos, args.video_flag)?;
    if args.ai_mode == CliAiMode::Scan && !args.ai_decision {
        return Err("--ai-mode scan requires --ai-decision".to_string());
    }
    let ai_mode = if !args.ai_decision {
        estimate::AiMode::Local
    } else {
        match args.ai_mode {
            CliAiMode::Review => estimate::AiMode::Review,
            CliAiMode::Scan => estimate::AiMode::Scan,
        }
    };
    let report = estimate::run_estimate(
        &video,
        &estimate::EstimateOptions {
            camera_mode: args.mode.into(),
            frame_skip: args.frame_skip,
            start: args.start,
            end: args.end,
            requested_ep: args.ep.into(),
            ai_mode,
            ai_provider: args.ai_provider.into(),
            ai_concurrency: args.ai_concurrency,
            clip_workers: args.clip_workers,
            ai_scan_fps: args.ai_scan_fps,
        },
    )?;
    let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
    write_json(&val, None, args.pretty || !args.json)
}

#[inline(never)]
fn handle_models(action: ModelsSubcommand) -> Result<Option<i32>, String> {
    match action {
        ModelsSubcommand::List(args) => {
            let report = models::list_models(
                args.manifest.as_deref(),
                args.models_dir.as_deref(),
                args.all,
            )?;
            let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
            write_json(&val, None, args.pretty || !args.json)?;
            Ok(None)
        }
        ModelsSubcommand::Verify(args) => {
            let report = models::verify_models(
                args.manifest.as_deref(),
                args.models_dir.as_deref(),
                args.all,
            )?;
            let ok = report.ok;
            let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
            write_json(&val, None, args.pretty || !args.json)?;
            Ok(if ok { None } else { Some(3) })
        }
        ModelsSubcommand::Download(args) => {
            let report = models::download_models(
                args.manifest.as_deref(),
                args.models_dir.as_deref(),
                args.base_url.as_deref(),
                args.model.as_deref(),
                args.force,
                args.timeout,
            )?;
            let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
            write_json(&val, None, args.pretty || !args.json)?;
            Ok(None)
        }
    }
}

#[inline(never)]
fn handle_clip(args: ClipArgs) -> Result<(), String> {
    let (clip_start, clip_dur) = if let Some(ts) = args.timestamp {
        let s = (ts - args.lead.max(0.0)).max(0.0);
        let d = (ts + args.trail.max(0.0) - s).max(0.1);
        (s, d)
    } else {
        let s = args
            .start
            .ok_or_else(|| "either --start or --timestamp is required".to_string())?;
        let d = args.duration.unwrap_or(6.0);
        (s, d)
    };
    let report = export::export_lossless_clip(
        &args.input,
        &args.output,
        clip_start,
        clip_dur,
        args.rotate180,
        args.ffmpeg_threads,
    )?;
    if args.json {
        let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
        write_json(&val, None, true)
    } else {
        println!(
            "Exported lossless clip {} ({:.2}s..{:.2}s, rotate180={}) in {:.2}s",
            report.output,
            report.start_sec,
            report.start_sec + report.duration_sec,
            report.rotate180,
            report.elapsed_seconds
        );
        Ok(())
    }
}

#[inline(never)]
fn handle_merge(args: MergeArgs) -> Result<(), String> {
    let raw = std::fs::read_to_string(&args.spec)
        .map_err(|e| format!("failed to read merge spec {}: {e}", args.spec.display()))?;
    let items: Vec<export::MergeClipSpecItem> =
        serde_json::from_str(&raw).map_err(|e| format!("failed to parse merge spec JSON: {e}"))?;
    let report = export::export_merged_reel(
        &items,
        &args.output,
        args.aspect.into(),
        args.hwaccel.into(),
        args.software_encoder,
        args.ffmpeg_threads,
    )?;
    if args.json {
        let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
        write_json(&val, None, true)
    } else {
        println!(
            "Merged {} clips -> {} segments (overlaps={}) into {} using {} in {:.2}s",
            report.input_clip_count,
            report.planned_segment_count,
            report.overlap_count,
            report.output,
            report.encoder,
            report.elapsed_seconds
        );
        Ok(())
    }
}

#[inline(never)]
fn dispatch(command: Commands) -> Result<Option<i32>, String> {
    match command {
        Commands::Doctor {
            json,
            manifest,
            models_dir,
        } => {
            run_doctor(json, manifest.as_deref(), models_dir.as_deref());
            Ok(None)
        }
        Commands::Frame(args) => handle_frame(*args).map(|()| None),
        Commands::Estimate(args) => handle_estimate(*args).map(|()| None),
        Commands::Models { action } => handle_models(action),
        Commands::Status {
            job_dir,
            json: as_json,
            pretty,
        } => {
            let state = jobs::read_job_state(&job_dir)?;
            let val = serde_json::to_value(&state).map_err(|e| e.to_string())?;
            write_json(&val, None, pretty || !as_json).map(|()| None)
        }
        Commands::Wait {
            job_dir,
            timeout,
            poll_ms,
            json: as_json,
            pretty,
        } => {
            let report = jobs::wait_for_job(&job_dir, timeout, poll_ms)?;
            let code = if report.timed_out {
                Some(4)
            } else if report.status == "failed" {
                Some(1)
            } else if report.status == "cancelled" {
                Some(130)
            } else {
                None
            };
            let val = serde_json::to_value(&report).map_err(|e| e.to_string())?;
            write_json(&val, None, pretty || !as_json)?;
            Ok(code)
        }
        Commands::Cancel {
            job_dir,
            json: as_json,
            pretty,
        } => {
            let state = jobs::cancel_job(&job_dir)?;
            let val = serde_json::to_value(&state).map_err(|e| e.to_string())?;
            write_json(&val, None, pretty || !as_json).map(|()| None)
        }
        Commands::Analyze(args) => run_analyze(*args).map(|()| None),
        Commands::Review(args) => run_review(*args).map(|()| None),
        Commands::ReviewUi(args) => run_review_ui(*args).map(|()| None),
        Commands::Group(args) => {
            let args = *args;
            run_group(
                args.manifest,
                models::resolve_models_dir(args.models_dir.as_deref(), None),
                args.precision,
                args.strategy,
                args.ep,
                args.hwaccel,
                args.ffmpeg_threads,
                args.threads,
                args.frame_stride,
                args.similarity_threshold,
                args.dump_features,
                args.cluster_from_features,
                args.limit,
                args.output,
                args.pretty,
            )
            .map(|()| None)
        }
        Commands::Clip(args) => handle_clip(*args).map(|()| None),
        Commands::Merge(args) => handle_merge(*args).map(|()| None),
    }
}

fn run_cli() -> i32 {
    let cli = Cli::parse();
    match dispatch(cli.command) {
        Ok(Some(code)) => code,
        Ok(None) => 0,
        Err(err) => {
            eprintln!("error: {err}");
            1
        }
    }
}

fn main() {
    // Windows defaults the main thread stack to 1 MB, which unoptimized clap/debug builds can
    // exhaust. Boxed subcommand args + split dispatch keep usage well below 1 MB; run on an 8 MB
    // stack thread on Windows to match macOS/Linux headroom.
    #[cfg(windows)]
    let code = {
        let handle = std::thread::Builder::new()
            .name("cliphoop-main".to_string())
            .stack_size(8 * 1024 * 1024)
            .spawn(run_cli)
            .expect("failed to spawn cliphoop main thread");
        match handle.join() {
            Ok(c) => c,
            Err(payload) => std::panic::resume_unwind(payload),
        }
    };
    #[cfg(not(windows))]
    let code = run_cli();

    if code != 0 {
        std::process::exit(code);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_doctor_analyze_and_group_subcommands() {
        let cli = Cli::try_parse_from(["cliphoop", "doctor", "--json"]).expect("valid doctor");
        assert!(matches!(cli.command, Commands::Doctor { json: true, .. }));

        let cli2 = Cli::try_parse_from([
            "cliphoop",
            "analyze",
            "--video",
            "sample.mp4",
            "--mode",
            "dynamic",
            "--sensitivity",
            "high-recall",
            "--rotate180",
            "--ep",
            "cpu",
            "--ffmpeg-threads",
            "2",
        ])
        .expect("valid analyze");
        match cli2.command {
            Commands::Analyze(args) => {
                assert!(args.rotate180);
                assert_eq!(args.ffmpeg_threads, 2);
                assert!(!args.ai_decision);
            }
            _ => panic!("expected analyze"),
        }

        let cli_ai = Cli::try_parse_from([
            "cliphoop",
            "analyze",
            "--video",
            "sample.mp4",
            "--ai-decision",
            "--ai-provider",
            "openai",
            "--api-key",
            "sk-test",
            "--ai-model",
            "gpt-4o",
            "--ai-base-url",
            "https://gateway.example.com/v1",
            "--ai-clip-pre",
            "2.5",
            "--ai-clip-post",
            "2.5",
            "--ai-timeout",
            "45",
            "--ai-concurrency",
            "2",
            "--ai-mode",
            "scan",
            "--ai-scan-fps",
            "6",
            "--ai-scan-trigger-margin-x",
            "2.0",
            "--ai-scan-trigger-margin-y",
            "2.5",
            "--ai-scan-crop-margin-x",
            "3.0",
            "--ai-scan-crop-margin-y",
            "4.0",
            "--ai-scan-cluster-gap",
            "2.2",
            "--ai-scan-max-cluster-span",
            "3.0",
            "--ai-scan-ball-conf",
            "0.2",
        ])
        .expect("valid analyze with ai decision flags");
        match cli_ai.command {
            Commands::Analyze(args) => {
                assert!(args.ai_decision);
                assert_eq!(args.ai_mode, CliAiMode::Scan);
                assert!((args.ai_scan_fps - 6.0).abs() < 1e-6);
                assert!((args.ai_scan_cluster_gap - 2.2).abs() < 1e-6);
                assert!((args.ai_scan_max_cluster_span - 3.0).abs() < 1e-6);
                assert!((args.ai_scan_ball_conf - 0.2).abs() < 1e-6);
                assert!(matches!(args.ai_provider, CliAiProvider::Openai));
                assert_eq!(args.api_key.as_deref(), Some("sk-test"));
                assert_eq!(args.ai_model.as_deref(), Some("gpt-4o"));
                assert_eq!(
                    args.ai_base_url.as_deref(),
                    Some("https://gateway.example.com/v1")
                );
                assert!((args.ai_clip_pre - 2.5).abs() < 1e-6);
                assert!((args.ai_clip_post - 2.5).abs() < 1e-6);
                assert!((args.ai_timeout - 45.0).abs() < 1e-6);
                assert_eq!(args.ai_concurrency, 2);
                assert!(!args.ai_no_fallback);
            }
            _ => panic!("expected analyze"),
        }

        let cli3 = Cli::try_parse_from([
            "cliphoop",
            "group",
            "--manifest",
            "manifest.json",
            "--strategy",
            "mask-debackground",
            "--precision",
            "fp16",
        ])
        .expect("valid group");
        match cli3.command {
            Commands::Group(args) => {
                assert!(matches!(args.strategy, CliStrategy::MaskDebackground));
                assert!(matches!(args.precision, CliPrecision::Fp16));
            }
            _ => panic!("expected group"),
        }
    }

    #[test]
    fn compute_720p_size_caps_landscape_and_portrait() {
        assert_eq!(ffmpeg::compute_720p_size(3840, 2160), (1280, 720));
        assert_eq!(ffmpeg::compute_720p_size(1920, 1080), (1280, 720));
        assert_eq!(ffmpeg::compute_720p_size(1080, 1920), (720, 1280));
        assert_eq!(ffmpeg::compute_720p_size(640, 360), (640, 360));
    }

    #[test]
    fn parses_clip_and_merge_subcommands() {
        let clip_cli = Cli::try_parse_from([
            "cliphoop",
            "clip",
            "--input",
            "in.mp4",
            "--output",
            "out.mp4",
            "--start",
            "1.5",
            "--duration",
            "3.0",
            "--rotate180",
        ])
        .expect("valid clip");
        assert!(matches!(clip_cli.command, Commands::Clip(args) if args.rotate180));

        let merge_cli = Cli::try_parse_from([
            "cliphoop",
            "merge",
            "--spec",
            "spec.json",
            "--output",
            "reel.mp4",
            "--aspect",
            "vertical9x16",
        ])
        .expect("valid merge");
        assert!(matches!(
            merge_cli.command,
            Commands::Merge(args) if matches!(args.aspect, CliAspect::Vertical9x16)
        ));
    }

    #[test]
    fn synthetic_video_clip_and_merge_vertical_9x16() {
        if ffmpeg::ffmpeg_version().is_none() {
            return;
        }
        let tmp_dir =
            std::env::temp_dir().join(format!("cliphoop_cli_synth_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).expect("create temp dir");

        let synth = tmp_dir.join("synth.mp4");
        let status = std::process::Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc=duration=6:size=640x360:rate=30",
                "-f",
                "lavfi",
                "-i",
                "sine=frequency=440:duration=6",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
                "-c:a",
                "aac",
            ])
            .arg(&synth)
            .status()
            .expect("spawn ffmpeg synth");
        assert!(status.success(), "synthetic video creation failed");

        // 1. Lossless clip export with 180-degree rotation metadata
        let clip_out = tmp_dir.join("cut_rot180.mp4");
        let clip_rep = export::export_lossless_clip(&synth, &clip_out, 1.0, 2.5, true, 2)
            .expect("lossless clip export");
        assert!(clip_out.is_file());
        assert!(clip_rep.stream_copy);
        assert!(clip_rep.rotate180);

        // Verify rotation metadata via ffprobe
        let probe_out = std::process::Command::new("ffprobe")
            .args([
                "-v",
                "error",
                "-select_streams",
                "v:0",
                "-show_entries",
                "stream_tags=rotate:stream_side_data=rotation",
                "-of",
                "json",
            ])
            .arg(&clip_out)
            .output()
            .expect("ffprobe clip");
        let probe_text = String::from_utf8_lossy(&probe_out.stdout);
        assert!(
            probe_text.contains("180"),
            "expected 180 rotation metadata, got: {probe_text}"
        );

        // 2. Overlap-deduplicated 9:16 vertical rim-anchored merge export
        let merge_out = tmp_dir.join("merged_9x16.mp4");
        let items = vec![
            export::MergeClipSpecItem {
                source_path: synth.display().to_string(),
                start_sec: 0.5,
                end_sec: 3.0,
                rim_anchor_x: Some(0.55),
                rim_anchor_y: Some(0.32),
                rim_box: None,
                rotate180: false,
                session_name: Some("Synth".to_string()),
            },
            export::MergeClipSpecItem {
                source_path: synth.display().to_string(),
                start_sec: 2.0,
                end_sec: 5.0,
                rim_anchor_x: Some(0.55),
                rim_anchor_y: Some(0.32),
                rim_box: None,
                rotate180: false,
                session_name: Some("Synth".to_string()),
            },
        ];
        let merge_rep = export::export_merged_reel(
            &items,
            &merge_out,
            export::MergeAspect::Vertical9x16,
            HwAccelMode::Auto,
            false,
            2,
        )
        .expect("merge export");
        assert!(merge_out.is_file());
        assert_eq!(merge_rep.overlap_count, 1);
        assert_eq!(merge_rep.planned_segment_count, 1);

        let merged_meta = ffmpeg::probe_video(&merge_out).expect("probe merged video");
        assert_eq!(merged_meta.width, 1080);
        assert_eq!(merged_meta.height, 1920);
        assert!(
            (merged_meta.duration - 4.5).abs() < 0.6,
            "expected ~4.5s deduplicated reel, got {:.2}s",
            merged_meta.duration
        );

        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn parses_skill_v2_subcommands_frame_estimate_models_status_wait_cancel() {
        let f_cli = Cli::try_parse_from([
            "cliphoop",
            "frame",
            "game.mp4",
            "--out-dir",
            "frames_out",
            "--times",
            "5,15,30,45",
            "--rotate180",
            "--rim-box",
            "0.42,0.18,0.16,0.10",
            "--json",
        ])
        .expect("valid frame");
        assert!(matches!(
            f_cli.command,
            Commands::Frame(args) if args.rotate180 && args.json
        ));

        let e_cli = Cli::try_parse_from([
            "cliphoop",
            "estimate",
            "game.mp4",
            "--mode",
            "dynamic",
            "--ai-decision",
            "--ai-provider",
            "gemini",
            "--json",
        ])
        .expect("valid estimate");
        assert!(matches!(
            e_cli.command,
            Commands::Estimate(args) if args.ai_decision && matches!(args.mode, CliCameraMode::Dynamic)
        ));

        let m_dl = Cli::try_parse_from([
            "cliphoop",
            "models",
            "download",
            "--base-url",
            "https://example.com/models",
            "--json",
        ])
        .expect("valid models download");
        assert!(matches!(
            m_dl.command,
            Commands::Models {
                action: ModelsSubcommand::Download(_)
            }
        ));

        let m_list = Cli::try_parse_from(["cliphoop", "models", "list", "--json"])
            .expect("valid models list");
        assert!(matches!(
            m_list.command,
            Commands::Models {
                action: ModelsSubcommand::List(_)
            }
        ));

        let m_verify = Cli::try_parse_from(["cliphoop", "models", "verify", "--json"])
            .expect("valid models verify");
        assert!(matches!(
            m_verify.command,
            Commands::Models {
                action: ModelsSubcommand::Verify(_)
            }
        ));

        let bg_cli = Cli::try_parse_from([
            "cliphoop",
            "analyze",
            "--video",
            "long.mp4",
            "--out-dir",
            "job_out",
            "--background",
            "--json",
        ])
        .expect("valid analyze background");
        match bg_cli.command {
            Commands::Analyze(args) => {
                assert!(args.background);
                assert_eq!(args.out_dir, Some(PathBuf::from("job_out")));
            }
            _ => panic!("expected analyze"),
        }

        let st_cli =
            Cli::try_parse_from(["cliphoop", "status", "job_out", "--json"]).expect("valid status");
        assert!(matches!(st_cli.command, Commands::Status { .. }));

        let wt_cli = Cli::try_parse_from([
            "cliphoop",
            "wait",
            "job_out",
            "--timeout",
            "60",
            "--poll-ms",
            "200",
            "--json",
        ])
        .expect("valid wait");
        assert!(matches!(wt_cli.command, Commands::Wait { .. }));

        let cn_cli =
            Cli::try_parse_from(["cliphoop", "cancel", "job_out", "--json"]).expect("valid cancel");
        assert!(matches!(cn_cli.command, Commands::Cancel { .. }));
    }

    #[test]
    fn parses_review_and_review_ui_subcommands() {
        let review_cli = Cli::try_parse_from([
            "cliphoop",
            "review",
            "--manifest",
            "clips_manifest.json",
            "--emit-ambiguous",
            "--json",
        ])
        .expect("valid review");
        assert!(matches!(
            review_cli.command,
            Commands::Review(args) if args.emit_ambiguous && args.manifest == Path::new("clips_manifest.json")
        ));

        let ui_cli = Cli::try_parse_from([
            "cliphoop",
            "review-ui",
            "--manifest",
            "clips_manifest.json",
            "--groups",
            "groups.json",
            "--output",
            "review.html",
        ])
        .expect("valid review-ui");
        assert!(matches!(
            ui_cli.command,
            Commands::ReviewUi(args)
                if args.output.as_deref() == Some(Path::new("review.html"))
                    && args.groups.as_deref() == Some(Path::new("groups.json"))
        ));
    }

    #[test]
    fn review_ui_generates_html_for_existing_clips() {
        let tmp = std::env::temp_dir().join(format!("cliphoop_review_ui_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        let clips_dir = tmp.join("clips");
        std::fs::create_dir_all(&clips_dir).expect("create clips dir");
        std::fs::write(clips_dir.join("goal_001.mp4"), b"fake clip 1").expect("write clip 1");
        std::fs::write(clips_dir.join("goal_002.mp4"), b"fake clip 2").expect("write clip 2");
        let manifest_path = tmp.join("clips_manifest.json");
        let manifest = json!([
            {
                "clipId": "clip_001",
                "clipNumber": 1,
                "fileName": "goal_001.mp4",
                "clipPath": "clips/goal_001.mp4",
                "shotInClip": 4.0,
                "goalTimestamp": 35.2,
                "rimX": 0.5,
                "rimY": 0.23,
                "rotate180": false
            },
            {
                "clipId": "clip_002",
                "clipNumber": 2,
                "fileName": "goal_002.mp4",
                "clipPath": clips_dir.join("goal_002.mp4").display().to_string(),
                "shotInClip": 3.5,
                "groupId": "group_B",
                "reviewVerdict": "wrong",
                "tags": ["误检"]
            }
        ]);
        std::fs::write(
            &manifest_path,
            serde_json::to_string(&manifest).expect("serialize manifest"),
        )
        .expect("write manifest");
        let groups_path = tmp.join("group_result.json");
        let groups = json!({
            "items": [
                {"clipId": "clip_001", "groupId": "group_A", "needsReview": false}
            ]
        });
        std::fs::write(
            &groups_path,
            serde_json::to_string(&groups).expect("serialize groups"),
        )
        .expect("write groups");
        let output_path = tmp.join("review.html");
        run_review_ui(ReviewUiArgs {
            manifest: manifest_path.clone(),
            groups: Some(groups_path),
            output: Some(output_path.clone()),
            title: Some("测试审片".to_string()),
        })
        .expect("generate review ui");
        let html = std::fs::read_to_string(&output_path).expect("read html");
        assert!(html.contains("测试审片"));
        assert!(html.contains("clip_001"));
        assert!(html.contains("clips/goal_001.mp4"));
        assert!(html.contains("group_A"));
        assert!(html.contains("group_B"));
        assert!(html.contains("误检"));
        assert!(html.contains("clips_manifest_reviewed.json"));
        assert!(html.contains("ai_review_manifest.json"));
        assert!(html.contains("export-ai-btn"));

        let bad_manifest = tmp.join("bad_manifest.json");
        std::fs::write(
            &bad_manifest,
            serde_json::to_string(&json!([
                {"clipId": "missing", "clipPath": "clips/missing.mp4"}
            ]))
            .expect("serialize bad manifest"),
        )
        .expect("write bad manifest");
        let err = run_review_ui(ReviewUiArgs {
            manifest: bad_manifest,
            groups: None,
            output: Some(tmp.join("bad.html")),
            title: None,
        })
        .expect_err("missing clip must fail");
        assert!(err.contains("clip files not found"));
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn scan_mode_requires_ai_decision_and_valid_tuning_flags() {
        let cli = Cli::try_parse_from([
            "cliphoop",
            "analyze",
            "--video",
            "game.mp4",
            "--ai-mode",
            "scan",
        ])
        .expect("parse scan without ai decision");
        let Commands::Analyze(args) = cli.command else {
            panic!("expected analyze");
        };
        let err = validate_scan_request(&args).expect_err("scan requires --ai-decision");
        assert!(err.contains("requires --ai-decision"));

        let cli_bad = Cli::try_parse_from([
            "cliphoop",
            "analyze",
            "--video",
            "game.mp4",
            "--ai-decision",
            "--ai-mode",
            "scan",
            "--ai-scan-fps",
            "0",
        ])
        .expect("parse bad fps");
        let Commands::Analyze(args_bad) = cli_bad.command else {
            panic!("expected analyze");
        };
        let err_fps = validate_scan_request(&args_bad).expect_err("fps must be positive");
        assert!(err_fps.contains("--ai-scan-fps"));

        let cli_bad_conf = Cli::try_parse_from([
            "cliphoop",
            "analyze",
            "--video",
            "game.mp4",
            "--ai-decision",
            "--ai-mode",
            "scan",
            "--ai-scan-ball-conf",
            "1.5",
        ])
        .expect("parse bad ball conf");
        let Commands::Analyze(args_bad_conf) = cli_bad_conf.command else {
            panic!("expected analyze");
        };
        assert!(validate_scan_request(&args_bad_conf).is_err());

        let cli_est = Cli::try_parse_from([
            "cliphoop",
            "estimate",
            "game.mp4",
            "--ai-decision",
            "--ai-mode",
            "scan",
            "--ai-scan-fps",
            "8",
            "--json",
        ])
        .expect("parse estimate scan");
        match cli_est.command {
            Commands::Estimate(args) => {
                assert_eq!(args.ai_mode, CliAiMode::Scan);
                assert!((args.ai_scan_fps - 8.0).abs() < 1e-6);
            }
            _ => panic!("expected estimate"),
        }
    }

    #[test]
    fn synthetic_video_sampled_frame_source_delivers_8fps_frames() {
        if ffmpeg::ffmpeg_version().is_none() {
            return;
        }
        let tmp = std::env::temp_dir().join(format!("cliphoop_scan_sample_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();
        let synth = tmp.join("synth.mp4");
        let status = std::process::Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc=duration=2:size=640x360:rate=30",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
            ])
            .arg(&synth)
            .status()
            .expect("ffmpeg synth");
        assert!(status.success());

        let mut src = ffmpeg::FfmpegFrameSource::open_sampled(
            &synth,
            Some(0.0),
            Some(2.0),
            false,
            FfmpegDecodeOptions {
                hwaccel: HwAccelMode::None,
                threads: 2,
            },
            Some(720),
            Some(8.0),
        )
        .expect("open sampled source");
        assert!((src.metadata().fps - 8.0).abs() < 1e-6);
        let mut timestamps = Vec::new();
        while let Some(frame) = src.next_frame().expect("next frame") {
            timestamps.push(frame.timestamp);
        }
        assert!(
            (15..=17).contains(&timestamps.len()),
            "expected ~16 frames at 8fps for 2s, got {}",
            timestamps.len()
        );
        assert!((timestamps[0] - 0.0).abs() < 1e-6);
        assert!((timestamps[1] - 0.125).abs() < 1e-6);

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn synthetic_video_estimate_smoke_test() {
        if ffmpeg::ffmpeg_version().is_none() {
            return;
        }
        let tmp = std::env::temp_dir().join(format!("cliphoop_est_smoke_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();
        let synth = tmp.join("synth.mp4");
        let status = std::process::Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc=duration=10:size=1280x720:rate=30",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
            ])
            .arg(&synth)
            .status()
            .expect("ffmpeg synth");
        assert!(status.success());

        let rep = estimate::run_estimate(
            &synth,
            &estimate::EstimateOptions {
                camera_mode: CameraMode::Fixed,
                frame_skip: 3,
                start: None,
                end: None,
                requested_ep: ExecutionProviderKind::Auto,
                ai_mode: estimate::AiMode::Review,
                ai_provider: GoalDecisionProvider::Gemini,
                ai_concurrency: 4,
                clip_workers: 4,
                ai_scan_fps: 8.0,
            },
        )
        .expect("run estimate on synth video");
        assert_eq!(rep.video.width, 1280);
        assert_eq!(rep.video.height, 720);
        assert!(rep.estimate.text.starts_with("约 "));
        assert!(rep.breakdown.candidates.is_some());

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
