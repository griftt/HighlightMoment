use std::path::PathBuf;
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Mutex,
};

use crate::ipc::SessionDetail;
#[cfg(not(target_os = "android"))]
use crate::media::{exporter::ExportCancelRegistry, stream::FrameStreamManager};
use crate::storage::{
    recompute_session_metrics, PersistedSettings, PersistedStore, StorageEngine,
    STORE_SCHEMA_VERSION,
};

#[derive(Debug, Default)]
pub struct AnalysisControl {
    pub paused: AtomicBool,
    pub stopped: AtomicBool,
}

pub struct AppState {
    pub sessions: Mutex<Vec<SessionDetail>>,
    pub settings: Mutex<PersistedSettings>,
    pub storage: StorageEngine,
    pub active_job: Mutex<Option<Arc<AnalysisControl>>>,
    #[cfg(not(target_os = "android"))]
    pub stream_manager: Arc<FrameStreamManager>,
    #[cfg(not(target_os = "android"))]
    pub export_cancels: Arc<ExportCancelRegistry>,
}

impl Default for AppState {
    fn default() -> Self {
        Self::new()
    }
}

impl AppState {
    pub fn new() -> Self {
        Self::from_storage(StorageEngine::in_memory())
    }

    pub fn with_storage_path(path: PathBuf) -> Self {
        Self::from_storage(StorageEngine::open(path))
    }

    pub fn from_storage(storage: StorageEngine) -> Self {
        let initial = storage.load_or_default();
        Self {
            sessions: Mutex::new(initial.sessions),
            settings: Mutex::new(initial.settings),
            storage,
            active_job: Mutex::new(None),
            #[cfg(not(target_os = "android"))]
            stream_manager: Arc::new(FrameStreamManager::new()),
            #[cfg(not(target_os = "android"))]
            export_cancels: Arc::new(ExportCancelRegistry::new()),
        }
    }

    pub fn recompute_summary(detail: &mut SessionDetail) {
        recompute_session_metrics(detail);
    }

    pub fn persist_snapshot(&self) {
        let sessions = self
            .sessions
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default();
        let settings = self
            .settings
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default();
        let _ = self.storage.save(&PersistedStore {
            schema_version: STORE_SCHEMA_VERSION,
            sessions,
            settings,
        });
    }

    pub fn set_active_job(&self, control: Arc<AnalysisControl>) {
        if let Ok(mut guard) = self.active_job.lock() {
            if let Some(prev) = guard.take() {
                prev.stopped.store(true, Ordering::SeqCst);
            }
            *guard = Some(control);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn seed_sessions_recompute_counts_accurately() {
        let state = AppState::new();
        let sessions = state.sessions.lock().expect("lock sessions");
        assert_eq!(sessions.len(), 2);
        assert_eq!(sessions[0].summary.goal_count, 6);
        assert_eq!(sessions[0].summary.pending_count, 2);
        assert_eq!(sessions[0].summary.player_count, 3);
    }
}
