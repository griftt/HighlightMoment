#![cfg(feature = "cloud-decision")]

use std::collections::{BTreeMap, BTreeSet};
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use cliphoop_core::goal_decision::{
    build_gemini_decision_payload, build_openai_vlm_payload, classify_http_error,
    cluster_candidate_hits, compute_rim_roi_crop, normalize_openai_endpoint,
    parse_gemini_decision_response, parse_openai_vlm_response, review_clip_window,
    review_output_fps, should_use_rim_roi, CandidateHit, CandidateReviewInput, DecisionHttpRequest,
    DecisionHttpResponse, DecisionTransport, GeminiDecisionClient, GoalCandidate,
    GoalDecisionClient, GoalDecisionConfig, GoalDecisionError, GoalDecisionMedia,
    GoalDecisionMediaKind, GoalDecisionOutcome, GoalDecisionProvider, GoalDecisionRequest,
    GoalDecisionReviewMode, GoalDecisionReviewer, GoalDecisionStatus, OpenAiCompatibleClient,
    ReviewClipPlan, UreqTransport, GEMINI_DECISIONS_URL, GEMINI_DEFAULT_MODEL,
    GEMINI_PROMPT_VERSION,
};
use cliphoop_core::{GoalVerdict, Rect};
use serde_json::json;

struct FnTransport<F>(F);

impl<F> DecisionTransport for FnTransport<F>
where
    F: Fn(&DecisionHttpRequest) -> Result<DecisionHttpResponse, GoalDecisionError> + Send + Sync,
{
    fn post(&self, req: &DecisionHttpRequest) -> Result<DecisionHttpResponse, GoalDecisionError> {
        (self.0)(req)
    }
}

fn make_candidate(index: usize, timestamp: f64, local_verdict: GoalVerdict) -> GoalCandidate {
    GoalCandidate {
        index,
        timestamp,
        confidence: 0.82,
        distance: 0.04,
        rim_box: Some(Rect::new(0.45, 0.25, 0.08, 0.05)),
        local_verdict,
        local_evidence: None,
    }
}

fn gemini_ok_body(prob: f64, outcome: &str) -> String {
    json!({
        "answers": {
            "is_goal": { "noul": prob, "confidence": 0.91 },
            "outcome": {
                "choice": outcome,
                "probabilities": { outcome: prob }
            }
        },
        "usage": {
            "input_tokens": 1850,
            "total_tokens": 1920
        }
    })
    .to_string()
}

fn openai_ok_body(content: &str) -> String {
    json!({
        "choices": [{
            "message": {
                "role": "assistant",
                "content": content
            }
        }],
        "usage": {
            "prompt_tokens": 900,
            "total_tokens": 960
        }
    })
    .to_string()
}

// MARK: - Prompt & Payload Parity Tests

#[test]
fn gemini_payload_matches_decision2_v4_spec() {
    assert_eq!(GEMINI_PROMPT_VERSION, "2026-12-19-v4");
    let payload = build_gemini_decision_payload(
        &GoalDecisionMedia::video_mp4(b"abc".to_vec()),
        GEMINI_DEFAULT_MODEL,
        "high",
    );
    assert_eq!(payload["model"], "gemini-decision-2");
    assert_eq!(payload["input"][0]["type"], "video");
    assert_eq!(payload["input"][0]["mime_type"], "video/mp4");
    assert_eq!(payload["input"][0]["resolution"], "high");
    assert_eq!(payload["input"][0]["data"], "YWJj");
    assert_eq!(payload["questions"]["is_goal"]["type"], "noul");
    let instructions = payload["questions"]["is_goal"]["instructions"]
        .as_str()
        .expect("instructions str");
    assert!(instructions.contains("打板"));
    assert!(instructions.contains("球网"));
    assert!(instructions.contains("无声"));
    assert!(!instructions.contains("声音"));

    let criteria = payload["questions"]["outcome"]["criteria"]
        .as_object()
        .expect("criteria object");
    let keys: BTreeSet<&str> = criteria.keys().map(String::as_str).collect();
    assert_eq!(
        keys,
        BTreeSet::from([
            "made_swish_or_clean",
            "made_bank_or_bounce",
            "rim_or_board_miss",
            "grazed_or_passed_outside",
            "no_shot_or_unclear",
        ])
    );
}

#[test]
fn gemini_payload_supports_multiframe_fallback_and_openai_encodes_base64_frames() {
    let seq = GoalDecisionMedia::keyframe_sequence_jpeg(vec![b"f1".to_vec(), b"f2".to_vec()]);
    let gemini_payload = build_gemini_decision_payload(&seq, GEMINI_DEFAULT_MODEL, "low");
    let inputs = gemini_payload["input"].as_array().expect("input array");
    assert_eq!(inputs.len(), 2);
    assert_eq!(inputs[0]["type"], "image");
    assert_eq!(inputs[0]["mime_type"], "image/jpeg");
    assert_eq!(inputs[0]["resolution"], "low");

    let openai_payload = build_openai_vlm_payload(&seq, "gpt-4o-mini").expect("openai payload");
    assert_eq!(openai_payload["model"], "gpt-4o-mini");
    assert_eq!(openai_payload["temperature"], 0.0);
    assert_eq!(openai_payload["response_format"]["type"], "json_object");
    let content = openai_payload["messages"][0]["content"]
        .as_array()
        .expect("content array");
    assert_eq!(content.len(), 3);
    assert_eq!(content[0]["type"], "text");
    assert_eq!(
        content[1]["image_url"]["url"],
        "data:image/jpeg;base64,ZjE="
    );
    assert_eq!(
        content[2]["image_url"]["url"],
        "data:image/jpeg;base64,ZjI="
    );

    let err = build_openai_vlm_payload(&GoalDecisionMedia::video_mp4(b"mp4".to_vec()), "gpt-4o")
        .expect_err("openai must reject raw video");
    assert_eq!(
        err,
        GoalDecisionError::UnsupportedMedia(GoalDecisionMediaKind::VideoClip)
    );
}

#[test]
fn openai_endpoint_normalization_handles_v1_and_full_paths() {
    assert_eq!(
        normalize_openai_endpoint("https://api.example.com/v1"),
        "https://api.example.com/v1/chat/completions"
    );
    assert_eq!(
        normalize_openai_endpoint("https://api.example.com/v1/"),
        "https://api.example.com/v1/chat/completions"
    );
    assert_eq!(
        normalize_openai_endpoint("https://api.example.com/v1/chat/completions"),
        "https://api.example.com/v1/chat/completions"
    );
    assert_eq!(
        normalize_openai_endpoint("http://127.0.0.1:8080/custom/endpoint"),
        "http://127.0.0.1:8080/custom/endpoint"
    );
}

// MARK: - Candidate Window, ROI Geometry & Clustering Parity Tests

#[test]
fn rim_roi_window_fps_and_clustering_match_decision2_reference() {
    let far_rim = Rect::new(0.4497, 0.3506, 0.0276, 0.0125);
    let near_rim = Rect::new(0.48, 0.05, 0.088, 0.070);

    assert!(should_use_rim_roi(Some(far_rim), 1920, 1080, 0.06));
    assert!(!should_use_rim_roi(Some(near_rim), 1920, 1080, 0.06));
    assert!(!should_use_rim_roi(None, 1920, 1080, 0.06));
    assert!(!should_use_rim_roi(Some(far_rim), 0, 1080, 0.06));

    // Fixed camera ROI crop matches clips.py: 486x486
    let (x0, y0, w, h) = compute_rim_roi_crop(far_rim, 1920, 1080, false);
    assert_eq!((w, h), (486, 486));
    assert!(x0 + w <= 1920 && y0 + h <= 1080);

    // Dynamic camera wide ROI crop matches clips.py: 636x636
    let (dx0, dy0, dw, dh) = compute_rim_roi_crop(far_rim, 1920, 1080, true);
    assert_eq!((dw, dh), (636, 636));
    assert!(dx0 + dw <= 1920 && dy0 + dh <= 1080);

    // Low-res video stays even and bounded by short side
    let (lx0, ly0, lw, lh) = compute_rim_roi_crop(far_rim, 640, 360, false);
    assert_eq!(lw, lh);
    assert!(lw <= 360 && lw % 2 == 0);
    assert!(lx0 + lw <= 640 && ly0 + lh <= 360);

    // Review window parity (center, start edge, end edge, compact custom pre/post)
    assert_eq!(review_clip_window(10.0, 60.0, 3.0, 3.0, false), (8.0, 4.0));
    assert_eq!(review_clip_window(10.0, 60.0, 3.0, 3.0, true), (8.5, 3.5));
    assert_eq!(review_clip_window(0.5, 60.0, 3.0, 3.0, false), (1.0, 2.5));
    assert_eq!(review_clip_window(59.5, 60.0, 3.0, 3.0, false), (57.5, 2.5));
    // Compact custom window omits offset so timestamp remains centered
    assert_eq!(review_clip_window(10.0, 60.0, 1.5, 1.5, true), (8.5, 3.0));

    // Review output FPS parity
    assert_eq!(review_output_fps(Some(60.0), 1.5), 30);
    assert_eq!(review_output_fps(Some(60.0), 2.0), 30);
    assert_eq!(review_output_fps(Some(30.0), 1.5), 20);
    assert_eq!(review_output_fps(Some(30.0), 2.0), 15);
    assert_eq!(review_output_fps(Some(120.0), 1.5), 30);
    assert_eq!(review_output_fps(Some(24.0), 2.0), 15);
    assert_eq!(review_output_fps(None, 1.5), 30);

    // ReviewClipPlan caps bitrate & FPS for ROI vs full
    let roi_plan = ReviewClipPlan::build(
        10.0,
        60.0,
        3.0,
        3.0,
        Some(far_rim),
        1920,
        1080,
        Some(30.0),
        0.06,
        1080,
        false,
        false,
    );
    assert_eq!(roi_plan.review_mode, GoalDecisionReviewMode::Roi2x);
    assert_eq!(roi_plan.output_fps, 15);
    assert_eq!(roi_plan.max_bitrate, "450k");
    assert_eq!(roi_plan.bufsize, "900k");
    assert_eq!(roi_plan.keyframe_timestamps(6).len(), 6);

    // Candidate hit clustering respects cluster_gap and max_cluster_span
    let hits = vec![
        CandidateHit {
            timestamp: 10.0,
            confidence: 0.7,
            distance: 0.08,
            rim_box: Some(far_rim),
        },
        CandidateHit {
            timestamp: 10.5,
            confidence: 0.9,
            distance: 0.02,
            rim_box: Some(far_rim),
        },
        CandidateHit {
            timestamp: 12.0,
            confidence: 0.8,
            distance: 0.05,
            rim_box: Some(far_rim),
        },
        // Exceeds max_cluster_span (14.0 - 10.0 = 4.0 > 3.5) -> splits new cluster!
        CandidateHit {
            timestamp: 14.0,
            confidence: 0.85,
            distance: 0.03,
            rim_box: Some(far_rim),
        },
    ];
    let clustered = cluster_candidate_hits(&hits, 2.5, 3.5);
    assert_eq!(clustered.len(), 2);
    assert_eq!(clustered[0].timestamp, 10.5);
    assert_eq!(clustered[1].timestamp, 14.0);
}

// MARK: - JSON Parsing & Dirty Format Tolerance Tests

#[test]
fn parses_gemini_response_and_rejects_malformed_or_out_of_range() {
    let ok = parse_gemini_decision_response(&gemini_ok_body(0.9123, "made_swish_or_clean"))
        .expect("valid gemini response");
    assert!((ok.probability - 0.9123).abs() < 1e-6);
    assert_eq!(ok.outcome, Some(GoalDecisionOutcome::MadeSwishOrClean));
    assert_eq!(ok.confidence, Some(0.91));
    assert_eq!(ok.input_tokens, 1850);
    assert_eq!(ok.total_tokens, 1920);

    for bad in [
        "{}",
        r#"{"answers": {}}"#,
        r#"{"answers": {"is_goal": {}}}"#,
        r#"{"answers": {"is_goal": {"noul": "nope"}}}"#,
        r#"{"answers": {"is_goal": {"noul": 1.5}}}"#,
        r#"{"answers": {"is_goal": {"noul": -0.1}}}"#,
        "not json at all",
    ] {
        let err = parse_gemini_decision_response(bad).expect_err("should reject malformed");
        assert!(!err.is_retryable());
        assert!(!err.is_fatal());
    }
}

#[test]
fn parses_openai_vlm_dirty_json_formats_and_rejects_garbage() {
    // 1. Markdown fenced JSON with trailing comma and stringified probability
    let dirty_fenced = openai_ok_body(
        "经过逐帧观察，篮球空心入网。\n```json\n{\n  \"probability\": \"0.93\",\n  \"outcome\": \"Made-Swish-Or-Clean\",\n  \"reason\": \"球从篮圈上方落入并明显撑开球网\",\n}\n```\n结论完毕。",
    );
    let parsed = parse_openai_vlm_response(&dirty_fenced).expect("should parse dirty fenced JSON");
    assert!((parsed.probability - 0.93).abs() < 1e-6);
    assert_eq!(parsed.outcome, Some(GoalDecisionOutcome::MadeSwishOrClean));
    assert_eq!(
        parsed.reason.as_deref(),
        Some("球从篮圈上方落入并明显撑开球网")
    );
    assert_eq!(parsed.input_tokens, 900);
    assert_eq!(parsed.total_tokens, 960);

    // 2. Prose with extra braces inside string & array-style message.content
    let array_content = json!({
        "choices": [{
            "message": {
                "content": [
                    { "type": "text", "text": "分析结果：" },
                    { "type": "text", "text": "{\"probability\": 0.12, \"outcome\": \"rim_or_board_miss\", \"reason\": \"打铁弹框（未落入{网内}）\"}" }
                ]
            }
        }]
    })
    .to_string();
    let parsed2 = parse_openai_vlm_response(&array_content).expect("should parse array content");
    assert!((parsed2.probability - 0.12).abs() < 1e-6);
    assert_eq!(parsed2.outcome, Some(GoalDecisionOutcome::RimOrBoardMiss));
    assert!(parsed2.effective_reason().contains("打铁"));

    // 3. Boolean is_goal fallback when probability omitted
    let bool_only = openai_ok_body(r#"{"is_goal": false, "outcome": "grazed_or_passed_outside"}"#);
    let parsed3 = parse_openai_vlm_response(&bool_only).expect("should parse bool fallback");
    assert!(parsed3.probability < 0.2);
    assert_eq!(
        parsed3.outcome,
        Some(GoalDecisionOutcome::GrazedOrPassedOutside)
    );

    // 4. Rejects unparseable garbage or out-of-range probability
    for bad in [
        openai_ok_body("Sorry, I cannot see the video."),
        openai_ok_body(r#"{"probability": 1.8, "outcome": "made_goal"}"#),
        openai_ok_body(r#"{"outcome": "made_goal"}"#),
        "{}".to_string(),
    ] {
        assert!(parse_openai_vlm_response(&bad).is_err());
    }
}

#[test]
fn http_error_classification_matches_fatal_spending_cap_and_retryable() {
    assert!(classify_http_error("Gemini", 401, "invalid key").is_fatal());
    assert!(classify_http_error("Gemini", 403, "forbidden").is_fatal());
    let cap = classify_http_error(
        "Gemini",
        429,
        r#"{"error":{"message":"Monthly spending cap reached"}}"#,
    );
    assert!(cap.is_fatal());
    assert!(!cap.is_retryable());

    let rate = classify_http_error("Gemini", 429, "too many requests");
    assert!(rate.is_retryable());
    assert!(!rate.is_fatal());

    let srv = classify_http_error("Gemini", 503, "temporarily unavailable");
    assert!(srv.is_retryable());
    assert!(!srv.is_timeout());

    let gw_timeout = classify_http_error("Gemini", 504, "gateway timeout");
    assert!(gw_timeout.is_retryable());
    assert!(gw_timeout.is_timeout());
}

// MARK: - Reviewer: Confirm, Veto, Rescue, Retry, Fatal Circuit Breaker, Fallback & Cache

#[test]
fn reviewer_confirms_vetoes_rescues_and_enforces_made_outcome_gate() {
    let transport = Arc::new(FnTransport(|req: &DecisionHttpRequest| {
        let body: serde_json::Value = serde_json::from_slice(&req.body).expect("json body");
        let data = body["input"][0]["data"].as_str().unwrap_or("");
        // Distinct payloads per candidate
        let resp = match data {
            "YzE=" => gemini_ok_body(0.94, "made_swish_or_clean"), // c1: confirmed made
            "YzI=" => gemini_ok_body(0.08, "rim_or_board_miss"),   // c2: veto false positive
            "YzM=" => gemini_ok_body(0.91, "made_bank_or_bounce"), // c3: rescue ambiguous
            "YzQ=" => gemini_ok_body(0.92, "rim_or_board_miss"),   // c4: high prob but non-made -> review
            _ => unreachable!("unexpected payload {data}"),
        };
        Ok(DecisionHttpResponse {
            status_code: 200,
            body: resp,
        })
    }));

    let cfg = GoalDecisionConfig::default();
    let client = GoalDecisionClient::from_config(&cfg, "test-key", Some(transport)).unwrap();
    let reviewer = GoalDecisionReviewer::new(client, cfg).with_sleeper(|_| {});

    let inputs = vec![
        CandidateReviewInput {
            candidate: make_candidate(1, 10.0, GoalVerdict::Made),
            rim_box: None,
            review_mode: GoalDecisionReviewMode::Full1_5x,
            media: Ok(GoalDecisionMedia::video_mp4(b"c1".to_vec())),
        },
        CandidateReviewInput {
            candidate: make_candidate(2, 20.0, GoalVerdict::Made),
            rim_box: None,
            review_mode: GoalDecisionReviewMode::Full1_5x,
            media: Ok(GoalDecisionMedia::video_mp4(b"c2".to_vec())),
        },
        CandidateReviewInput {
            candidate: make_candidate(3, 30.0, GoalVerdict::Ambiguous),
            rim_box: None,
            review_mode: GoalDecisionReviewMode::Roi2x,
            media: Ok(GoalDecisionMedia::video_mp4(b"c3".to_vec())),
        },
        CandidateReviewInput {
            candidate: make_candidate(4, 40.0, GoalVerdict::Made),
            rim_box: None,
            review_mode: GoalDecisionReviewMode::Full1_5x,
            media: Ok(GoalDecisionMedia::video_mp4(b"c4".to_vec())),
        },
    ];

    let batch = reviewer.review_batch(inputs);
    assert_eq!(batch.items.len(), 4);
    assert_eq!(batch.items[0].cloud_status, GoalDecisionStatus::Confirmed);
    assert_eq!(batch.items[0].final_verdict, GoalVerdict::Made);

    assert_eq!(batch.items[1].cloud_status, GoalDecisionStatus::Rejected);
    assert_eq!(batch.items[1].final_verdict, GoalVerdict::Missed);

    assert_eq!(batch.items[2].cloud_status, GoalDecisionStatus::Confirmed);
    assert_eq!(batch.items[2].final_verdict, GoalVerdict::Made);

    assert_eq!(batch.items[3].cloud_status, GoalDecisionStatus::Review);
    assert_eq!(batch.items[3].final_verdict, GoalVerdict::Ambiguous);

    assert_eq!(batch.summary.confirmed_count, 2);
    assert_eq!(batch.summary.rejected_count, 1);
    assert_eq!(batch.summary.review_count, 1);
    assert_eq!(batch.summary.fallback_count, 0);
    assert_eq!(batch.summary.api_calls, 4);
    assert_eq!(batch.summary.input_tokens, 1850 * 4);
    assert!(batch.warnings.is_empty());
}

#[test]
fn reviewer_retries_transient_errors_with_exponential_backoff() {
    let attempts = Arc::new(AtomicUsize::new(0));
    let attempts_clone = Arc::clone(&attempts);
    let sleeps = Arc::new(Mutex::new(Vec::<u64>::new()));
    let sleeps_clone = Arc::clone(&sleeps);

    let transport = Arc::new(FnTransport(move |_req: &DecisionHttpRequest| {
        let n = attempts_clone.fetch_add(1, Ordering::SeqCst) + 1;
        if n < 3 {
            Ok(DecisionHttpResponse {
                status_code: 503,
                body: "service overloaded".to_string(),
            })
        } else {
            Ok(DecisionHttpResponse {
                status_code: 200,
                body: gemini_ok_body(0.95, "made_swish_or_clean"),
            })
        }
    }));

    let cfg = GoalDecisionConfig {
        max_attempts: 3,
        retry_backoff_secs: 0.5,
        ..GoalDecisionConfig::default()
    };
    let client = GoalDecisionClient::from_config(&cfg, "test-key", Some(transport)).unwrap();
    let reviewer = GoalDecisionReviewer::new(client, cfg).with_sleeper(move |dur| {
        sleeps_clone.lock().unwrap().push(dur.as_millis() as u64);
    });

    let batch = reviewer.review_batch(vec![CandidateReviewInput {
        candidate: make_candidate(1, 12.0, GoalVerdict::Made),
        rim_box: None,
        review_mode: GoalDecisionReviewMode::Full1_5x,
        media: Ok(GoalDecisionMedia::video_mp4(b"vid".to_vec())),
    }]);

    assert_eq!(attempts.load(Ordering::SeqCst), 3);
    assert_eq!(*sleeps.lock().unwrap(), vec![500, 1000]);
    assert_eq!(batch.items[0].cloud_status, GoalDecisionStatus::Confirmed);
    assert!(!batch.items[0].fallback_to_local);
}

#[test]
fn reviewer_falls_back_to_local_verdict_on_timeout_and_fatal_circuit_breaker() {
    // 1. Timeout exhausts retries -> falls back to local Made verdict
    let timeout_calls = Arc::new(AtomicUsize::new(0));
    let tc = Arc::clone(&timeout_calls);
    let timeout_transport = Arc::new(FnTransport(move |_req: &DecisionHttpRequest| {
        tc.fetch_add(1, Ordering::SeqCst);
        Err(GoalDecisionError::Retryable {
            message: "request timed out".to_string(),
            status_code: None,
            is_timeout: true,
        })
    }));

    let cfg = GoalDecisionConfig {
        max_attempts: 2,
        retry_backoff_secs: 0.0,
        fallback_on_error: true,
        ..GoalDecisionConfig::default()
    };
    let client = GoalDecisionClient::from_config(&cfg, "key", Some(timeout_transport)).unwrap();
    let reviewer = GoalDecisionReviewer::new(client, cfg).with_sleeper(|_| {});
    let batch = reviewer.review_batch(vec![CandidateReviewInput {
        candidate: make_candidate(1, 15.0, GoalVerdict::Made),
        rim_box: None,
        review_mode: GoalDecisionReviewMode::Full1_5x,
        media: Ok(GoalDecisionMedia::video_mp4(b"vid".to_vec())),
    }]);

    assert_eq!(timeout_calls.load(Ordering::SeqCst), 2);
    assert_eq!(
        batch.items[0].cloud_status,
        GoalDecisionStatus::FallbackLocal
    );
    assert_eq!(batch.items[0].final_verdict, GoalVerdict::Made);
    assert!(batch.items[0].fallback_to_local);
    assert!(batch.items[0]
        .error
        .as_deref()
        .unwrap_or("")
        .contains("timed out"));
    assert_eq!(batch.summary.fallback_count, 1);
    assert_eq!(batch.warnings.len(), 1);

    // 2. Fatal 401 trips circuit breaker: 2nd candidate skips network and immediately falls back
    let fatal_calls = Arc::new(AtomicUsize::new(0));
    let fc = Arc::clone(&fatal_calls);
    let fatal_transport = Arc::new(FnTransport(move |_req: &DecisionHttpRequest| {
        fc.fetch_add(1, Ordering::SeqCst);
        Ok(DecisionHttpResponse {
            status_code: 401,
            body: "invalid api key".to_string(),
        })
    }));

    let cfg_fatal = GoalDecisionConfig {
        concurrency: 1,
        max_attempts: 3,
        fallback_on_error: true,
        ..GoalDecisionConfig::default()
    };
    let client_fatal =
        GoalDecisionClient::from_config(&cfg_fatal, "bad-key", Some(fatal_transport)).unwrap();
    let reviewer_fatal = GoalDecisionReviewer::new(client_fatal, cfg_fatal).with_sleeper(|_| {});
    let batch_fatal = reviewer_fatal.review_batch(vec![
        CandidateReviewInput {
            candidate: make_candidate(1, 5.0, GoalVerdict::Made),
            rim_box: None,
            review_mode: GoalDecisionReviewMode::Full1_5x,
            media: Ok(GoalDecisionMedia::video_mp4(b"v1".to_vec())),
        },
        CandidateReviewInput {
            candidate: make_candidate(2, 15.0, GoalVerdict::Ambiguous),
            rim_box: None,
            review_mode: GoalDecisionReviewMode::Full1_5x,
            media: Ok(GoalDecisionMedia::video_mp4(b"v2".to_vec())),
        },
    ]);

    assert_eq!(fatal_calls.load(Ordering::SeqCst), 1);
    assert!(batch_fatal.fatal_error.is_some());
    assert_eq!(batch_fatal.summary.fallback_count, 2);
    assert_eq!(batch_fatal.items[0].final_verdict, GoalVerdict::Made);
    assert_eq!(batch_fatal.items[1].final_verdict, GoalVerdict::Ambiguous);
    assert!(batch_fatal.items[1]
        .error
        .as_deref()
        .unwrap_or("")
        .contains("skipped after fatal error"));
}

#[test]
fn reviewer_respects_concurrency_limit_and_persists_sha256_cache() {
    let active = Arc::new(AtomicUsize::new(0));
    let peak = Arc::new(AtomicUsize::new(0));
    let calls = Arc::new(AtomicUsize::new(0));

    let a = Arc::clone(&active);
    let p = Arc::clone(&peak);
    let c = Arc::clone(&calls);

    let transport = Arc::new(FnTransport(move |_req: &DecisionHttpRequest| {
        let cur = a.fetch_add(1, Ordering::SeqCst) + 1;
        p.fetch_max(cur, Ordering::SeqCst);
        c.fetch_add(1, Ordering::SeqCst);
        std::thread::sleep(Duration::from_millis(25));
        a.fetch_sub(1, Ordering::SeqCst);
        Ok(DecisionHttpResponse {
            status_code: 200,
            body: gemini_ok_body(0.96, "made_swish_or_clean"),
        })
    }));

    let cache_dir = std::env::temp_dir().join(format!(
        "cliphoop_decision_cache_test_{}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&cache_dir);

    let cfg = GoalDecisionConfig {
        concurrency: 2,
        cache_dir: Some(cache_dir.clone()),
        ..GoalDecisionConfig::default()
    };
    let client = GoalDecisionClient::from_config(&cfg, "key", Some(transport)).unwrap();
    let reviewer = GoalDecisionReviewer::new(client, cfg.clone());

    let make_inputs = || {
        (1..=6)
            .map(|i| CandidateReviewInput {
                candidate: make_candidate(i, i as f64 * 5.0, GoalVerdict::Made),
                rim_box: None,
                review_mode: GoalDecisionReviewMode::Full1_5x,
                media: Ok(GoalDecisionMedia::video_mp4(format!("clip-{i}").into_bytes())),
            })
            .collect::<Vec<_>>()
    };

    let first = reviewer.review_batch(make_inputs());
    assert_eq!(first.summary.api_calls, 6);
    assert_eq!(first.summary.cached_calls, 0);
    assert!(
        peak.load(Ordering::SeqCst) <= 2,
        "peak concurrency exceeded 2: {}",
        peak.load(Ordering::SeqCst)
    );
    assert_eq!(
        first.items.iter().map(|i| i.candidate.index).collect::<Vec<_>>(),
        vec![1, 2, 3, 4, 5, 6]
    );

    // Second run with a new reviewer pointing at the same cache directory hits disk cache with 0 API calls
    let calls_before = calls.load(Ordering::SeqCst);
    let second_client = GoalDecisionClient::from_config(
        &cfg,
        "key",
        Some(Arc::new(FnTransport(|_: &DecisionHttpRequest| {
            panic!("should not call transport on cache hit")
        }))),
    )
    .unwrap();
    let second_reviewer = GoalDecisionReviewer::new(second_client, cfg);
    let second = second_reviewer.review_batch(make_inputs());
    assert_eq!(calls.load(Ordering::SeqCst), calls_before);
    assert_eq!(second.summary.api_calls, 0);
    assert_eq!(second.summary.cached_calls, 6);
    assert!(second.items.iter().all(|it| it.cached));

    let _ = std::fs::remove_dir_all(&cache_dir);
}

#[test]
fn goal_decision_cache_concurrent_puts_never_drop_entries() {
    use cliphoop_core::goal_decision::{GoalDecisionAnswer, GoalDecisionCache};

    let cache_dir = std::env::temp_dir().join(format!(
        "cliphoop_decision_cache_stress_{}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&cache_dir);
    let cache = Arc::new(GoalDecisionCache::open(&cache_dir));

    std::thread::scope(|scope| {
        for worker in 0..4usize {
            let c = Arc::clone(&cache);
            scope.spawn(move || {
                for i in 0..16usize {
                    let key = format!("w{worker}_k{i}");
                    c.put(
                        key,
                        GoalDecisionAnswer {
                            probability: 0.9,
                            outcome: Some(GoalDecisionOutcome::MadeSwishOrClean),
                            outcome_probabilities: BTreeMap::new(),
                            confidence: Some(0.95),
                            reason: None,
                            input_tokens: 100,
                            total_tokens: 120,
                        },
                    );
                }
            });
        }
    });

    let reloaded = GoalDecisionCache::open(&cache_dir);
    for worker in 0..4usize {
        for i in 0..16usize {
            let key = format!("w{worker}_k{i}");
            assert!(
                reloaded.get(&key).is_some(),
                "missing concurrently persisted key {key}"
            );
        }
    }

    let _ = std::fs::remove_dir_all(&cache_dir);
}

// MARK: - Real Loopback HTTP Wire Tests via UreqTransport

fn spawn_single_http_server(
    status_line: &'static str,
    response_body: String,
    delay: Duration,
) -> (String, Arc<Mutex<String>>, std::thread::JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").expect("bind loopback");
    let addr = listener.local_addr().expect("local addr");
    let captured = Arc::new(Mutex::new(String::new()));
    let captured_clone = Arc::clone(&captured);

    let handle = std::thread::spawn(move || {
        if let Ok((mut stream, _)) = listener.accept() {
            let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
            let mut raw = Vec::new();
            let mut buf = [0u8; 4096];
            let mut expected_total: Option<usize> = None;
            loop {
                match stream.read(&mut buf) {
                    Ok(0) => break,
                    Ok(n) => {
                        raw.extend_from_slice(&buf[..n]);
                        if expected_total.is_none() {
                            if let Some(pos) = raw.windows(4).position(|w| w == b"\r\n\r\n") {
                                let header_str = String::from_utf8_lossy(&raw[..pos]);
                                let content_len = header_str
                                    .lines()
                                    .find_map(|line| {
                                        let (k, v) = line.split_once(':')?;
                                        if k.eq_ignore_ascii_case("content-length") {
                                            v.trim().parse::<usize>().ok()
                                        } else {
                                            None
                                        }
                                    })
                                    .unwrap_or(0);
                                expected_total = Some(pos + 4 + content_len);
                            }
                        }
                        if let Some(total) = expected_total {
                            if raw.len() >= total {
                                break;
                            }
                        }
                    }
                    Err(_) => break,
                }
            }
            *captured_clone.lock().unwrap() = String::from_utf8_lossy(&raw).to_string();
            if !delay.is_zero() {
                std::thread::sleep(delay);
            }
            let reply = format!(
                "HTTP/1.1 {status_line}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                response_body.len(),
                response_body
            );
            let _ = stream.write_all(reply.as_bytes());
            let _ = stream.flush();
        }
    });

    (format!("http://{addr}"), captured, handle)
}

#[test]
fn ureq_transport_loopback_gemini_openai_and_timeout_fallback() {
    // 1. Gemini loopback wire check
    let (gemini_url, gemini_req_raw, h1) = spawn_single_http_server(
        "200 OK",
        gemini_ok_body(0.95, "made_swish_or_clean"),
        Duration::ZERO,
    );
    let gemini_client = GeminiDecisionClient::with_transport(
        "gem-secret-123",
        Some(GEMINI_DEFAULT_MODEL.to_string()),
        Some("high".to_string()),
        Some(format!("{gemini_url}/v1beta/decisions")),
        2,
        Arc::new(UreqTransport),
    )
    .unwrap();
    let req = GoalDecisionRequest {
        candidate: make_candidate(1, 8.0, GoalVerdict::Made),
        rim_box: None,
        review_mode: GoalDecisionReviewMode::Full1_5x,
        media: GoalDecisionMedia::video_mp4(b"fake-mp4".to_vec()),
        timeout_secs: 5.0,
    };
    let ans = gemini_client.evaluate_once(&req).expect("gemini loopback ok");
    h1.join().unwrap();
    assert!((ans.probability - 0.95).abs() < 1e-6);
    let raw1 = gemini_req_raw.lock().unwrap().to_lowercase();
    assert!(raw1.contains("post /v1beta/decisions"));
    assert!(raw1.contains("x-goog-api-key: gem-secret-123"));
    assert!(raw1.contains("gemini-decision-2"));

    // 2. OpenAI loopback wire check with dirty markdown JSON response
    let dirty_resp = openai_ok_body(
        "```json\n{\"probability\": 0.07, \"outcome\": \"rim_or_board_miss\", \"reason\": \"打铁弹框\",}\n```",
    );
    let (openai_url, openai_req_raw, h2) =
        spawn_single_http_server("200 OK", dirty_resp, Duration::ZERO);
    let openai_client = OpenAiCompatibleClient::with_transport(
        "sk-test-456",
        Some("gpt-4o-mini".to_string()),
        Some(format!("{openai_url}/v1")),
        2,
        BTreeMap::new(),
        Arc::new(UreqTransport),
    );
    let req2 = GoalDecisionRequest {
        candidate: make_candidate(2, 16.0, GoalVerdict::Made),
        rim_box: None,
        review_mode: GoalDecisionReviewMode::Roi2x,
        media: GoalDecisionMedia::keyframe_sequence_jpeg(vec![b"jpg1".to_vec(), b"jpg2".to_vec()]),
        timeout_secs: 5.0,
    };
    let ans2 = openai_client
        .evaluate_once(&req2)
        .expect("openai loopback ok");
    h2.join().unwrap();
    assert!((ans2.probability - 0.07).abs() < 1e-6);
    assert_eq!(ans2.outcome, Some(GoalDecisionOutcome::RimOrBoardMiss));
    let raw2 = openai_req_raw.lock().unwrap().clone();
    assert!(raw2.contains("POST /v1/chat/completions"));
    assert!(raw2.to_lowercase().contains("authorization: bearer sk-test-456"));
    assert!(raw2.contains("data:image/jpeg;base64,"));

    // 3. Slow loopback server exceeds timeout -> UreqTransport times out -> reviewer falls back to local verdict
    let (slow_url, _raw3, h3) = spawn_single_http_server(
        "200 OK",
        gemini_ok_body(0.05, "rim_or_board_miss"),
        Duration::from_millis(800),
    );
    let cfg = GoalDecisionConfig {
        provider: GoalDecisionProvider::Gemini,
        base_url: Some(format!("{slow_url}/v1beta/decisions")),
        timeout_secs: 0.2,
        max_attempts: 1,
        fallback_on_error: true,
        ..GoalDecisionConfig::default()
    };
    let slow_client = GoalDecisionClient::from_config(&cfg, "gem-key", None).unwrap();
    let reviewer = GoalDecisionReviewer::new(slow_client, cfg);
    let batch = reviewer.review_batch(vec![CandidateReviewInput {
        candidate: make_candidate(1, 22.0, GoalVerdict::Made),
        rim_box: None,
        review_mode: GoalDecisionReviewMode::Full1_5x,
        media: Ok(GoalDecisionMedia::video_mp4(b"mp4".to_vec())),
    }]);
    h3.join().unwrap();

    assert_eq!(
        batch.items[0].cloud_status,
        GoalDecisionStatus::FallbackLocal
    );
    assert_eq!(batch.items[0].final_verdict, GoalVerdict::Made);
    assert!(batch.items[0].fallback_to_local);
    assert_eq!(batch.summary.fallback_count, 1);

    // Sanity check default endpoint constant and loopback proxy bypass helper
    assert!(GEMINI_DECISIONS_URL.starts_with("https://generativelanguage.googleapis.com/"));
    assert!(cliphoop_core::goal_decision::is_loopback_url("http://127.0.0.1:7890/v1"));
    assert!(cliphoop_core::goal_decision::is_loopback_url("http://localhost:11434/v1/chat/completions"));
    assert!(cliphoop_core::goal_decision::is_loopback_url("http://[::1]:8080/v1"));
    assert!(!cliphoop_core::goal_decision::is_loopback_url(GEMINI_DECISIONS_URL));
    assert!(!cliphoop_core::goal_decision::is_loopback_url("https://api.openai.com/v1/chat/completions"));

    // Verify HTTPS uses NativeTls provider rather than failing with missing Rustls feature
    let https_err = UreqTransport
        .post(&DecisionHttpRequest {
            url: "https://127.0.0.1:1/health".to_string(),
            headers: Vec::new(),
            body: Vec::new(),
            timeout_secs: 1.0,
        })
        .expect_err("closed port must fail");
    let msg = https_err.to_string();
    assert!(
        !msg.contains("Rustls"),
        "UreqTransport must use NativeTls for https, got: {msg}"
    );
}
