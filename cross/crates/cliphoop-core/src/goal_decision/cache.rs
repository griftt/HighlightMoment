use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;

use sha2::{Digest, Sha256};

use super::models::{GoalDecisionAnswer, GoalDecisionMedia};

static NEXT_TMP_SEQ: AtomicU64 = AtomicU64::new(1);

/// Thread-safe persistent SHA-256 cache for cloud decision answers,
/// aligned with `highlightmoment-cli/decision/cache.py` and `VideoAnalysisSDK/GoalDecisionCache.swift`.
pub struct GoalDecisionCache {
    file_path: PathBuf,
    entries: Mutex<BTreeMap<String, GoalDecisionAnswer>>,
}

impl GoalDecisionCache {
    pub fn open(directory: impl AsRef<Path>) -> Self {
        let dir = directory.as_ref().to_path_buf();
        let file_path = dir.join("goal_decision_cache.json");
        let loaded = Self::load(&file_path);
        Self {
            file_path,
            entries: Mutex::new(loaded),
        }
    }

    pub fn sha256_hex(bytes: &[u8]) -> String {
        let mut hasher = Sha256::new();
        hasher.update(bytes);
        hex_lower(&hasher.finalize())
    }

    pub fn media_digest(media: &GoalDecisionMedia) -> String {
        match media {
            GoalDecisionMedia::VideoClip { bytes, .. }
            | GoalDecisionMedia::KeyframeGrid { bytes, .. } => Self::sha256_hex(bytes),
            GoalDecisionMedia::KeyframeSequence { frames, .. } => {
                let mut hasher = Sha256::new();
                for frame in frames {
                    hasher.update((frame.len() as u64).to_le_bytes());
                    hasher.update(frame);
                }
                hex_lower(&hasher.finalize())
            }
        }
    }

    pub fn make_key(media_digest: &str, strategy_fingerprint: &str) -> String {
        Self::sha256_hex(format!("{media_digest}|{strategy_fingerprint}").as_bytes())
    }

    pub fn get(&self, key: &str) -> Option<GoalDecisionAnswer> {
        let guard = self.entries.lock().ok()?;
        guard.get(key).cloned()
    }

    pub fn put(&self, key: String, answer: GoalDecisionAnswer) {
        let Ok(mut guard) = self.entries.lock() else {
            return;
        };
        guard.insert(key, answer);
        self.persist_locked(&guard);
    }

    fn load(path: &Path) -> BTreeMap<String, GoalDecisionAnswer> {
        let Ok(raw) = std::fs::read_to_string(path) else {
            return BTreeMap::new();
        };
        serde_json::from_str(&raw).unwrap_or_default()
    }

    fn persist_locked(&self, snapshot: &BTreeMap<String, GoalDecisionAnswer>) {
        let Some(parent) = self.file_path.parent() else {
            return;
        };
        if std::fs::create_dir_all(parent).is_err() {
            return;
        }
        let Ok(serialized) = serde_json::to_string(snapshot) else {
            return;
        };
        let pid = std::process::id();
        let seq = NEXT_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
        let tmp = parent.join(format!("goal_decision_cache.{pid}.{seq}.tmp"));
        if std::fs::write(&tmp, &serialized).is_ok() {
            if std::fs::rename(&tmp, &self.file_path).is_err() {
                let _ = std::fs::write(&self.file_path, &serialized);
                let _ = std::fs::remove_file(&tmp);
            }
        } else {
            let _ = std::fs::remove_file(&tmp);
        }
    }
}

fn hex_lower(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}
