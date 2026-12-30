use std::fs;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::ipc::{
    CameraMode, ClipVerdict, DetectionMode, HighlightClip, PlayerGroup, ReviewState, RimMarkSet,
    SessionDetail, SessionSummary,
};

pub const STORE_SCHEMA_VERSION: u32 = 1;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PersistedSettings {
    pub locale: Option<String>,
    pub detection_mode: DetectionMode,
    pub camera_mode: CameraMode,
    pub lead_sec: f64,
    pub trail_sec: f64,
    pub default_export_dir: Option<String>,
}

impl Default for PersistedSettings {
    fn default() -> Self {
        Self {
            locale: None,
            detection_mode: DetectionMode::Balanced,
            camera_mode: CameraMode::Fixed,
            lead_sec: 4.0,
            trail_sec: 2.5,
            default_export_dir: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PersistedStore {
    pub schema_version: u32,
    pub sessions: Vec<SessionDetail>,
    pub settings: PersistedSettings,
}

impl Default for PersistedStore {
    fn default() -> Self {
        Self {
            schema_version: STORE_SCHEMA_VERSION,
            sessions: seed_default_sessions(),
            settings: PersistedSettings::default(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct StorageEngine {
    path: Option<PathBuf>,
}

impl StorageEngine {
    pub fn in_memory() -> Self {
        Self { path: None }
    }

    pub fn open(path: PathBuf) -> Self {
        Self { path: Some(path) }
    }

    pub fn storage_path(&self) -> Option<&Path> {
        self.path.as_deref()
    }

    pub fn load_or_default(&self) -> PersistedStore {
        let Some(path) = self.path.as_deref() else {
            return PersistedStore::default();
        };

        if !path.exists() {
            let defaults = PersistedStore::default();
            let _ = self.save(&defaults);
            return defaults;
        }

        match fs::read_to_string(path)
            .ok()
            .and_then(|raw| serde_json::from_str::<PersistedStore>(&raw).ok())
        {
            Some(mut store) => {
                for session in &mut store.sessions {
                    recompute_session_metrics(session);
                }
                store
            }
            None => PersistedStore::default(),
        }
    }

    pub fn save(&self, store: &PersistedStore) -> Result<(), String> {
        let Some(path) = self.path.as_deref() else {
            return Ok(());
        };

        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)
                .map_err(|e| format!("Failed to create storage dir: {e}"))?;
        }

        let json = serde_json::to_string_pretty(store)
            .map_err(|e| format!("Failed to serialize store: {e}"))?;
        let tmp_path = path.with_extension("json.tmp");
        fs::write(&tmp_path, json).map_err(|e| format!("Failed to write temp store: {e}"))?;
        fs::rename(&tmp_path, path)
            .map_err(|e| format!("Failed to atomically commit store: {e}"))?;
        Ok(())
    }
}

pub fn recompute_session_metrics(detail: &mut SessionDetail) {
    let mut goal_count = 0u32;
    let mut pending_count = 0u32;
    let mut excluded_count = 0u32;
    let mut needs_review_count = 0u32;

    for clip in &detail.clips {
        match clip.verdict {
            ClipVerdict::Keep => goal_count += 1,
            ClipVerdict::Pending => {
                goal_count += 1;
                pending_count += 1;
            }
            ClipVerdict::Excluded => excluded_count += 1,
        }
        if clip.verdict != ClipVerdict::Excluded && (clip.needs_review || clip.player_id.is_none()) {
            needs_review_count += 1;
        }
    }

    for player in &mut detail.players {
        player.clip_count = detail
            .clips
            .iter()
            .filter(|clip| {
                clip.verdict != ClipVerdict::Excluded
                    && clip.player_id.as_deref() == Some(player.id.as_str())
            })
            .count() as u32;
        player.needs_review_count = detail
            .clips
            .iter()
            .filter(|clip| {
                clip.verdict != ClipVerdict::Excluded
                    && clip.player_id.as_deref() == Some(player.id.as_str())
                    && clip.needs_review
            })
            .count() as u32;
    }

    detail.summary.goal_count = goal_count;
    detail.summary.pending_count = pending_count;
    detail.summary.excluded_count = excluded_count;
    detail.summary.player_count = detail.players.len() as u32;
    detail.summary.needs_review_count = needs_review_count;
    detail.review_state.reviewed_count = detail
        .clips
        .iter()
        .filter(|c| c.verdict != ClipVerdict::Pending)
        .count() as u32;
}

pub fn run_shooter_grouping_preserving_overrides(detail: &mut SessionDetail) {
    if detail.players.is_empty() {
        detail.players.push(PlayerGroup {
            id: format!("pl_{}_auto_1", detail.summary.id),
            name: "#1 Scorer".to_string(),
            slot_number: 1,
            accent_color: "#FF8A2B".to_string(),
            clip_count: 0,
            manual_override: false,
            needs_review_count: 0,
        });
    }

    let player_ids: Vec<String> = detail.players.iter().map(|p| p.id.clone()).collect();
    for (idx, clip) in detail.clips.iter_mut().enumerate() {
        // Respect manualOverride so re-running AI grouping never clobbers user corrections
        if clip.manual_override {
            continue;
        }
        let target_id = &player_ids[idx % player_ids.len()];
        clip.player_id = Some(target_id.clone());
        clip.needs_review = clip.confidence < 0.88;
    }

    recompute_session_metrics(detail);
}

pub fn seed_default_sessions() -> Vec<SessionDetail> {
    let mut first = SessionDetail {
        summary: SessionSummary {
            id: "sess_night_run_01".to_string(),
            name: "Night Run · East Court 5v5".to_string(),
            created_at: "2026-12-29 20:40".to_string(),
            source_video_count: 3,
            total_duration_sec: 2840.0,
            camera_mode: CameraMode::Fixed,
            rotated_180: false,
            merged_chapters: true,
            goal_count: 0,
            pending_count: 0,
            excluded_count: 0,
            player_count: 0,
            needs_review_count: 0,
            source_paths: vec![
                "DJI_0104.MP4".to_string(),
                "DJI_0105.MP4".to_string(),
                "DJI_0106.MP4".to_string(),
            ],
        },
        players: vec![
            PlayerGroup {
                id: "pl_1".to_string(),
                name: "#7 Kai".to_string(),
                slot_number: 1,
                accent_color: "#FF8A2B".to_string(),
                clip_count: 0,
                manual_override: false,
                needs_review_count: 0,
            },
            PlayerGroup {
                id: "pl_2".to_string(),
                name: "#23 Marcus".to_string(),
                slot_number: 2,
                accent_color: "#38BDF8".to_string(),
                clip_count: 0,
                manual_override: false,
                needs_review_count: 0,
            },
            PlayerGroup {
                id: "pl_3".to_string(),
                name: "#11 Lin".to_string(),
                slot_number: 3,
                accent_color: "#34D399".to_string(),
                clip_count: 0,
                manual_override: false,
                needs_review_count: 0,
            },
        ],
        clips: vec![
            HighlightClip {
                id: "clip_01".to_string(),
                session_id: "sess_night_run_01".to_string(),
                index: 1,
                title: "Goal #01 · Corner Catch & Shoot".to_string(),
                source_file_name: "DJI_0104.MP4".to_string(),
                source_timestamp_sec: 142.4,
                duration_sec: 6.5,
                lead_sec: 4.0,
                trail_sec: 2.5,
                verdict: ClipVerdict::Keep,
                player_id: Some("pl_1".to_string()),
                confidence: 0.96,
                frames_under_rim: 7,
                drop_delta: 0.142,
                rim_anchor_x: 0.52,
                tags: vec!["3PT".to_string()],
                manual_override: false,
                needs_review: false,
            },
            HighlightClip {
                id: "clip_02".to_string(),
                session_id: "sess_night_run_01".to_string(),
                index: 2,
                title: "Goal #02 · Euro-step Layup".to_string(),
                source_file_name: "DJI_0104.MP4".to_string(),
                source_timestamp_sec: 388.2,
                duration_sec: 6.0,
                lead_sec: 3.5,
                trail_sec: 2.5,
                verdict: ClipVerdict::Pending,
                player_id: Some("pl_2".to_string()),
                confidence: 0.89,
                frames_under_rim: 5,
                drop_delta: 0.118,
                rim_anchor_x: 0.52,
                tags: vec!["And-1".to_string()],
                manual_override: false,
                needs_review: true,
            },
            HighlightClip {
                id: "clip_03".to_string(),
                session_id: "sess_night_run_01".to_string(),
                index: 3,
                title: "Goal #03 · Pull-up Midrange".to_string(),
                source_file_name: "DJI_0105.MP4".to_string(),
                source_timestamp_sec: 724.8,
                duration_sec: 6.5,
                lead_sec: 4.0,
                trail_sec: 2.5,
                verdict: ClipVerdict::Pending,
                player_id: None,
                confidence: 0.84,
                frames_under_rim: 4,
                drop_delta: 0.095,
                rim_anchor_x: 0.52,
                tags: vec![],
                manual_override: false,
                needs_review: true,
            },
            HighlightClip {
                id: "clip_04".to_string(),
                session_id: "sess_night_run_01".to_string(),
                index: 4,
                title: "Goal #04 · Fast Break Finish".to_string(),
                source_file_name: "DJI_0106.MP4".to_string(),
                source_timestamp_sec: 1621.5,
                duration_sec: 7.0,
                lead_sec: 4.0,
                trail_sec: 3.0,
                verdict: ClipVerdict::Keep,
                player_id: Some("pl_3".to_string()),
                confidence: 0.98,
                frames_under_rim: 8,
                drop_delta: 0.167,
                rim_anchor_x: 0.52,
                tags: vec!["Clutch".to_string()],
                manual_override: false,
                needs_review: false,
            },
            HighlightClip {
                id: "clip_05".to_string(),
                session_id: "sess_night_run_01".to_string(),
                index: 5,
                title: "Goal #05 · Baseline Reverse".to_string(),
                source_file_name: "DJI_0106.MP4".to_string(),
                source_timestamp_sec: 1945.0,
                duration_sec: 6.5,
                lead_sec: 4.0,
                trail_sec: 2.5,
                verdict: ClipVerdict::Keep,
                player_id: Some("pl_1".to_string()),
                confidence: 0.93,
                frames_under_rim: 6,
                drop_delta: 0.132,
                rim_anchor_x: 0.52,
                tags: vec![],
                manual_override: false,
                needs_review: false,
            },
            HighlightClip {
                id: "clip_06".to_string(),
                session_id: "sess_night_run_01".to_string(),
                index: 6,
                title: "Goal #06 · Logo Deep Three".to_string(),
                source_file_name: "DJI_0106.MP4".to_string(),
                source_timestamp_sec: 2410.4,
                duration_sec: 7.0,
                lead_sec: 4.5,
                trail_sec: 2.5,
                verdict: ClipVerdict::Keep,
                player_id: Some("pl_2".to_string()),
                confidence: 0.97,
                frames_under_rim: 7,
                drop_delta: 0.154,
                rim_anchor_x: 0.52,
                tags: vec!["Deep 3".to_string()],
                manual_override: false,
                needs_review: false,
            },
        ],
        rim_mark_set: RimMarkSet::default(),
        review_state: ReviewState::default(),
    };
    recompute_session_metrics(&mut first);

    let mut second = SessionDetail {
        summary: SessionSummary {
            id: "sess_weekend_3v3".to_string(),
            name: "Weekend Half-Court 3v3".to_string(),
            created_at: "2026-12-27 16:15".to_string(),
            source_video_count: 1,
            total_duration_sec: 1320.0,
            camera_mode: CameraMode::Dynamic,
            rotated_180: true,
            merged_chapters: false,
            goal_count: 0,
            pending_count: 0,
            excluded_count: 0,
            player_count: 0,
            needs_review_count: 0,
            source_paths: vec!["IMG_4821.MOV".to_string()],
        },
        players: vec![PlayerGroup {
            id: "pl_w1".to_string(),
            name: "Me".to_string(),
            slot_number: 1,
            accent_color: "#FF8A2B".to_string(),
            clip_count: 0,
            manual_override: true,
            needs_review_count: 0,
        }],
        clips: vec![HighlightClip {
            id: "clip_w1".to_string(),
            session_id: "sess_weekend_3v3".to_string(),
            index: 1,
            title: "Goal #01 · Step-back Swish".to_string(),
            source_file_name: "IMG_4821.MOV".to_string(),
            source_timestamp_sec: 96.3,
            duration_sec: 6.5,
            lead_sec: 4.0,
            trail_sec: 2.5,
            verdict: ClipVerdict::Keep,
            player_id: Some("pl_w1".to_string()),
            confidence: 0.95,
            frames_under_rim: 6,
            drop_delta: 0.139,
            rim_anchor_x: 0.49,
            tags: vec!["Step-back".to_string()],
            manual_override: true,
            needs_review: false,
        }],
        rim_mark_set: RimMarkSet::default(),
        review_state: ReviewState::default(),
    };
    recompute_session_metrics(&mut second);

    vec![first, second]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ipc::RimBox;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn unique_temp_store_path(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        std::env::temp_dir()
            .join(format!("cliphoop_store_{tag}_{}_{nanos}", std::process::id()))
            .join("cliphoop_store.json")
    }

    #[test]
    fn json_storage_persists_sessions_rim_marks_groups_review_and_settings_across_restart() {
        let path = unique_temp_store_path("roundtrip");
        let engine = StorageEngine::open(path.clone());

        let mut store = engine.load_or_default();
        assert_eq!(store.sessions.len(), 2);

        store.settings.detection_mode = DetectionMode::Loose;
        store.settings.lead_sec = 5.5;
        store.sessions[0].summary.name = "Persisted East Court".to_string();
        store.sessions[0].rim_mark_set.boxes = vec![
            RimBox {
                x: 0.44,
                y: 0.22,
                width: 0.12,
                height: 0.11,
                frame_index: 0,
            },
            RimBox {
                x: 0.45,
                y: 0.22,
                width: 0.12,
                height: 0.11,
                frame_index: 4,
            },
            RimBox {
                x: 0.44,
                y: 0.23,
                width: 0.12,
                height: 0.11,
                frame_index: 9,
            },
        ];
        store.sessions[0].rim_mark_set.tier = "usable".to_string();
        store.sessions[0].review_state.last_clip_id = Some("clip_03".to_string());
        store.sessions[0].clips[1].verdict = ClipVerdict::Excluded;
        recompute_session_metrics(&mut store.sessions[0]);

        engine.save(&store).expect("save store atomically");

        // Simulate app restart with a brand new StorageEngine pointing at the same file
        let reloaded = StorageEngine::open(path.clone()).load_or_default();
        assert_eq!(reloaded.settings.detection_mode, DetectionMode::Loose);
        assert!((reloaded.settings.lead_sec - 5.5).abs() < 0.01);
        assert_eq!(reloaded.sessions[0].summary.name, "Persisted East Court");
        assert_eq!(reloaded.sessions[0].rim_mark_set.boxes.len(), 3);
        assert_eq!(reloaded.sessions[0].rim_mark_set.tier, "usable");
        assert_eq!(
            reloaded.sessions[0].review_state.last_clip_id.as_deref(),
            Some("clip_03")
        );
        assert_eq!(reloaded.sessions[0].summary.excluded_count, 1);

        let _ = fs::remove_dir_all(path.parent().expect("parent dir"));
    }

    #[test]
    fn shooter_grouping_preserves_manual_override_assignments() {
        let mut sessions = seed_default_sessions();
        let session = &mut sessions[0];
        // Manually assign clip_03 to pl_3 and mark manual_override
        let target_clip = session
            .clips
            .iter_mut()
            .find(|c| c.id == "clip_03")
            .expect("clip_03");
        target_clip.player_id = Some("pl_3".to_string());
        target_clip.manual_override = true;
        target_clip.needs_review = false;

        run_shooter_grouping_preserving_overrides(session);

        let after = session
            .clips
            .iter()
            .find(|c| c.id == "clip_03")
            .expect("clip_03 after grouping");
        assert_eq!(after.player_id.as_deref(), Some("pl_3"));
        assert!(after.manual_override);
        assert!(!after.needs_review);
    }
}
