import { useCallback, useEffect, useRef, useState } from 'react';
import type {
  AnalysisProgressEvent,
  AppRuntimeInfo,
  AspectRatio,
  CameraMode,
  ClipVerdict,
  DesktopExportOutcome,
  DetectionMode,
  ExportMode,
  ExportProgressEvent,
  ExportResult,
  IpcClient,
  RimBox,
  SessionDetail,
  SessionSummary,
  VideoSourceMeta,
} from '../bridge/types';
import { buildExportPlan } from '../state/exportPlanner';
import {
  reorderSources,
  updateSourceRange,
} from '../state/importWizardMachine';
import { ReviewUndoStack } from '../state/reviewUndoStack';

export interface AppSettings {
  detectionMode: DetectionMode;
  cameraMode: CameraMode;
  leadSec: number;
  trailSec: number;
}

export interface ImportDraft {
  sessionName: string;
  sources: VideoSourceMeta[];
  mergeAsSameGame: boolean;
  rotate180: boolean;
  cameraMode: CameraMode;
  manualRimEnabled: boolean;
  manualRimBoxes: RimBox[];
}

export interface ToastMessage {
  id: number;
  text: string;
  undoClipId?: string;
}

const DEFAULT_SETTINGS: AppSettings = {
  detectionMode: 'balanced',
  cameraMode: 'fixed',
  leadSec: 4.0,
  trailSec: 2.5,
};

export function useClipHoopStore(client: IpcClient) {
  const [runtimeInfo, setRuntimeInfo] = useState<AppRuntimeInfo | null>(null);
  const [sessions, setSessions] = useState<SessionSummary[]>([]);
  const [activeSessionId, setActiveSessionId] = useState<string | null>(null);
  const [activeSession, setActiveSession] = useState<SessionDetail | null>(null);
  const [settings, setSettingsState] = useState<AppSettings>(DEFAULT_SETTINGS);
  const [importDraft, setImportDraft] = useState<ImportDraft>({
    sessionName: '',
    sources: [],
    mergeAsSameGame: true,
    rotate180: false,
    cameraMode: 'fixed',
    manualRimEnabled: false,
    manualRimBoxes: [],
  });

  const [analysisProgress, setAnalysisProgress] =
    useState<AnalysisProgressEvent | null>(null);
  const [analysisLogs, setAnalysisLogs] = useState<string[]>([]);
  const [analysisPaused, setAnalysisPaused] = useState(false);

  const [groupingProgress, setGroupingProgress] = useState<number | null>(null);

  const [exportProgress, setExportProgress] =
    useState<ExportProgressEvent | null>(null);
  const [activeExportJobId, setActiveExportJobId] = useState<string | null>(null);
  const [lastExportResult, setLastExportResult] = useState<ExportResult | null>(
    null
  );
  const [lastExportOutcomes, setLastExportOutcomes] = useState<
    DesktopExportOutcome[]
  >([]);
  const [toast, setToast] = useState<ToastMessage | null>(null);

  const undoStackRef = useRef(new ReviewUndoStack(50));
  const [undoVersion, setUndoVersion] = useState(0);

  const syncUndoState = useCallback(() => {
    setUndoVersion((v) => v + 1);
  }, []);

  const pushToast = useCallback((text: string, undoClipId?: string) => {
    setToast({ id: Date.now(), text, undoClipId });
  }, []);

  const dismissToast = useCallback(() => setToast(null), []);

  const setSettings = useCallback(
    (updater: AppSettings | ((prev: AppSettings) => AppSettings)) => {
      setSettingsState((prev) => {
        const next = typeof updater === 'function' ? updater(prev) : updater;
        void client.savePersistedSettings({
          locale: null,
          detectionMode: next.detectionMode,
          cameraMode: next.cameraMode,
          leadSec: next.leadSec,
          trailSec: next.trailSec,
          defaultExportDir: null,
        });
        return next;
      });
    },
    [client]
  );

  const loadSessionDetail = useCallback(
    async (sessionId: string) => {
      const detail = await client.getSessionDetail(sessionId);
      setActiveSessionId(sessionId);
      setActiveSession(detail);
      undoStackRef.current.clear();
      syncUndoState();
      return detail;
    },
    [client, syncUndoState]
  );

  const refreshSessions = useCallback(
    async (selectId?: string) => {
      const list = await client.listSessions();
      setSessions(list);
      const targetId = selectId ?? activeSessionId ?? list[0]?.id ?? null;
      if (targetId && list.some((s) => s.id === targetId)) {
        await loadSessionDetail(targetId);
      } else if (list[0]) {
        await loadSessionDetail(list[0].id);
      } else {
        setActiveSessionId(null);
        setActiveSession(null);
      }
      return list;
    },
    [activeSessionId, client, loadSessionDetail]
  );

  useEffect(() => {
    let mounted = true;
    let unlistenAnalysis: (() => void) | undefined;
    let unlistenExport: (() => void) | undefined;

    void (async () => {
      const [info, list, persistedSettings] = await Promise.all([
        client.getRuntimeInfo(),
        client.listSessions(),
        client.loadPersistedSettings().catch(() => null),
      ]);
      if (!mounted) return;
      setRuntimeInfo(info);
      setSessions(list);
      if (persistedSettings) {
        setSettingsState({
          detectionMode:
            persistedSettings.detectionMode === 'strict' ? 'strict' : 'balanced',
          cameraMode: persistedSettings.cameraMode,
          leadSec: persistedSettings.leadSec,
          trailSec: persistedSettings.trailSec,
        });
      }
      if (list[0]) {
        const detail = await client.getSessionDetail(list[0].id);
        if (!mounted) return;
        setActiveSessionId(list[0].id);
        setActiveSession(detail);
      }

      unlistenAnalysis = await client.onAnalysisProgress((evt) => {
        if (!mounted) return;
        setAnalysisProgress(evt);
        setAnalysisLogs((prev) => [...prev.slice(-24), evt.logLine]);
        if (evt.stage === 'done') {
          setAnalysisPaused(false);
          void client.listSessions().then((updated) => {
            if (!mounted) return;
            setSessions(updated);
            void client.getSessionDetail(evt.sessionId).then((detail) => {
              if (!mounted) return;
              setActiveSessionId(evt.sessionId);
              setActiveSession(detail);
            });
          });
        }
      });

      unlistenExport = await client.onExportProgress((evt) => {
        if (!mounted) return;
        setExportProgress(evt);
      });
    })();

    return () => {
      mounted = false;
      unlistenAnalysis?.();
      unlistenExport?.();
    };
  }, [client]);

  const pickSources = useCallback(async () => {
    const picked = await client.pickVideoFiles();
    if (picked.length === 0) return [];
    const normalized = picked.map((src) => {
      const safeDuration =
        Number.isFinite(src.durationSec) && src.durationSec > 0
          ? src.durationSec
          : 60;
      return {
        ...src,
        durationSec: safeDuration,
        rangeStartSec: 0,
        rangeEndSec: safeDuration,
      };
    });
    setImportDraft((prev) => ({
      ...prev,
      sources: [...prev.sources, ...normalized],
      mergeAsSameGame:
        prev.sources.length + normalized.length > 1
          ? true
          : prev.mergeAsSameGame,
    }));
    return normalized;
  }, [client]);

  const removeSource = useCallback((sourceId: string) => {
    setImportDraft((prev) => ({
      ...prev,
      sources: prev.sources.filter((s) => s.id !== sourceId),
    }));
  }, []);

  const moveSource = useCallback((fromIndex: number, toIndex: number) => {
    setImportDraft((prev) => ({
      ...prev,
      sources: reorderSources(prev.sources, fromIndex, toIndex),
    }));
  }, []);

  const setSourceTimeRange = useCallback(
    (sourceId: string, startSec: number, endSec: number) => {
      setImportDraft((prev) => ({
        ...prev,
        sources: updateSourceRange(prev.sources, sourceId, startSec, endSec),
      }));
    },
    []
  );

  const startAnalysis = useCallback(async () => {
    let sources = importDraft.sources;
    if (sources.length === 0) {
      sources = await client.pickVideoFiles();
      setImportDraft((prev) => ({ ...prev, sources }));
    }
    setAnalysisLogs([]);
    setAnalysisPaused(false);
    const handle = await client.startAnalysis({
      sessionName: importDraft.sessionName || undefined,
      sources,
      mergeAsSameGame: importDraft.mergeAsSameGame,
      rotate180: importDraft.rotate180,
      cameraMode: importDraft.cameraMode,
      detectionMode: settings.detectionMode,
      manualRimBoxes: importDraft.manualRimEnabled
        ? importDraft.manualRimBoxes
        : [],
      leadSec: settings.leadSec,
      trailSec: settings.trailSec,
    });
    const list = await client.listSessions();
    setSessions(list);
    await loadSessionDetail(handle.sessionId);
    return handle;
  }, [client, importDraft, loadSessionDetail, settings]);

  const togglePauseAnalysis = useCallback(async () => {
    if (analysisPaused) {
      await client.resumeAnalysis();
      setAnalysisPaused(false);
    } else {
      await client.pauseAnalysis();
      setAnalysisPaused(true);
    }
  }, [analysisPaused, client]);

  const stopAnalysis = useCallback(async () => {
    await client.stopAnalysis();
    setAnalysisPaused(false);
  }, [client]);

  const renameSession = useCallback(
    async (sessionId: string, newName: string) => {
      const updated = await client.renameSession(sessionId, newName);
      setSessions((prev) =>
        prev.map((s) => (s.id === updated.id ? updated : s))
      );
      if (activeSession?.summary.id === updated.id) {
        setActiveSession((prev) =>
          prev ? { ...prev, summary: updated } : prev
        );
      }
      return updated;
    },
    [activeSession?.summary.id, client]
  );

  const deleteSession = useCallback(
    async (sessionId: string) => {
      const remaining = await client.deleteSession(sessionId);
      setSessions(remaining);
      if (activeSessionId === sessionId) {
        if (remaining[0]) {
          await loadSessionDetail(remaining[0].id);
        } else {
          setActiveSessionId(null);
          setActiveSession(null);
        }
      }
      return remaining;
    },
    [activeSessionId, client, loadSessionDetail]
  );

  const reanalyzeSession = useCallback(
    async (sessionId: string, reuseRimMarks = true) => {
      const updated = await client.reanalyzeSession(sessionId, reuseRimMarks);
      setActiveSession(updated);
      setSessions((prev) =>
        prev.map((s) => (s.id === updated.summary.id ? updated.summary : s))
      );
      return updated;
    },
    [client]
  );

  const updateClipVerdict = useCallback(
    async (clipId: string, verdict: ClipVerdict, recordUndo = true) => {
      if (!activeSessionId) return null;
      const beforeClip = activeSession?.clips.find((c) => c.id === clipId);
      const updated = await client.updateClipVerdict(
        activeSessionId,
        clipId,
        verdict
      );
      if (recordUndo && beforeClip && beforeClip.verdict !== verdict) {
        undoStackRef.current.push({
          kind: 'verdict',
          clipId,
          before: beforeClip.verdict,
          after: verdict,
        });
        syncUndoState();
      }
      setActiveSession(updated);
      setSessions((prev) =>
        prev.map((s) => (s.id === updated.summary.id ? updated.summary : s))
      );
      return updated;
    },
    [activeSession?.clips, activeSessionId, client, syncUndoState]
  );

  const assignClipPlayer = useCallback(
    async (clipId: string, playerId: string | null, recordUndo = true) => {
      if (!activeSessionId) return null;
      const beforeClip = activeSession?.clips.find((c) => c.id === clipId);
      const updated = await client.assignClipPlayer(
        activeSessionId,
        clipId,
        playerId
      );
      if (recordUndo && beforeClip && beforeClip.playerId !== playerId) {
        undoStackRef.current.push({
          kind: 'player',
          clipId,
          beforePlayerId: beforeClip.playerId,
          afterPlayerId: playerId,
        });
        syncUndoState();
      }
      setActiveSession(updated);
      setSessions((prev) =>
        prev.map((s) => (s.id === updated.summary.id ? updated.summary : s))
      );
      return updated;
    },
    [activeSession?.clips, activeSessionId, client, syncUndoState]
  );

  const createPlayer = useCallback(
    async (name: string, assignClipId?: string | null) => {
      if (!activeSessionId) return null;
      const updated = await client.createPlayerGroup(
        activeSessionId,
        name,
        assignClipId
      );
      setActiveSession(updated);
      setSessions((prev) =>
        prev.map((s) => (s.id === updated.summary.id ? updated.summary : s))
      );
      return updated;
    },
    [activeSessionId, client]
  );

  const renamePlayer = useCallback(
    async (playerId: string, newName: string) => {
      if (!activeSessionId) return null;
      const updated = await client.renamePlayerGroup(
        activeSessionId,
        playerId,
        newName
      );
      setActiveSession(updated);
      setSessions((prev) =>
        prev.map((s) => (s.id === updated.summary.id ? updated.summary : s))
      );
      return updated;
    },
    [activeSessionId, client]
  );

  const mergePlayers = useCallback(
    async (sourcePlayerId: string, targetPlayerId: string) => {
      if (!activeSessionId) return null;
      const updated = await client.mergePlayerGroups(
        activeSessionId,
        sourcePlayerId,
        targetPlayerId
      );
      setActiveSession(updated);
      setSessions((prev) =>
        prev.map((s) => (s.id === updated.summary.id ? updated.summary : s))
      );
      return updated;
    },
    [activeSessionId, client]
  );

  const runShooterGrouping = useCallback(async () => {
    if (!activeSessionId) return null;
    setGroupingProgress(20);
    await new Promise((resolve) => setTimeout(resolve, 60));
    setGroupingProgress(68);
    const updated = await client.runShooterGrouping(activeSessionId);
    setGroupingProgress(100);
    setActiveSession(updated);
    setSessions((prev) =>
      prev.map((s) => (s.id === updated.summary.id ? updated.summary : s))
    );
    setTimeout(() => setGroupingProgress(null), 600);
    return updated;
  }, [activeSessionId, client]);

  const retrimClip = useCallback(
    async (
      clipId: string,
      leadSec: number,
      trailSec: number,
      recordUndo = true
    ) => {
      if (!activeSessionId) return null;
      const beforeClip = activeSession?.clips.find((c) => c.id === clipId);
      const updated = await client.retrimClip(
        activeSessionId,
        clipId,
        leadSec,
        trailSec
      );
      if (
        recordUndo &&
        beforeClip &&
        (beforeClip.leadSec !== leadSec || beforeClip.trailSec !== trailSec)
      ) {
        undoStackRef.current.push({
          kind: 'retrim',
          clipId,
          beforeLeadSec: beforeClip.leadSec,
          beforeTrailSec: beforeClip.trailSec,
          afterLeadSec: leadSec,
          afterTrailSec: trailSec,
        });
        syncUndoState();
      }
      setActiveSession(updated);
      return updated;
    },
    [activeSession?.clips, activeSessionId, client, syncUndoState]
  );

  const undoReviewAction = useCallback(async () => {
    const entry = undoStackRef.current.undo();
    syncUndoState();
    if (!entry) return false;
    if (entry.kind === 'verdict') {
      await updateClipVerdict(entry.clipId, entry.before, false);
    } else if (entry.kind === 'player') {
      await assignClipPlayer(entry.clipId, entry.beforePlayerId, false);
    } else {
      await retrimClip(
        entry.clipId,
        entry.beforeLeadSec,
        entry.beforeTrailSec,
        false
      );
    }
    return true;
  }, [assignClipPlayer, retrimClip, syncUndoState, updateClipVerdict]);

  const redoReviewAction = useCallback(async () => {
    const entry = undoStackRef.current.redo();
    syncUndoState();
    if (!entry) return false;
    if (entry.kind === 'verdict') {
      await updateClipVerdict(entry.clipId, entry.after, false);
    } else if (entry.kind === 'player') {
      await assignClipPlayer(entry.clipId, entry.afterPlayerId, false);
    } else {
      await retrimClip(
        entry.clipId,
        entry.afterLeadSec,
        entry.afterTrailSec,
        false
      );
    }
    return true;
  }, [assignClipPlayer, retrimClip, syncUndoState, updateClipVerdict]);

  const runExport = useCallback(
    async (mode: ExportMode, aspectRatio: AspectRatio, playerId?: string) => {
      if (!activeSession) return null;
      setLastExportResult(null);
      setLastExportOutcomes([]);

      const plan = buildExportPlan(activeSession, mode, aspectRatio, {
        playerId: playerId ?? null,
      });
      if (plan.jobs.length === 0) {
        return {
          exportedCount: 0,
          outputPath: '',
          mode,
          aspectRatio,
        };
      }

      const outcomes: DesktopExportOutcome[] = [];
      for (let i = 0; i < plan.jobs.length; i += 1) {
        const job = plan.jobs[i];
        setActiveExportJobId(job.jobId);
        setExportProgress({
          sessionId: activeSession.summary.id,
          currentIndex: i + 1,
          totalFiles: plan.jobs.length,
          currentFileName: job.outputPath.split(/[\\/]/).pop() || 'export.mp4',
          progressPct: Math.round(((i + 0.5) / plan.jobs.length) * 100),
          done: false,
          outputPath: job.outputPath,
        });
        const outcome = await client.exportDesktopVideo(job);
        outcomes.push(outcome);
        if (outcome.cancelled) break;
      }

      setActiveExportJobId(null);
      setLastExportOutcomes(outcomes);
      const completed = outcomes.filter((o) => !o.cancelled);
      const summaryResult: ExportResult = {
        exportedCount: completed.length,
        outputPath: completed[0]?.outputPath ?? plan.jobs[0].outputPath,
        mode,
        aspectRatio,
      };
      setLastExportResult(summaryResult);
      return summaryResult;
    },
    [activeSession, client]
  );

  const cancelExport = useCallback(async () => {
    if (!activeExportJobId) return false;
    const cancelled = await client.cancelDesktopExport(activeExportJobId);
    setActiveExportJobId(null);
    return cancelled;
  }, [activeExportJobId, client]);

  const saveMobileClip = useCallback(
    async (clipId: string) => client.saveClipToGallery(clipId),
    [client]
  );

  const shareMobileClip = useCallback(
    async (clipId: string) => client.shareClip(clipId),
    [client]
  );

  // Reference undoVersion so React re-renders canUndo/canRedo cleanly
  void undoVersion;

  return {
    client,
    runtimeInfo,
    sessions,
    activeSessionId,
    activeSession,
    settings,
    setSettings,
    importDraft,
    setImportDraft,
    analysisProgress,
    analysisLogs,
    analysisPaused,
    groupingProgress,
    exportProgress,
    activeExportJobId,
    lastExportResult,
    lastExportOutcomes,
    toast,
    pushToast,
    dismissToast,
    canUndo: undoStackRef.current.canUndo,
    canRedo: undoStackRef.current.canRedo,
    loadSessionDetail,
    refreshSessions,
    pickSources,
    removeSource,
    moveSource,
    setSourceTimeRange,
    startAnalysis,
    togglePauseAnalysis,
    stopAnalysis,
    renameSession,
    deleteSession,
    reanalyzeSession,
    updateClipVerdict,
    assignClipPlayer,
    createPlayer,
    renamePlayer,
    mergePlayers,
    runShooterGrouping,
    retrimClip,
    undoReviewAction,
    redoReviewAction,
    runExport,
    cancelExport,
    saveMobileClip,
    shareMobileClip,
  };
}
