use std::collections::BTreeMap;

use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine;
use serde_json::{json, Value};

use super::models::{
    GoalDecisionAnswer, GoalDecisionError, GoalDecisionMedia, GoalDecisionOutcome,
};

pub const GEMINI_IS_GOAL_INSTRUCTIONS_V4: &str = concat!(
    "请判断该无声视频片段中篮球是否有效投进目标篮筐得分。",
    "以下均属于有效进球：空心入网、打板后落入篮筐、碰篮圈颠动后最终掉进篮网、",
    "以及上篮/补篮/扣篮把球送过篮圈。",
    "请重点依据三类视觉证据判断：",
    "1) 轨迹：球从篮圈上方进入并穿过篮圈内部向下落出球网底端（落网后被篮下球员接住发球仍算进球）；",
    "2) 球网：球穿过时球网被明显撑开、翻起或向两侧剧烈抖动（注意排除微风或篮架轻震）；",
    "3) 球后反应：球垂直落在篮下、球员平静捡球发球或退防，而非向篮筐外弹开引发争抢篮板。",
    "以下明确不算进球：打铁或打板后弹开未落入网内；球仅擦到篮圈外侧、",
    "或从篮筐前方/后方/侧面掠过未穿过篮圈内部（即使视觉上与篮网短暂重叠）；",
    "三不沾；球在进筐前被封盖或接走。",
    "注意：正面或远景视角下，切勿仅凭球靠近篮网或短暂重合就判进球，必须确认球真正从篮圈上方穿过网底。"
);

pub const GEMINI_OUTCOME_INSTRUCTIONS_V4: &str =
    "仅根据画面视觉证据，目标篮筐附近最可能发生了什么？";

pub const OPENAI_VLM_PROMPT_V1: &str = concat!(
    "这是一组按时间顺序排列的篮球篮筐特写连续帧（无声）。请判断篮球是否有效投进目标篮筐得分。\n",
    "仅返回严格 JSON，不要包含额外解释或 Markdown 代码块：\n",
    "{\"probability\": 0.0到1.0之间的小数, \"outcome\": \"made_swish_or_clean\"|\"made_bank_or_bounce\"|\"rim_or_board_miss\"|\"grazed_or_passed_outside\"|\"no_shot_or_unclear\", \"reason\": \"一句话中文视觉依据\"}\n",
    "判定标准：1) 球从篮圈上方进入并穿过篮圈内部落出球网底端；2) 球穿过时球网明显撑开、翻起或抖动；3) 球垂直落在篮下而非弹开争抢篮板。",
    "打铁或打板弹开、仅擦篮圈外侧或从篮筐前后侧面掠过、三不沾或被封盖不算进球。"
);

/// Builds the exact Gemini Decision 2 v4 request payload, supporting native MP4 video clips
/// (Decision 2 default) as well as multi-frame image inputs.
pub fn build_gemini_decision_payload(
    media: &GoalDecisionMedia,
    model: &str,
    resolution: &str,
) -> Value {
    let input = match media {
        GoalDecisionMedia::VideoClip { bytes, mime_type } => vec![json!({
            "type": "video",
            "data": BASE64_STANDARD.encode(bytes),
            "mime_type": mime_type,
            "resolution": resolution,
        })],
        GoalDecisionMedia::KeyframeGrid {
            bytes, mime_type, ..
        } => vec![json!({
            "type": "image",
            "data": BASE64_STANDARD.encode(bytes),
            "mime_type": mime_type,
            "resolution": resolution,
        })],
        GoalDecisionMedia::KeyframeSequence { frames, mime_type } => frames
            .iter()
            .map(|frame| {
                json!({
                    "type": "image",
                    "data": BASE64_STANDARD.encode(frame),
                    "mime_type": mime_type,
                    "resolution": resolution,
                })
            })
            .collect(),
    };

    json!({
        "model": model,
        "input": input,
        "questions": {
            "is_goal": {
                "type": "noul",
                "instructions": GEMINI_IS_GOAL_INSTRUCTIONS_V4,
            },
            "outcome": {
                "type": "choice",
                "instructions": GEMINI_OUTCOME_INSTRUCTIONS_V4,
                "criteria": {
                    "made_swish_or_clean": "明确进球：空心入网、上篮或扣篮直接穿过篮圈内部落出球网",
                    "made_bank_or_bounce": "明确进球：打板或碰篮圈颠动后，最终穿过篮圈落入球网得分",
                    "rim_or_board_miss": "未进球：打铁或打板后弹开，未穿过篮圈落出球网",
                    "grazed_or_passed_outside": "未进球：球从篮筐侧面、前方、后方掠过或擦到篮圈外侧掉落，未穿过篮圈内部",
                    "no_shot_or_unclear": "无有效投篮、球在进筐前被封盖或接走，或严重遮挡无法判断",
                },
            },
        },
    })
}

/// Builds an OpenAI-compatible Chat Completions vision request payload from base64 JPEG frames.
pub fn build_openai_vlm_payload(
    media: &GoalDecisionMedia,
    model: &str,
) -> Result<Value, GoalDecisionError> {
    let image_items: Vec<Value> = match media {
        GoalDecisionMedia::KeyframeGrid {
            bytes, mime_type, ..
        } => vec![image_url_item(bytes, mime_type)],
        GoalDecisionMedia::KeyframeSequence { frames, mime_type } => {
            if frames.is_empty() {
                return Err(GoalDecisionError::InvalidResponse {
                    message: "keyframe sequence is empty".to_string(),
                });
            }
            frames
                .iter()
                .map(|frame| image_url_item(frame, mime_type))
                .collect()
        }
        GoalDecisionMedia::VideoClip { .. } => {
            return Err(GoalDecisionError::UnsupportedMedia(media.kind()));
        }
    };

    let mut content = Vec::with_capacity(1 + image_items.len());
    content.push(json!({
        "type": "text",
        "text": OPENAI_VLM_PROMPT_V1,
    }));
    content.extend(image_items);

    Ok(json!({
        "model": model,
        "temperature": 0.0,
        "response_format": { "type": "json_object" },
        "messages": [
            {
                "role": "user",
                "content": content,
            }
        ],
    }))
}

fn image_url_item(bytes: &[u8], mime_type: &str) -> Value {
    json!({
        "type": "image_url",
        "image_url": {
            "url": format!("data:{mime_type};base64,{}", BASE64_STANDARD.encode(bytes)),
        },
    })
}

/// Classifies non-2xx HTTP responses into fatal (circuit-breaking), retryable, or invalid response errors.
/// Matches `highlightmoment-cli/decision/gemini.py::classify_http_error` and `GeminiDecision2Strategy.swift`.
pub fn classify_http_error(provider: &str, status_code: u16, body: &str) -> GoalDecisionError {
    let snippet: String = body.chars().take(300).collect();
    let lowered = body.to_ascii_lowercase();
    let spending_markers = [
        "spending cap",
        "spending limit",
        "monthly spending",
        "billing account",
        "budget exhausted",
        "budget exceeded",
        "insufficient_quota",
    ];
    let is_fatal_status = matches!(status_code, 400 | 401 | 403 | 404);
    let is_spending_cap = spending_markers.iter().any(|m| lowered.contains(m));

    if is_fatal_status || is_spending_cap {
        return GoalDecisionError::Fatal {
            message: format!("{provider} API rejected request (HTTP {status_code}): {snippet}"),
            status_code: Some(status_code),
        };
    }
    if matches!(status_code, 408 | 409 | 425 | 429) || status_code >= 500 {
        return GoalDecisionError::Retryable {
            message: format!(
                "{provider} API temporarily unavailable (HTTP {status_code}): {snippet}"
            ),
            status_code: Some(status_code),
            is_timeout: status_code == 408 || status_code == 504,
        };
    }
    GoalDecisionError::InvalidResponse {
        message: format!("{provider} API error (HTTP {status_code}): {snippet}"),
    }
}

/// Parses a Gemini Decision 2 response body into a structured `GoalDecisionAnswer`.
pub fn parse_gemini_decision_response(raw_body: &str) -> Result<GoalDecisionAnswer, GoalDecisionError> {
    let root = parse_tolerant_json_value(raw_body).ok_or_else(|| {
        GoalDecisionError::InvalidResponse {
            message: format!(
                "malformed Gemini Decision JSON: {}",
                truncate_chars(raw_body, 200)
            ),
        }
    })?;
    let answers = root
        .get("answers")
        .and_then(Value::as_object)
        .ok_or_else(|| GoalDecisionError::InvalidResponse {
            message: "Gemini Decision response missing 'answers' object".to_string(),
        })?;
    let is_goal = answers
        .get("is_goal")
        .and_then(Value::as_object)
        .ok_or_else(|| GoalDecisionError::InvalidResponse {
            message: "Gemini Decision response missing 'answers.is_goal' object".to_string(),
        })?;

    let probability = is_goal
        .get("noul")
        .and_then(parse_json_probability)
        .ok_or_else(|| GoalDecisionError::InvalidResponse {
            message: "Gemini Decision response missing valid 'answers.is_goal.noul' in [0, 1]"
                .to_string(),
        })?;

    let outcome_block = answers.get("outcome").and_then(Value::as_object);
    let outcome = outcome_block
        .and_then(|obj| obj.get("choice"))
        .and_then(Value::as_str)
        .and_then(GoalDecisionOutcome::from_str_loose);

    let mut outcome_probabilities = BTreeMap::new();
    if let Some(probs) = outcome_block
        .and_then(|obj| obj.get("probabilities"))
        .and_then(Value::as_object)
    {
        for (k, v) in probs {
            if let Some(p) = parse_json_f64(v) {
                outcome_probabilities.insert(k.clone(), p);
            }
        }
    }

    let confidence = is_goal
        .get("confidence")
        .and_then(parse_json_f64)
        .filter(|v| (0.0..=1.0).contains(v));

    let reason = is_goal
        .get("reason")
        .or_else(|| is_goal.get("explanation"))
        .or_else(|| outcome_block.and_then(|o| o.get("reason")))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(String::from);

    let usage = root.get("usage").and_then(Value::as_object);
    let input_tokens = usage
        .and_then(|u| {
            u.get("input_tokens")
                .or_else(|| u.get("total_input_tokens"))
                .or_else(|| u.get("inputTokens"))
        })
        .and_then(parse_json_u64)
        .unwrap_or(0);
    let total_tokens = usage
        .and_then(|u| u.get("total_tokens").or_else(|| u.get("totalTokens")))
        .and_then(parse_json_u64)
        .unwrap_or(0);

    Ok(GoalDecisionAnswer {
        probability: round6(probability),
        outcome,
        outcome_probabilities,
        confidence,
        reason,
        input_tokens,
        total_tokens,
    })
}

/// Parses an OpenAI-compatible Chat Completions VLM response with dirty-JSON tolerance
/// (markdown code fences, leading/trailing prose, trailing commas, stringified floats,
/// and array-formatted `message.content` parts).
pub fn parse_openai_vlm_response(raw_body: &str) -> Result<GoalDecisionAnswer, GoalDecisionError> {
    let root: Value =
        serde_json::from_str(raw_body.trim_start_matches('\u{feff}')).map_err(|e| {
            GoalDecisionError::InvalidResponse {
                message: format!("OpenAI VLM response is not valid JSON: {e}"),
            }
        })?;

    let content_val = root
        .get("choices")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .and_then(|choice| choice.get("message"))
        .and_then(|msg| msg.get("content"))
        .ok_or_else(|| GoalDecisionError::InvalidResponse {
            message: "OpenAI VLM response missing choices[0].message.content".to_string(),
        })?;

    let content_text = extract_message_content_text(content_val).ok_or_else(|| {
        GoalDecisionError::InvalidResponse {
            message: "OpenAI VLM choices[0].message.content contains no text".to_string(),
        }
    })?;

    let parsed = parse_tolerant_json_value(&content_text).ok_or_else(|| {
        GoalDecisionError::InvalidResponse {
            message: format!(
                "OpenAI VLM content does not contain parseable JSON object: {}",
                truncate_chars(&content_text, 200)
            ),
        }
    })?;

    let obj = parsed
        .as_object()
        .ok_or_else(|| GoalDecisionError::InvalidResponse {
            message: "OpenAI VLM parsed payload is not a JSON object".to_string(),
        })?;

    let probability = obj
        .get("probability")
        .or_else(|| obj.get("goal_probability"))
        .or_else(|| obj.get("score"))
        .and_then(parse_json_probability)
        .or_else(|| {
            obj.get("is_goal")
                .or_else(|| obj.get("isGoal"))
                .and_then(Value::as_bool)
                .map(|made| if made { 0.95 } else { 0.05 })
        })
        .ok_or_else(|| GoalDecisionError::InvalidResponse {
            message: format!(
                "OpenAI VLM JSON missing valid probability in [0, 1]: {}",
                truncate_chars(&content_text, 200)
            ),
        })?;

    let outcome = obj
        .get("outcome")
        .or_else(|| obj.get("category"))
        .or_else(|| obj.get("label"))
        .and_then(Value::as_str)
        .and_then(GoalDecisionOutcome::from_str_loose);

    let confidence = obj
        .get("confidence")
        .and_then(parse_json_f64)
        .filter(|v| (0.0..=1.0).contains(v));

    let reason = obj
        .get("reason")
        .or_else(|| obj.get("explanation"))
        .or_else(|| obj.get("reasoning"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(String::from);

    let mut outcome_probabilities = BTreeMap::new();
    if let Some(probs) = obj
        .get("outcome_probabilities")
        .or_else(|| obj.get("outcomeProbabilities"))
        .and_then(Value::as_object)
    {
        for (k, v) in probs {
            if let Some(p) = parse_json_f64(v) {
                outcome_probabilities.insert(k.clone(), p);
            }
        }
    }

    let usage = root.get("usage").and_then(Value::as_object);
    let input_tokens = usage
        .and_then(|u| {
            u.get("prompt_tokens")
                .or_else(|| u.get("input_tokens"))
                .or_else(|| u.get("promptTokens"))
        })
        .and_then(parse_json_u64)
        .unwrap_or(0);
    let total_tokens = usage
        .and_then(|u| u.get("total_tokens").or_else(|| u.get("totalTokens")))
        .and_then(parse_json_u64)
        .unwrap_or(0);

    Ok(GoalDecisionAnswer {
        probability: round6(probability),
        outcome,
        outcome_probabilities,
        confidence,
        reason,
        input_tokens,
        total_tokens,
    })
}

fn extract_message_content_text(content: &Value) -> Option<String> {
    if let Some(s) = content.as_str() {
        let trimmed = s.trim();
        if !trimmed.is_empty() {
            return Some(trimmed.to_string());
        }
        return None;
    }
    if let Some(parts) = content.as_array() {
        let mut combined = String::new();
        for part in parts {
            if let Some(text) = part.get("text").and_then(Value::as_str) {
                if !combined.is_empty() {
                    combined.push('\n');
                }
                combined.push_str(text);
            } else if let Some(text) = part.as_str() {
                if !combined.is_empty() {
                    combined.push('\n');
                }
                combined.push_str(text);
            }
        }
        let trimmed = combined.trim();
        if !trimmed.is_empty() {
            return Some(trimmed.to_string());
        }
    }
    None
}

/// Parses a JSON value tolerating UTF-8 BOM, markdown code fences, prose wrappers, and trailing commas.
pub fn parse_tolerant_json_value(text: &str) -> Option<Value> {
    let trimmed = text.trim().trim_start_matches('\u{feff}').trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(val) = serde_json::from_str::<Value>(trimmed) {
        return Some(val);
    }

    let candidate = extract_balanced_json_object(trimmed)?;
    if let Ok(val) = serde_json::from_str::<Value>(&candidate) {
        return Some(val);
    }

    let cleaned = strip_trailing_commas(&candidate);
    serde_json::from_str::<Value>(&cleaned).ok()
}

/// Extracts the first balanced `{ ... }` JSON object while respecting string literals and escapes.
pub fn extract_balanced_json_object(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    let mut start_idx = None;
    let mut depth = 0usize;
    let mut in_string = false;
    let mut escape = false;

    for (i, &b) in bytes.iter().enumerate() {
        if in_string {
            if escape {
                escape = false;
            } else if b == b'\\' {
                escape = true;
            } else if b == b'"' {
                in_string = false;
            }
            continue;
        }
        match b {
            b'"' => {
                if start_idx.is_some() {
                    in_string = true;
                }
            }
            b'{' => {
                if start_idx.is_none() {
                    start_idx = Some(i);
                }
                depth += 1;
            }
            b'}' => {
                if let Some(start) = start_idx {
                    depth = depth.saturating_sub(1);
                    if depth == 0 {
                        return Some(text[start..=i].to_string());
                    }
                }
            }
            _ => {}
        }
    }
    None
}

fn strip_trailing_commas(input: &str) -> String {
    let chars: Vec<char> = input.chars().collect();
    let mut out = String::with_capacity(input.len());
    let mut in_string = false;
    let mut escape = false;
    let mut i = 0;

    while i < chars.len() {
        let ch = chars[i];
        if in_string {
            out.push(ch);
            if escape {
                escape = false;
            } else if ch == '\\' {
                escape = true;
            } else if ch == '"' {
                in_string = false;
            }
            i += 1;
            continue;
        }

        if ch == '"' {
            in_string = true;
            out.push(ch);
            i += 1;
            continue;
        }

        if ch == ',' {
            let mut lookahead = i + 1;
            while lookahead < chars.len() && chars[lookahead].is_whitespace() {
                lookahead += 1;
            }
            if lookahead < chars.len() && matches!(chars[lookahead], '}' | ']') {
                i += 1;
                continue;
            }
        }

        out.push(ch);
        i += 1;
    }

    out
}

fn parse_json_f64(v: &Value) -> Option<f64> {
    v.as_f64()
        .or_else(|| v.as_i64().map(|n| n as f64))
        .or_else(|| v.as_u64().map(|n| n as f64))
        .or_else(|| v.as_str().and_then(|s| s.trim().parse::<f64>().ok()))
        .filter(|v| v.is_finite())
}

fn parse_json_probability(v: &Value) -> Option<f64> {
    parse_json_f64(v).filter(|p| (0.0..=1.0).contains(p))
}

fn parse_json_u64(v: &Value) -> Option<u64> {
    v.as_u64()
        .or_else(|| v.as_i64().and_then(|n| u64::try_from(n).ok()))
        .or_else(|| v.as_f64().filter(|f| *f >= 0.0).map(|f| f.round() as u64))
        .or_else(|| v.as_str().and_then(|s| s.trim().parse::<u64>().ok()))
}

fn round6(v: f64) -> f64 {
    (v * 1_000_000.0).round() / 1_000_000.0
}

fn truncate_chars(text: &str, max_chars: usize) -> String {
    text.chars().take(max_chars).collect()
}
