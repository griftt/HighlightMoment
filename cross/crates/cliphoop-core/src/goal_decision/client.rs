use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use crate::models::GoalVerdict;

use super::cache::GoalDecisionCache;
use super::models::{
    BatchReviewResult, CandidateReviewInput, CandidateReviewOutcome, GoalDecisionAnswer,
    GoalDecisionCapabilities, GoalDecisionConfig, GoalDecisionError, GoalDecisionMediaKind,
    GoalDecisionProvider, GoalDecisionRequest, GoalDecisionStatus, ReviewBatchSummary,
    GEMINI_DECISIONS_URL, GEMINI_DEFAULT_MODEL, GEMINI_DEFAULT_RESOLUTION, GEMINI_PROMPT_VERSION,
    OPENAI_DEFAULT_ENDPOINT, OPENAI_DEFAULT_MODEL, OPENAI_PROMPT_VERSION,
};
use super::prompt::{
    build_gemini_decision_payload, build_openai_vlm_payload, classify_http_error,
    parse_gemini_decision_response, parse_openai_vlm_response,
};

/// Outgoing HTTP POST request passed to a `DecisionTransport`.
#[derive(Debug, Clone)]
pub struct DecisionHttpRequest {
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
    pub timeout_secs: f64,
}

/// Raw HTTP response returned by a `DecisionTransport`.
#[derive(Debug, Clone)]
pub struct DecisionHttpResponse {
    pub status_code: u16,
    pub body: String,
}

/// Transport abstraction so unit tests can mock HTTP/timeouts offline without network access.
pub trait DecisionTransport: Send + Sync {
    fn post(&self, req: &DecisionHttpRequest) -> Result<DecisionHttpResponse, GoalDecisionError>;
}

/// Returns `true` when the URL targets a local loopback host (`127.x.x.x`, `localhost`, `::1`, `0.0.0.0`)
/// so local gateways (Ollama/vLLM) and loopback tests bypass external `HTTP_PROXY`/`HTTPS_PROXY` settings.
pub fn is_loopback_url(url: &str) -> bool {
    let after_scheme = url
        .split_once("://")
        .map(|(_, rest)| rest)
        .unwrap_or(url);
    let authority = after_scheme.split(['/', '?', '#']).next().unwrap_or("");
    let host_port = authority
        .rsplit_once('@')
        .map(|(_, hp)| hp)
        .unwrap_or(authority);
    let host = if let Some(bracketed) = host_port.strip_prefix('[') {
        bracketed.split(']').next().unwrap_or("")
    } else {
        host_port.split(':').next().unwrap_or("")
    };
    let lower = host.trim().to_ascii_lowercase();
    lower == "localhost"
        || lower == "::1"
        || lower == "0.0.0.0"
        || lower == "127.0.0.1"
        || lower.starts_with("127.")
}

/// Real HTTP/HTTPS transport backed by `ureq` with native-tls and environment proxy support.
#[derive(Debug, Default, Clone)]
pub struct UreqTransport;

impl DecisionTransport for UreqTransport {
    fn post(&self, req: &DecisionHttpRequest) -> Result<DecisionHttpResponse, GoalDecisionError> {
        let timeout = Duration::from_secs_f64(req.timeout_secs.max(0.1));
        let proxy = if is_loopback_url(&req.url) {
            None
        } else {
            ureq::Proxy::try_from_env()
        };
        let tls_config = ureq::tls::TlsConfig::builder()
            .provider(ureq::tls::TlsProvider::NativeTls)
            .build();
        let agent: ureq::Agent = ureq::Agent::config_builder()
            .http_status_as_error(false)
            .timeout_global(Some(timeout))
            .proxy(proxy)
            .tls_config(tls_config)
            .build()
            .into();

        let mut builder = agent.post(&req.url);
        for (name, value) in &req.headers {
            builder = builder.header(name.as_str(), value.as_str());
        }

        let mut response = builder.send(req.body.as_slice()).map_err(|err| {
            let is_timeout = matches!(err, ureq::Error::Timeout(_));
            GoalDecisionError::Retryable {
                message: format!("HTTP request failed: {err}"),
                status_code: None,
                is_timeout,
            }
        })?;

        let status_code = response.status().as_u16();
        let body = response
            .body_mut()
            .with_config()
            .limit(16 * 1024 * 1024)
            .read_to_string()
            .map_err(|err| {
                let is_timeout = matches!(err, ureq::Error::Timeout(_));
                GoalDecisionError::Retryable {
                    message: format!("failed to read HTTP response body: {err}"),
                    status_code: Some(status_code),
                    is_timeout,
                }
            })?;

        Ok(DecisionHttpResponse { status_code, body })
    }
}

/// Google Gemini Decision 2 client (native slowed silent MP4 video clip + multi-frame fallback).
pub struct GeminiDecisionClient {
    pub api_key: String,
    pub model: String,
    pub resolution: String,
    pub endpoint_url: String,
    pub max_concurrency: usize,
    transport: Arc<dyn DecisionTransport>,
}

impl GeminiDecisionClient {
    pub fn new(
        api_key: impl Into<String>,
        model: Option<String>,
        resolution: Option<String>,
        endpoint_url: Option<String>,
        max_concurrency: usize,
    ) -> Result<Self, GoalDecisionError> {
        Self::with_transport(
            api_key,
            model,
            resolution,
            endpoint_url,
            max_concurrency,
            Arc::new(UreqTransport),
        )
    }

    pub fn with_transport(
        api_key: impl Into<String>,
        model: Option<String>,
        resolution: Option<String>,
        endpoint_url: Option<String>,
        max_concurrency: usize,
        transport: Arc<dyn DecisionTransport>,
    ) -> Result<Self, GoalDecisionError> {
        let key = api_key.into().trim().to_string();
        if key.is_empty() {
            return Err(GoalDecisionError::Fatal {
                message: "Gemini Decision API key is required".to_string(),
                status_code: None,
            });
        }
        Ok(Self {
            api_key: key,
            model: model
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| GEMINI_DEFAULT_MODEL.to_string()),
            resolution: resolution
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| GEMINI_DEFAULT_RESOLUTION.to_string()),
            endpoint_url: endpoint_url
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| GEMINI_DECISIONS_URL.to_string()),
            max_concurrency: max_concurrency.max(1),
            transport,
        })
    }

    pub fn capabilities(&self) -> GoalDecisionCapabilities {
        GoalDecisionCapabilities {
            supported_media: BTreeSet::from([
                GoalDecisionMediaKind::VideoClip,
                GoalDecisionMediaKind::KeyframeSequence,
                GoalDecisionMediaKind::KeyframeGrid,
            ]),
            preferred_media: GoalDecisionMediaKind::VideoClip,
            max_concurrency: self.max_concurrency,
            supports_outcome_classification: true,
        }
    }

    pub fn cache_fingerprint(&self) -> String {
        format!(
            "gemini-decision-2|{}|{}|{}|{}",
            self.endpoint_url, self.model, GEMINI_PROMPT_VERSION, self.resolution
        )
    }

    pub fn evaluate_once(
        &self,
        request: &GoalDecisionRequest,
    ) -> Result<GoalDecisionAnswer, GoalDecisionError> {
        let payload = build_gemini_decision_payload(&request.media, &self.model, &self.resolution);
        let body = serde_json::to_vec(&payload).map_err(|e| GoalDecisionError::InvalidResponse {
            message: format!("failed to serialize Gemini request JSON: {e}"),
        })?;
        let http_req = DecisionHttpRequest {
            url: self.endpoint_url.clone(),
            headers: vec![
                ("x-goog-api-key".to_string(), self.api_key.clone()),
                ("Content-Type".to_string(), "application/json".to_string()),
            ],
            body,
            timeout_secs: request.timeout_secs,
        };
        let resp = self.transport.post(&http_req)?;
        if !(200..=299).contains(&resp.status_code) {
            return Err(classify_http_error(
                "Gemini Decision",
                resp.status_code,
                &resp.body,
            ));
        }
        parse_gemini_decision_response(&resp.body)
    }
}

/// OpenAI-compatible Chat Completions vision client (base64 JPEG multi-frame sequence or grid).
pub struct OpenAiCompatibleClient {
    pub endpoint_url: String,
    pub api_key: String,
    pub model: String,
    pub max_concurrency: usize,
    pub extra_headers: BTreeMap<String, String>,
    transport: Arc<dyn DecisionTransport>,
}

impl OpenAiCompatibleClient {
    pub fn new(
        api_key: impl Into<String>,
        model: Option<String>,
        endpoint_url: Option<String>,
        max_concurrency: usize,
    ) -> Self {
        Self::with_transport(
            api_key,
            model,
            endpoint_url,
            max_concurrency,
            BTreeMap::new(),
            Arc::new(UreqTransport),
        )
    }

    pub fn with_transport(
        api_key: impl Into<String>,
        model: Option<String>,
        endpoint_url: Option<String>,
        max_concurrency: usize,
        extra_headers: BTreeMap<String, String>,
        transport: Arc<dyn DecisionTransport>,
    ) -> Self {
        let resolved_url = normalize_openai_endpoint(
            endpoint_url
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .unwrap_or(OPENAI_DEFAULT_ENDPOINT),
        );
        Self {
            endpoint_url: resolved_url,
            api_key: api_key.into().trim().to_string(),
            model: model
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| OPENAI_DEFAULT_MODEL.to_string()),
            max_concurrency: max_concurrency.max(1),
            extra_headers,
            transport,
        }
    }

    pub fn capabilities(&self) -> GoalDecisionCapabilities {
        GoalDecisionCapabilities {
            supported_media: BTreeSet::from([
                GoalDecisionMediaKind::KeyframeSequence,
                GoalDecisionMediaKind::KeyframeGrid,
            ]),
            preferred_media: GoalDecisionMediaKind::KeyframeSequence,
            max_concurrency: self.max_concurrency,
            supports_outcome_classification: true,
        }
    }

    pub fn cache_fingerprint(&self) -> String {
        format!(
            "openai-compatible-vlm|{}|{}|{}",
            self.endpoint_url, self.model, OPENAI_PROMPT_VERSION
        )
    }

    pub fn evaluate_once(
        &self,
        request: &GoalDecisionRequest,
    ) -> Result<GoalDecisionAnswer, GoalDecisionError> {
        let payload = build_openai_vlm_payload(&request.media, &self.model)?;
        let body = serde_json::to_vec(&payload).map_err(|e| GoalDecisionError::InvalidResponse {
            message: format!("failed to serialize OpenAI VLM request JSON: {e}"),
        })?;

        let mut headers = vec![("Content-Type".to_string(), "application/json".to_string())];
        if !self.api_key.is_empty() {
            headers.push((
                "Authorization".to_string(),
                format!("Bearer {}", self.api_key),
            ));
        }
        for (k, v) in &self.extra_headers {
            headers.push((k.clone(), v.clone()));
        }

        let http_req = DecisionHttpRequest {
            url: self.endpoint_url.clone(),
            headers,
            body,
            timeout_secs: request.timeout_secs,
        };
        let resp = self.transport.post(&http_req)?;
        if !(200..=299).contains(&resp.status_code) {
            return Err(classify_http_error(
                "OpenAI VLM",
                resp.status_code,
                &resp.body,
            ));
        }
        parse_openai_vlm_response(&resp.body)
    }
}

/// Normalizes base URLs like `https://host/v1` into `https://host/v1/chat/completions`,
/// while preserving full URLs that already end with `/chat/completions`.
pub fn normalize_openai_endpoint(base_url: &str) -> String {
    let trimmed = base_url.trim().trim_end_matches('/');
    if trimmed.ends_with("/chat/completions") {
        trimmed.to_string()
    } else if trimmed.ends_with("/v1") {
        format!("{trimmed}/chat/completions")
    } else {
        trimmed.to_string()
    }
}

/// Unified dual-provider cloud decision client enum.
pub enum GoalDecisionClient {
    Gemini(GeminiDecisionClient),
    OpenAi(OpenAiCompatibleClient),
}

impl GoalDecisionClient {
    pub fn from_config(
        config: &GoalDecisionConfig,
        api_key: impl Into<String>,
        transport: Option<Arc<dyn DecisionTransport>>,
    ) -> Result<Self, GoalDecisionError> {
        let transport = transport.unwrap_or_else(|| Arc::new(UreqTransport));
        match config.provider {
            GoalDecisionProvider::Gemini => Ok(Self::Gemini(GeminiDecisionClient::with_transport(
                api_key,
                config.model.clone(),
                Some(config.resolution.clone()),
                config.base_url.clone(),
                config.concurrency,
                transport,
            )?)),
            GoalDecisionProvider::OpenAi => Ok(Self::OpenAi(
                OpenAiCompatibleClient::with_transport(
                    api_key,
                    config.model.clone(),
                    config.base_url.clone(),
                    config.concurrency,
                    BTreeMap::new(),
                    transport,
                ),
            )),
        }
    }

    pub fn provider(&self) -> GoalDecisionProvider {
        match self {
            Self::Gemini(_) => GoalDecisionProvider::Gemini,
            Self::OpenAi(_) => GoalDecisionProvider::OpenAi,
        }
    }

    pub fn model(&self) -> &str {
        match self {
            Self::Gemini(c) => &c.model,
            Self::OpenAi(c) => &c.model,
        }
    }

    pub fn endpoint_url(&self) -> &str {
        match self {
            Self::Gemini(c) => &c.endpoint_url,
            Self::OpenAi(c) => &c.endpoint_url,
        }
    }

    pub fn capabilities(&self) -> GoalDecisionCapabilities {
        match self {
            Self::Gemini(c) => c.capabilities(),
            Self::OpenAi(c) => c.capabilities(),
        }
    }

    pub fn cache_fingerprint(&self) -> String {
        match self {
            Self::Gemini(c) => c.cache_fingerprint(),
            Self::OpenAi(c) => c.cache_fingerprint(),
        }
    }

    pub fn evaluate_once(
        &self,
        request: &GoalDecisionRequest,
    ) -> Result<GoalDecisionAnswer, GoalDecisionError> {
        match self {
            Self::Gemini(c) => c.evaluate_once(request),
            Self::OpenAi(c) => c.evaluate_once(request),
        }
    }
}

/// Orchestrates concurrent cloud decision review with bounded retries, SHA-256 caching,
/// fatal circuit breaking, and automatic fallback to on-device edge verdicts.
pub struct GoalDecisionReviewer {
    client: GoalDecisionClient,
    config: GoalDecisionConfig,
    cache: Option<GoalDecisionCache>,
    sleeper: Arc<dyn Fn(Duration) + Send + Sync>,
}

impl GoalDecisionReviewer {
    pub fn new(client: GoalDecisionClient, config: GoalDecisionConfig) -> Self {
        let cache = config.cache_dir.as_ref().map(GoalDecisionCache::open);
        Self {
            client,
            config,
            cache,
            sleeper: Arc::new(std::thread::sleep),
        }
    }

    pub fn with_sleeper(
        mut self,
        sleeper: impl Fn(Duration) + Send + Sync + 'static,
    ) -> Self {
        self.sleeper = Arc::new(sleeper);
        self
    }

    pub fn client(&self) -> &GoalDecisionClient {
        &self.client
    }

    pub fn config(&self) -> &GoalDecisionConfig {
        &self.config
    }

    /// Reviews a batch of on-device candidates concurrently.
    ///
    /// When `config.fallback_on_error` is `true` (the default), any media prep error,
    /// network timeout, malformed JSON, or fatal API error automatically falls back to
    /// the candidate's on-device `local_verdict` so edge detections are never lost.
    pub fn review_batch(&self, inputs: Vec<CandidateReviewInput>) -> BatchReviewResult {
        if inputs.is_empty() {
            return BatchReviewResult {
                items: Vec::new(),
                summary: ReviewBatchSummary::default(),
                warnings: Vec::new(),
                fatal_error: None,
            };
        }

        let caps = self.client.capabilities();
        let worker_count = self
            .config
            .concurrency
            .min(caps.max_concurrency)
            .clamp(1, inputs.len());
        let requires_made = caps.supports_outcome_classification;
        let fingerprint = self.client.cache_fingerprint();

        let queue = Mutex::new(VecDeque::from(inputs));
        let fatal_stop = AtomicBool::new(false);
        let fatal_message: Mutex<Option<String>> = Mutex::new(None);
        let outputs: Mutex<Vec<CandidateReviewOutcome>> = Mutex::new(Vec::new());
        let warnings: Mutex<Vec<String>> = Mutex::new(Vec::new());

        std::thread::scope(|scope| {
            for _ in 0..worker_count {
                scope.spawn(|| loop {
                    let next_item = {
                        let Ok(mut q) = queue.lock() else {
                            break;
                        };
                        q.pop_front()
                    };
                    let Some(item) = next_item else {
                        break;
                    };

                    let outcome = self.review_one(
                        item,
                        &fingerprint,
                        requires_made,
                        &fatal_stop,
                        &fatal_message,
                        &warnings,
                    );

                    if let Ok(mut out) = outputs.lock() {
                        out.push(outcome);
                    }
                });
            }
        });

        let mut items = outputs.into_inner().unwrap_or_default();
        items.sort_by_key(|it| it.candidate.index);

        let mut summary = ReviewBatchSummary {
            candidate_count: items.len(),
            ..ReviewBatchSummary::default()
        };
        for item in &items {
            match item.cloud_status {
                GoalDecisionStatus::Confirmed => summary.confirmed_count += 1,
                GoalDecisionStatus::Review => summary.review_count += 1,
                GoalDecisionStatus::Rejected => summary.rejected_count += 1,
                GoalDecisionStatus::FallbackLocal => summary.fallback_count += 1,
                GoalDecisionStatus::Error => summary.error_count += 1,
            }
            if item.cached {
                summary.cached_calls += 1;
            } else if item.answer.is_some() {
                summary.api_calls += 1;
            }
            if let Some(ref ans) = item.answer {
                summary.input_tokens = summary.input_tokens.saturating_add(ans.input_tokens);
                summary.total_tokens = summary.total_tokens.saturating_add(ans.total_tokens);
            }
        }

        let warnings = warnings.into_inner().unwrap_or_default();
        let fatal_error = fatal_message.into_inner().unwrap_or(None);

        BatchReviewResult {
            items,
            summary,
            warnings,
            fatal_error,
        }
    }

    fn review_one(
        &self,
        item: CandidateReviewInput,
        fingerprint: &str,
        requires_made: bool,
        fatal_stop: &AtomicBool,
        fatal_message: &Mutex<Option<String>>,
        warnings: &Mutex<Vec<String>>,
    ) -> CandidateReviewOutcome {
        let candidate = item.candidate;
        let review_mode = item.review_mode;
        let media = match item.media {
            Ok(m) => m,
            Err(err_msg) => {
                return self.make_failure_outcome(
                    candidate,
                    review_mode,
                    format!("candidate media preparation failed: {err_msg}"),
                    warnings,
                );
            }
        };

        let cache_key = self.cache.as_ref().map(|_| {
            let digest = GoalDecisionCache::media_digest(&media);
            GoalDecisionCache::make_key(&digest, fingerprint)
        });

        if let (Some(cache), Some(key)) = (&self.cache, &cache_key) {
            if let Some(cached_answer) = cache.get(key) {
                let cloud_status = self.config.classify(
                    Some(cached_answer.probability),
                    cached_answer.outcome,
                    requires_made,
                );
                let final_verdict = map_cloud_status_to_verdict(cloud_status, candidate.local_verdict);
                return CandidateReviewOutcome {
                    candidate,
                    review_mode,
                    cloud_status,
                    final_verdict,
                    answer: Some(cached_answer),
                    cached: true,
                    fallback_to_local: false,
                    error: None,
                };
            }
        }

        if fatal_stop.load(Ordering::SeqCst) {
            let prior = fatal_message
                .lock()
                .ok()
                .and_then(|g| g.clone())
                .unwrap_or_else(|| "previous fatal cloud API error".to_string());
            return self.make_failure_outcome(
                candidate,
                review_mode,
                format!("skipped after fatal error: {prior}"),
                warnings,
            );
        }

        let request = GoalDecisionRequest {
            candidate: candidate.clone(),
            rim_box: item.rim_box,
            review_mode,
            media,
            timeout_secs: self.config.timeout_secs,
        };

        match self.evaluate_with_retries(&request, fatal_stop, fatal_message) {
            Ok(answer) => {
                if let (Some(cache), Some(key)) = (&self.cache, &cache_key) {
                    cache.put(key.clone(), answer.clone());
                }
                let cloud_status = self.config.classify(
                    Some(answer.probability),
                    answer.outcome,
                    requires_made,
                );
                let final_verdict = map_cloud_status_to_verdict(cloud_status, candidate.local_verdict);
                CandidateReviewOutcome {
                    candidate,
                    review_mode,
                    cloud_status,
                    final_verdict,
                    answer: Some(answer),
                    cached: false,
                    fallback_to_local: false,
                    error: None,
                }
            }
            Err(err) => self.make_failure_outcome(candidate, review_mode, err.to_string(), warnings),
        }
    }

    fn evaluate_with_retries(
        &self,
        request: &GoalDecisionRequest,
        fatal_stop: &AtomicBool,
        fatal_message: &Mutex<Option<String>>,
    ) -> Result<GoalDecisionAnswer, GoalDecisionError> {
        let max_attempts = self.config.max_attempts.max(1);
        let base_backoff = self.config.retry_backoff_secs.max(0.0);

        for attempt in 0..max_attempts {
            if fatal_stop.load(Ordering::SeqCst) {
                let prior = fatal_message
                    .lock()
                    .ok()
                    .and_then(|g| g.clone())
                    .unwrap_or_else(|| "decision client stopped after fatal error".to_string());
                return Err(GoalDecisionError::Fatal {
                    message: prior,
                    status_code: None,
                });
            }

            match self.client.evaluate_once(request) {
                Ok(answer) => return Ok(answer),
                Err(err) => {
                    if err.is_fatal() {
                        if let Ok(mut guard) = fatal_message.lock() {
                            if guard.is_none() {
                                *guard = Some(err.to_string());
                            }
                        }
                        fatal_stop.store(true, Ordering::SeqCst);
                        return Err(err);
                    }
                    if !err.is_retryable() || attempt + 1 >= max_attempts {
                        return Err(err);
                    }
                    let delay_secs = base_backoff * (1u64 << attempt.min(10)) as f64;
                    if delay_secs > 0.0 {
                        (self.sleeper)(Duration::from_secs_f64(delay_secs));
                    }
                }
            }
        }

        Err(GoalDecisionError::Retryable {
            message: "cloud decision retries exhausted".to_string(),
            status_code: None,
            is_timeout: false,
        })
    }

    fn make_failure_outcome(
        &self,
        candidate: super::models::GoalCandidate,
        review_mode: super::models::GoalDecisionReviewMode,
        err_msg: String,
        warnings: &Mutex<Vec<String>>,
    ) -> CandidateReviewOutcome {
        if self.config.fallback_on_error {
            let local_verdict = candidate.local_verdict;
            if let Ok(mut w) = warnings.lock() {
                w.push(format!(
                    "candidate #{} ({:.2}s) cloud decision failed ({err_msg}); fell back to local verdict {:?}",
                    candidate.index, candidate.timestamp, local_verdict
                ));
            }
            CandidateReviewOutcome {
                candidate,
                review_mode,
                cloud_status: GoalDecisionStatus::FallbackLocal,
                final_verdict: local_verdict,
                answer: None,
                cached: false,
                fallback_to_local: true,
                error: Some(err_msg),
            }
        } else {
            if let Ok(mut w) = warnings.lock() {
                w.push(format!(
                    "candidate #{} ({:.2}s) cloud decision error: {err_msg}",
                    candidate.index, candidate.timestamp
                ));
            }
            CandidateReviewOutcome {
                candidate,
                review_mode,
                cloud_status: GoalDecisionStatus::Error,
                final_verdict: GoalVerdict::Missed,
                answer: None,
                cached: false,
                fallback_to_local: false,
                error: Some(err_msg),
            }
        }
    }
}

fn map_cloud_status_to_verdict(
    status: GoalDecisionStatus,
    local_verdict: GoalVerdict,
) -> GoalVerdict {
    match status {
        GoalDecisionStatus::Confirmed => GoalVerdict::Made,
        GoalDecisionStatus::Review => GoalVerdict::Ambiguous,
        GoalDecisionStatus::Rejected => GoalVerdict::Missed,
        GoalDecisionStatus::FallbackLocal => local_verdict,
        GoalDecisionStatus::Error => GoalVerdict::Missed,
    }
}
