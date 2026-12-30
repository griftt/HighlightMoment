//! Optional cloud goal-decision review module (feature = `"cloud-decision"`).
//!
//! Aligns with `highlightmoment-cli`'s Gemini Decision 2 pipeline and
//! `VideoAnalysisSDK`'s `GoalDecision` strategy layer while keeping on-device
//! `cliphoop-app` builds completely free of cloud networking dependencies.

pub mod cache;
pub mod client;
pub mod media;
pub mod models;
pub mod prompt;
pub mod scan;

pub use cache::GoalDecisionCache;
pub use client::{
    is_loopback_url, normalize_openai_endpoint, DecisionHttpRequest, DecisionHttpResponse,
    DecisionTransport, GeminiDecisionClient, GoalDecisionClient, GoalDecisionReviewer,
    OpenAiCompatibleClient, UreqTransport,
};
pub use media::{
    cluster_candidate_hits, compute_rim_roi_crop, expand_and_clamp_box, review_clip_window,
    review_output_fps, should_use_rim_roi, CandidateHit, PixelCropRect, ReviewClipPlan,
    CLIP_CRF, DEFAULT_CLUSTER_GAP, DEFAULT_MAX_CLUSTER_SPAN, DYNAMIC_ROI_MIN_SIDE_RATIO,
    DYNAMIC_ROI_RIM_WIDTH_SCALE, FULL_MAX_HEIGHT, FULL_REVIEW_DURATION, FULL_SLOW_FACTOR,
    FULL_START_OFFSET, REVIEW_FULL_BUFSIZE, REVIEW_FULL_MAX_BITRATE, REVIEW_MAX_FPS,
    REVIEW_ROI_BUFSIZE, REVIEW_ROI_MAX_BITRATE, ROI_CLIP_CRF, ROI_MIN_SIDE_RATIO,
    ROI_OUTPUT_SIZE, ROI_REVIEW_DURATION, ROI_RIM_WIDTH_SCALE, ROI_SLOW_FACTOR, ROI_START_OFFSET,
    ROI_Y_SHIFT_RATIO,
};
pub use scan::{
    mark_scan_candidate, scan_dynamic_candidates, scan_fixed_candidates, scan_rim_window,
    select_stable_rim_box, RimDetectConfig, RimWindowScan, ScanConfig, ScanOutcome,
    DEFAULT_AUTO_MAX_SAMPLES, DEFAULT_AUTO_MAX_WINDOWS, DEFAULT_AUTO_MIN_CONFIDENCE,
    DEFAULT_AUTO_MIN_DETECTIONS, DEFAULT_AUTO_SAMPLE_FPS, DEFAULT_AUTO_WINDOW_SECONDS,
    DEFAULT_BALL_CONFIDENCE_THRESHOLD, DEFAULT_CROP_MARGIN_X, DEFAULT_CROP_MARGIN_Y,
    DEFAULT_SAMPLE_FPS, DEFAULT_TRIGGER_MARGIN_X, DEFAULT_TRIGGER_MARGIN_Y,
};
pub use models::{
    BatchReviewResult, CandidateReviewInput, CandidateReviewOutcome, GoalCandidate,
    GoalDecisionAnswer, GoalDecisionCapabilities, GoalDecisionConfig, GoalDecisionError,
    GoalDecisionMedia, GoalDecisionMediaKind, GoalDecisionOutcome, GoalDecisionProvider,
    GoalDecisionRequest, GoalDecisionReviewMode, GoalDecisionStatus, ReviewBatchSummary,
    DEFAULT_CLIP_HEIGHT, DEFAULT_CONCURRENCY, DEFAULT_CONFIRM_THRESHOLD,
    DEFAULT_FAR_RIM_WIDTH_THRESHOLD, DEFAULT_MAX_ATTEMPTS, DEFAULT_MAX_CANDIDATES,
    DEFAULT_POST_SECONDS, DEFAULT_PRE_SECONDS, DEFAULT_RETRY_BACKOFF_SECS,
    DEFAULT_REVIEW_THRESHOLD, DEFAULT_TIMEOUT_SECS, GEMINI_DECISIONS_URL, GEMINI_DEFAULT_MODEL,
    GEMINI_DEFAULT_RESOLUTION, GEMINI_PROMPT_VERSION, OPENAI_DEFAULT_ENDPOINT,
    OPENAI_DEFAULT_MODEL, OPENAI_PROMPT_VERSION,
};
pub use prompt::{
    build_gemini_decision_payload, build_openai_vlm_payload, classify_http_error,
    extract_balanced_json_object, parse_gemini_decision_response, parse_openai_vlm_response,
    parse_tolerant_json_value, GEMINI_IS_GOAL_INSTRUCTIONS_V4, GEMINI_OUTCOME_INSTRUCTIONS_V4,
    OPENAI_VLM_PROMPT_V1,
};
