use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::geometry::Rect;
use crate::models::{GoalEvidence, GoalVerdict};

pub const GEMINI_DECISIONS_URL: &str = "https://generativelanguage.googleapis.com/v1beta/decisions";
pub const GEMINI_DEFAULT_MODEL: &str = "gemini-decision-2";
pub const GEMINI_DEFAULT_RESOLUTION: &str = "high";
pub const GEMINI_PROMPT_VERSION: &str = "2026-12-19-v4";

pub const OPENAI_DEFAULT_ENDPOINT: &str = "https://api.openai.com/v1/chat/completions";
pub const OPENAI_DEFAULT_MODEL: &str = "gpt-4o-mini";
pub const OPENAI_PROMPT_VERSION: &str = "2026-12-19-vlm-v1";

pub const DEFAULT_PRE_SECONDS: f64 = 3.0;
pub const DEFAULT_POST_SECONDS: f64 = 3.0;
pub const DEFAULT_CLIP_HEIGHT: usize = 1080;
pub const DEFAULT_CONFIRM_THRESHOLD: f64 = 0.85;
pub const DEFAULT_REVIEW_THRESHOLD: f64 = 0.45;
pub const DEFAULT_CONCURRENCY: usize = 4;
pub const DEFAULT_MAX_CANDIDATES: usize = 1000;
pub const DEFAULT_TIMEOUT_SECS: f64 = 180.0;
pub const DEFAULT_MAX_ATTEMPTS: usize = 3;
pub const DEFAULT_RETRY_BACKOFF_SECS: f64 = 1.0;
pub const DEFAULT_FAR_RIM_WIDTH_THRESHOLD: f64 = 0.06;

/// Supported cloud goal decision providers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum GoalDecisionProvider {
    Gemini,
    OpenAi,
}

impl GoalDecisionProvider {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Gemini => "gemini",
            Self::OpenAi => "openai",
        }
    }

    pub const fn default_model(self) -> &'static str {
        match self {
            Self::Gemini => GEMINI_DEFAULT_MODEL,
            Self::OpenAi => OPENAI_DEFAULT_MODEL,
        }
    }

    pub const fn default_endpoint(self) -> &'static str {
        match self {
            Self::Gemini => GEMINI_DECISIONS_URL,
            Self::OpenAi => OPENAI_DEFAULT_ENDPOINT,
        }
    }

    pub const fn default_api_key_env(self) -> &'static str {
        match self {
            Self::Gemini => "GEMINI_API_KEY",
            Self::OpenAi => "OPENAI_API_KEY",
        }
    }

    pub const fn preferred_media(self) -> GoalDecisionMediaKind {
        match self {
            Self::Gemini => GoalDecisionMediaKind::VideoClip,
            Self::OpenAi => GoalDecisionMediaKind::KeyframeSequence,
        }
    }
}

/// Supported media payload shapes for cloud goal decision review.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum GoalDecisionMediaKind {
    VideoClip,
    KeyframeGrid,
    KeyframeSequence,
}

impl GoalDecisionMediaKind {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::VideoClip => "videoClip",
            Self::KeyframeGrid => "keyframeGrid",
            Self::KeyframeSequence => "keyframeSequence",
        }
    }
}

/// Provider capability declaration aligned with `VideoAnalysisSDK.GoalDecisionCapabilities`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GoalDecisionCapabilities {
    pub supported_media: BTreeSet<GoalDecisionMediaKind>,
    pub preferred_media: GoalDecisionMediaKind,
    pub max_concurrency: usize,
    pub supports_outcome_classification: bool,
}

/// Review framing mode (distant rim ROI 2.0x vs near full-frame 1.5x).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum GoalDecisionReviewMode {
    #[serde(rename = "roi_2x")]
    Roi2x,
    #[serde(rename = "full_1.5x")]
    Full1_5x,
}

impl GoalDecisionReviewMode {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Roi2x => "roi_2x",
            Self::Full1_5x => "full_1.5x",
        }
    }
}

/// Semantic goal outcome classes aligned with Decision 2 v4 & OpenAI VLM strategies.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum GoalDecisionOutcome {
    #[serde(rename = "made_swish_or_clean")]
    MadeSwishOrClean,
    #[serde(rename = "made_bank_or_bounce")]
    MadeBankOrBounce,
    #[serde(rename = "made_goal")]
    MadeGoal,
    #[serde(rename = "rim_or_board_miss")]
    RimOrBoardMiss,
    #[serde(rename = "grazed_or_passed_outside")]
    GrazedOrPassedOutside,
    #[serde(rename = "no_shot_or_unclear")]
    NoShotOrUnclear,
}

impl GoalDecisionOutcome {
    pub const fn is_made(self) -> bool {
        matches!(
            self,
            Self::MadeSwishOrClean | Self::MadeBankOrBounce | Self::MadeGoal
        )
    }

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::MadeSwishOrClean => "made_swish_or_clean",
            Self::MadeBankOrBounce => "made_bank_or_bounce",
            Self::MadeGoal => "made_goal",
            Self::RimOrBoardMiss => "rim_or_board_miss",
            Self::GrazedOrPassedOutside => "grazed_or_passed_outside",
            Self::NoShotOrUnclear => "no_shot_or_unclear",
        }
    }

    /// Parses an outcome string with case-insensitive normalization and common aliases.
    pub fn from_str_loose(raw: &str) -> Option<Self> {
        let normalized = raw.trim().to_ascii_lowercase().replace(['-', ' '], "_");
        match normalized.as_str() {
            "made_swish_or_clean" | "swish" | "clean_made" | "made_clean" => {
                Some(Self::MadeSwishOrClean)
            }
            "made_bank_or_bounce" | "bank_shot" | "made_bank" | "made_bounce" => {
                Some(Self::MadeBankOrBounce)
            }
            "made_goal" | "made" | "goal" | "score" | "scored" => Some(Self::MadeGoal),
            "rim_or_board_miss" | "rim_miss_or_rebound" | "miss" | "missed" | "rim_miss" => {
                Some(Self::RimOrBoardMiss)
            }
            "grazed_or_passed_outside" | "passed_outside" | "airball" | "grazed" => {
                Some(Self::GrazedOrPassedOutside)
            }
            "no_shot_or_unclear" | "no_shot" | "unclear" | "blocked" => {
                Some(Self::NoShotOrUnclear)
            }
            _ => None,
        }
    }

    /// Concise human-readable reason description when the model does not emit a free-form reason.
    pub const fn default_reason(self) -> &'static str {
        match self {
            Self::MadeSwishOrClean => "篮球空心入网或干净穿过篮圈落出球网",
            Self::MadeBankOrBounce => "篮球打板或碰篮圈颠动后穿过篮圈入网",
            Self::MadeGoal => "篮球有效穿过篮圈入网得分",
            Self::RimOrBoardMiss => "打铁或打板后弹开，未落入球网",
            Self::GrazedOrPassedOutside => "球从篮筐外侧掠过或擦边掉落，未穿过篮圈内部",
            Self::NoShotOrUnclear => "无有效投篮、被封盖或画面遮挡无法确认进球",
        }
    }
}

/// Candidate cloud review status.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GoalDecisionStatus {
    Confirmed,
    Review,
    Rejected,
    Error,
    FallbackLocal,
}

impl GoalDecisionStatus {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Confirmed => "confirmed",
            Self::Review => "review",
            Self::Rejected => "rejected",
            Self::Error => "error",
            Self::FallbackLocal => "fallback_local",
        }
    }
}

/// Suspected goal candidate passed from on-device screening to cloud decision review.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GoalCandidate {
    pub index: usize,
    pub timestamp: f64,
    pub confidence: f64,
    pub distance: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rim_box: Option<Rect>,
    pub local_verdict: GoalVerdict,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub local_evidence: Option<GoalEvidence>,
}

/// Media payload attached to a single decision request.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GoalDecisionMedia {
    VideoClip {
        bytes: Vec<u8>,
        mime_type: String,
    },
    KeyframeGrid {
        bytes: Vec<u8>,
        mime_type: String,
        frame_count: usize,
    },
    KeyframeSequence {
        frames: Vec<Vec<u8>>,
        mime_type: String,
    },
}

impl GoalDecisionMedia {
    pub fn video_mp4(bytes: Vec<u8>) -> Self {
        Self::VideoClip {
            bytes,
            mime_type: "video/mp4".to_string(),
        }
    }

    pub fn keyframe_grid_jpeg(bytes: Vec<u8>, frame_count: usize) -> Self {
        Self::KeyframeGrid {
            bytes,
            mime_type: "image/jpeg".to_string(),
            frame_count,
        }
    }

    pub fn keyframe_sequence_jpeg(frames: Vec<Vec<u8>>) -> Self {
        Self::KeyframeSequence {
            frames,
            mime_type: "image/jpeg".to_string(),
        }
    }

    pub const fn kind(&self) -> GoalDecisionMediaKind {
        match self {
            Self::VideoClip { .. } => GoalDecisionMediaKind::VideoClip,
            Self::KeyframeGrid { .. } => GoalDecisionMediaKind::KeyframeGrid,
            Self::KeyframeSequence { .. } => GoalDecisionMediaKind::KeyframeSequence,
        }
    }

    pub fn total_bytes(&self) -> usize {
        match self {
            Self::VideoClip { bytes, .. } | Self::KeyframeGrid { bytes, .. } => bytes.len(),
            Self::KeyframeSequence { frames, .. } => frames.iter().map(Vec::len).sum(),
        }
    }
}

/// Single candidate request sent to a cloud decision client.
#[derive(Debug, Clone)]
pub struct GoalDecisionRequest {
    pub candidate: GoalCandidate,
    pub rim_box: Option<Rect>,
    pub review_mode: GoalDecisionReviewMode,
    pub media: GoalDecisionMedia,
    pub timeout_secs: f64,
}

/// Structured cloud decision answer parsed from Gemini Decision 2 or OpenAI-compatible VLM.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GoalDecisionAnswer {
    pub probability: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub outcome: Option<GoalDecisionOutcome>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub outcome_probabilities: BTreeMap<String, f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub confidence: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
    #[serde(default)]
    pub input_tokens: u64,
    #[serde(default)]
    pub total_tokens: u64,
}

impl GoalDecisionAnswer {
    /// Returns the explicit model reason if present, otherwise a concise reason derived from `outcome`.
    pub fn effective_reason(&self) -> String {
        if let Some(ref reason) = self.reason {
            let trimmed = reason.trim();
            if !trimmed.is_empty() {
                return trimmed.to_string();
            }
        }
        if let Some(outcome) = self.outcome {
            return outcome.default_reason().to_string();
        }
        format!("cloud probability {:.3}", self.probability)
    }
}

/// Unified error taxonomy for retry vs fatal circuit-breaker decisions.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum GoalDecisionError {
    #[error("{message}")]
    Retryable {
        message: String,
        status_code: Option<u16>,
        is_timeout: bool,
    },
    #[error("{message}")]
    Fatal {
        message: String,
        status_code: Option<u16>,
    },
    #[error("{message}")]
    InvalidResponse { message: String },
    #[error("provider does not support media kind: {}", .0.as_str())]
    UnsupportedMedia(GoalDecisionMediaKind),
}

impl GoalDecisionError {
    pub const fn is_fatal(&self) -> bool {
        matches!(self, Self::Fatal { .. })
    }

    pub const fn is_retryable(&self) -> bool {
        matches!(self, Self::Retryable { .. })
    }

    pub const fn is_timeout(&self) -> bool {
        matches!(
            self,
            Self::Retryable {
                is_timeout: true,
                ..
            }
        )
    }

    pub const fn status_code(&self) -> Option<u16> {
        match self {
            Self::Retryable { status_code, .. } | Self::Fatal { status_code, .. } => *status_code,
            Self::InvalidResponse { .. } | Self::UnsupportedMedia(_) => None,
        }
    }
}

/// Configuration for cloud goal decision review, aligned with `highlightmoment-cli` and `VideoAnalysisSDK`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GoalDecisionConfig {
    pub provider: GoalDecisionProvider,
    pub model: Option<String>,
    pub resolution: String,
    pub base_url: Option<String>,
    pub pre_seconds: f64,
    pub post_seconds: f64,
    pub clip_height: usize,
    pub keyframe_count: usize,
    pub confirm_threshold: f64,
    pub review_threshold: f64,
    pub concurrency: usize,
    pub max_candidates: usize,
    pub timeout_secs: f64,
    pub max_attempts: usize,
    pub retry_backoff_secs: f64,
    pub far_rim_width_threshold: f64,
    pub fallback_on_error: bool,
    pub cache_dir: Option<PathBuf>,
}

impl Default for GoalDecisionConfig {
    fn default() -> Self {
        Self {
            provider: GoalDecisionProvider::Gemini,
            model: None,
            resolution: GEMINI_DEFAULT_RESOLUTION.to_string(),
            base_url: None,
            pre_seconds: DEFAULT_PRE_SECONDS,
            post_seconds: DEFAULT_POST_SECONDS,
            clip_height: DEFAULT_CLIP_HEIGHT,
            keyframe_count: 6,
            confirm_threshold: DEFAULT_CONFIRM_THRESHOLD,
            review_threshold: DEFAULT_REVIEW_THRESHOLD,
            concurrency: DEFAULT_CONCURRENCY,
            max_candidates: DEFAULT_MAX_CANDIDATES,
            timeout_secs: DEFAULT_TIMEOUT_SECS,
            max_attempts: DEFAULT_MAX_ATTEMPTS,
            retry_backoff_secs: DEFAULT_RETRY_BACKOFF_SECS,
            far_rim_width_threshold: DEFAULT_FAR_RIM_WIDTH_THRESHOLD,
            fallback_on_error: true,
            cache_dir: None,
        }
    }
}

impl GoalDecisionConfig {
    pub fn resolved_model(&self) -> String {
        self.model
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(String::from)
            .unwrap_or_else(|| self.provider.default_model().to_string())
    }

    pub fn resolved_endpoint(&self) -> String {
        self.base_url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(String::from)
            .unwrap_or_else(|| self.provider.default_endpoint().to_string())
    }

    pub fn validate(&self) -> Result<(), String> {
        if !(0.0..=1.0).contains(&self.confirm_threshold) {
            return Err(format!(
                "confirm_threshold must be in [0.0, 1.0], got {}",
                self.confirm_threshold
            ));
        }
        if !(0.0..=1.0).contains(&self.review_threshold) {
            return Err(format!(
                "review_threshold must be in [0.0, 1.0], got {}",
                self.review_threshold
            ));
        }
        if self.review_threshold > self.confirm_threshold {
            return Err("review_threshold must not exceed confirm_threshold".to_string());
        }
        if self.pre_seconds < 0.0 || self.post_seconds < 0.0 {
            return Err("pre_seconds and post_seconds must be >= 0".to_string());
        }
        if self.pre_seconds + self.post_seconds <= 0.1 {
            return Err("pre_seconds + post_seconds must be > 0.1s".to_string());
        }
        if self.timeout_secs <= 0.0 {
            return Err("timeout_secs must be > 0".to_string());
        }
        if self.concurrency == 0 {
            return Err("concurrency must be >= 1".to_string());
        }
        if self.max_candidates == 0 {
            return Err("max_candidates must be >= 1".to_string());
        }
        if self.max_attempts == 0 {
            return Err("max_attempts must be >= 1".to_string());
        }
        if self.clip_height == 0 {
            return Err("clip_height must be >= 1".to_string());
        }
        if self.keyframe_count == 0 {
            return Err("keyframe_count must be >= 1".to_string());
        }
        Ok(())
    }

    /// Unified threshold classification aligned with `highlightmoment-cli` and `VideoAnalysisSDK`:
    /// only explicit made-goal outcomes at or above `confirm_threshold` confirm.
    pub fn classify(
        &self,
        probability: Option<f64>,
        outcome: Option<GoalDecisionOutcome>,
        requires_made_outcome: bool,
    ) -> GoalDecisionStatus {
        let Some(prob) = probability else {
            return GoalDecisionStatus::Error;
        };
        if prob >= self.confirm_threshold {
            if !requires_made_outcome || outcome.is_some_and(GoalDecisionOutcome::is_made) {
                return GoalDecisionStatus::Confirmed;
            }
            return GoalDecisionStatus::Review;
        }
        if prob >= self.review_threshold {
            return GoalDecisionStatus::Review;
        }
        GoalDecisionStatus::Rejected
    }
}

/// Input bundle for reviewing a single on-device candidate with pre-extracted media (or media prep error).
#[derive(Debug, Clone)]
pub struct CandidateReviewInput {
    pub candidate: GoalCandidate,
    pub rim_box: Option<Rect>,
    pub review_mode: GoalDecisionReviewMode,
    pub media: Result<GoalDecisionMedia, String>,
}

/// Per-candidate outcome combining local edge verdict and cloud decision review.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CandidateReviewOutcome {
    pub candidate: GoalCandidate,
    pub review_mode: GoalDecisionReviewMode,
    pub cloud_status: GoalDecisionStatus,
    pub final_verdict: GoalVerdict,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub answer: Option<GoalDecisionAnswer>,
    pub cached: bool,
    pub fallback_to_local: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Aggregate counters and token usage for a reviewed candidate batch.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewBatchSummary {
    pub candidate_count: usize,
    pub confirmed_count: usize,
    pub review_count: usize,
    pub rejected_count: usize,
    pub fallback_count: usize,
    pub error_count: usize,
    pub api_calls: usize,
    pub cached_calls: usize,
    pub input_tokens: u64,
    pub total_tokens: u64,
}

/// Result of reviewing a batch of on-device candidates with bounded concurrency and fallback.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BatchReviewResult {
    pub items: Vec<CandidateReviewOutcome>,
    pub summary: ReviewBatchSummary,
    pub warnings: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub fatal_error: Option<String>,
}
