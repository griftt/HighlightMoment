import type {
  AnalysisJobHandle,
  AnalysisProgressEvent,
  AnalysisStage,
  AppRuntimeInfo,
  ClipVerdict,
  ExportProgressEvent,
  ExportRequest,
  ExportResult,
  IpcClient,
  MobileActionResult,
  SessionDetail,
  SessionSummary,
  StartAnalysisRequest,
  UnlistenFn,
  VideoSourceMeta,
} from './types';

function clone<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}

function recomputeSummary(detail: SessionDetail): SessionDetail {
  let goalCount = 0;
  let pendingCount = 0;
  let excludedCount = 0;
  let needsReviewCount = 0;

  for (const clip of detail.clips) {
    if (clip.verdict === 'keep') {
      goalCount += 1;
    } else if (clip.verdict === 'pending') {
      goalCount += 1;
      pendingCount += 1;
    } else {
      excludedCount += 1;
    }
    if (clip.verdict !== 'excluded' && (clip.needsReview || !clip.playerId)) {
      needsReviewCount += 1;
    }
  }

  for (const player of detail.players) {
    player.clipCount = detail.clips.filter(
      (c) => c.verdict !== 'excluded' && c.playerId === player.id
    ).length;
    player.needsReviewCount = detail.clips.filter(
      (c) =>
        c.verdict !== 'excluded' &&
        c.playerId === player.id &&
        Boolean(c.needsReview)
    ).length;
  }

  detail.summary.goalCount = goalCount;
  detail.summary.pendingCount = pendingCount;
  detail.summary.excludedCount = excludedCount;
  detail.summary.playerCount = detail.players.length;
  detail.summary.needsReviewCount = needsReviewCount;
  return detail;
}

function createSeedSessions(): SessionDetail[] {
  const first: SessionDetail = {
    summary: {
      id: 'sess_night_run_01',
      name: 'Night Run · East Court 5v5',
      createdAt: '2026-12-29 20:40',
      sourceVideoCount: 3,
      totalDurationSec: 2840,
      cameraMode: 'fixed',
      rotated180: false,
      mergedChapters: true,
      goalCount: 0,
      pendingCount: 0,
      excludedCount: 0,
      playerCount: 0,
    },
    players: [
      {
        id: 'pl_1',
        name: '#7 Kai',
        slotNumber: 1,
        accentColor: '#FF8A2B',
        clipCount: 0,
      },
      {
        id: 'pl_2',
        name: '#23 Marcus',
        slotNumber: 2,
        accentColor: '#38BDF8',
        clipCount: 0,
      },
      {
        id: 'pl_3',
        name: '#11 Lin',
        slotNumber: 3,
        accentColor: '#34D399',
        clipCount: 0,
      },
    ],
    clips: [
      {
        id: 'clip_01',
        sessionId: 'sess_night_run_01',
        index: 1,
        title: 'Goal #01 · Corner Catch & Shoot',
        sourceFileName: 'DJI_0104.MP4',
        sourceTimestampSec: 142.4,
        durationSec: 6.5,
        leadSec: 4.0,
        trailSec: 2.5,
        verdict: 'keep',
        playerId: 'pl_1',
        confidence: 0.96,
        framesUnderRim: 7,
        dropDelta: 0.142,
        rimAnchorX: 0.52,
        tags: ['3PT'],
      },
      {
        id: 'clip_02',
        sessionId: 'sess_night_run_01',
        index: 2,
        title: 'Goal #02 · Euro-step Layup',
        sourceFileName: 'DJI_0104.MP4',
        sourceTimestampSec: 388.2,
        durationSec: 6.0,
        leadSec: 3.5,
        trailSec: 2.5,
        verdict: 'pending',
        playerId: 'pl_2',
        confidence: 0.89,
        framesUnderRim: 5,
        dropDelta: 0.118,
        rimAnchorX: 0.52,
        tags: ['And-1'],
        manualOverride: false,
        needsReview: true,
      },
      {
        id: 'clip_03',
        sessionId: 'sess_night_run_01',
        index: 3,
        title: 'Goal #03 · Pull-up Midrange',
        sourceFileName: 'DJI_0105.MP4',
        sourceTimestampSec: 724.8,
        durationSec: 6.5,
        leadSec: 4.0,
        trailSec: 2.5,
        verdict: 'pending',
        playerId: null,
        confidence: 0.84,
        framesUnderRim: 4,
        dropDelta: 0.095,
        rimAnchorX: 0.52,
        tags: [],
        manualOverride: false,
        needsReview: true,
      },
      {
        id: 'clip_04',
        sessionId: 'sess_night_run_01',
        index: 4,
        title: 'Goal #04 · Fast Break Finish',
        sourceFileName: 'DJI_0106.MP4',
        sourceTimestampSec: 1621.5,
        durationSec: 7.0,
        leadSec: 4.0,
        trailSec: 3.0,
        verdict: 'keep',
        playerId: 'pl_3',
        confidence: 0.98,
        framesUnderRim: 8,
        dropDelta: 0.167,
        rimAnchorX: 0.52,
        tags: ['Clutch'],
        manualOverride: false,
        needsReview: false,
      },
      {
        id: 'clip_05',
        sessionId: 'sess_night_run_01',
        index: 5,
        title: 'Goal #05 · Baseline Reverse',
        sourceFileName: 'DJI_0106.MP4',
        sourceTimestampSec: 1945.0,
        durationSec: 6.5,
        leadSec: 4.0,
        trailSec: 2.5,
        verdict: 'keep',
        playerId: 'pl_1',
        confidence: 0.93,
        framesUnderRim: 6,
        dropDelta: 0.132,
        rimAnchorX: 0.52,
        tags: [],
        manualOverride: false,
        needsReview: false,
      },
      {
        id: 'clip_06',
        sessionId: 'sess_night_run_01',
        index: 6,
        title: 'Goal #06 · Logo Deep Three',
        sourceFileName: 'DJI_0106.MP4',
        sourceTimestampSec: 2410.4,
        durationSec: 7.0,
        leadSec: 4.5,
        trailSec: 2.5,
        verdict: 'keep',
        playerId: 'pl_2',
        confidence: 0.97,
        framesUnderRim: 7,
        dropDelta: 0.154,
        rimAnchorX: 0.52,
        tags: ['Deep 3'],
        manualOverride: false,
        needsReview: false,
      },
    ],
  };

  const second: SessionDetail = {
    summary: {
      id: 'sess_weekend_3v3',
      name: 'Weekend Half-Court 3v3',
      createdAt: '2026-12-27 16:15',
      sourceVideoCount: 1,
      totalDurationSec: 1320,
      cameraMode: 'dynamic',
      rotated180: true,
      mergedChapters: false,
      goalCount: 0,
      pendingCount: 0,
      excludedCount: 0,
      playerCount: 0,
    },
    players: [
      {
        id: 'pl_w1',
        name: 'Me',
        slotNumber: 1,
        accentColor: '#FF8A2B',
        clipCount: 0,
      },
      {
        id: 'pl_w2',
        name: '#5 Leo',
        slotNumber: 2,
        accentColor: '#A78BFA',
        clipCount: 0,
      },
    ],
    clips: [
      {
        id: 'clip_w1',
        sessionId: 'sess_weekend_3v3',
        index: 1,
        title: 'Goal #01 · Step-back Swish',
        sourceFileName: 'IMG_4821.MOV',
        sourceTimestampSec: 96.3,
        durationSec: 6.5,
        leadSec: 4.0,
        trailSec: 2.5,
        verdict: 'keep',
        playerId: 'pl_w1',
        confidence: 0.95,
        framesUnderRim: 6,
        dropDelta: 0.139,
        rimAnchorX: 0.49,
        tags: ['Step-back'],
      },
      {
        id: 'clip_w2',
        sessionId: 'sess_weekend_3v3',
        index: 2,
        title: 'Goal #02 · Floater Over Paint',
        sourceFileName: 'IMG_4821.MOV',
        sourceTimestampSec: 412.0,
        durationSec: 6.0,
        leadSec: 3.5,
        trailSec: 2.5,
        verdict: 'pending',
        playerId: 'pl_w2',
        confidence: 0.91,
        framesUnderRim: 5,
        dropDelta: 0.121,
        rimAnchorX: 0.49,
        tags: [],
      },
    ],
  };

  return [recomputeSummary(first), recomputeSummary(second)];
}

export interface MockAdapterOptions {
  tickIntervalMs?: number;
  emptySessions?: boolean;
}

export function createMockIpcAdapter(options: MockAdapterOptions = {}): IpcClient {
  const tickIntervalMs = options.tickIntervalMs ?? 380;
  const startEmpty =
    options.emptySessions ??
    (typeof window !== 'undefined' &&
      new URLSearchParams(window.location.search).get('empty') === '1');
  const sessions = startEmpty ? [] : createSeedSessions();
  const analysisListeners = new Set<(event: AnalysisProgressEvent) => void>();
  const exportListeners = new Set<(event: ExportProgressEvent) => void>();

  let paused = false;
  let stopped = false;
  let activeTimer: ReturnType<typeof setInterval> | null = null;
  let samplePickCounter = 0;

  const activeMockStreams = new Map<
    string,
    {
      timer: ReturnType<typeof setInterval>;
      paused: boolean;
      rate: number;
      seq: number;
      timestampSec: number;
    }
  >();
  const cancelledExports = new Set<string>();

  function emitAnalysis(event: AnalysisProgressEvent) {
    for (const listener of analysisListeners) {
      listener(clone(event));
    }
  }

  function emitExport(event: ExportProgressEvent) {
    for (const listener of exportListeners) {
      listener(clone(event));
    }
  }

  function clearTimer() {
    if (activeTimer !== null) {
      clearInterval(activeTimer);
      activeTimer = null;
    }
  }

  function findSession(sessionId: string): SessionDetail {
    const found = sessions.find((s) => s.summary.id === sessionId);
    if (!found) {
      throw new Error(`Session not found: ${sessionId}`);
    }
    return found;
  }

  return {
    mode: 'mock',
    platform: 'web-mock',

    async getRuntimeInfo(): Promise<AppRuntimeInfo> {
      return {
        appName: 'ClipHoop',
        appVersion: '0.1.0',
        platform: 'web-preview',
        arch: 'universal',
        freeBetaV1: true,
        coreWired: false,
        resources: {
          modelsBundled: true,
          ffmpegBundled: true,
          offlineOnly: true,
          resourceDir: 'bundled://resources',
        },
      };
    },

    async listSessions(): Promise<SessionSummary[]> {
      return sessions.map((s) => clone(s.summary));
    },

    async getSessionDetail(sessionId: string): Promise<SessionDetail> {
      return clone(findSession(sessionId));
    },

    async renameSession(sessionId: string, newName: string): Promise<SessionSummary> {
      const trimmed = newName.trim();
      if (!trimmed) {
        throw new Error('Session name cannot be empty');
      }
      const target = findSession(sessionId);
      target.summary.name = trimmed;
      return clone(target.summary);
    },

    async pickVideoFiles(): Promise<VideoSourceMeta[]> {
      samplePickCounter += 1;
      const base = 100 + samplePickCounter * 10;
      return [
        {
          id: `mock_src_${base}_1`,
          path: `/Videos/CourtRun/DJI_0${base}.MP4`,
          fileName: `DJI_0${base}.MP4`,
          durationSec: 742,
          width: 1920,
          height: 1080,
          fps: 60,
          rangeStartSec: 0,
          rangeEndSec: 742,
          isChapterSeries: true,
        },
        {
          id: `mock_src_${base}_2`,
          path: `/Videos/CourtRun/DJI_0${base + 1}.MP4`,
          fileName: `DJI_0${base + 1}.MP4`,
          durationSec: 695,
          width: 1920,
          height: 1080,
          fps: 60,
          rangeStartSec: 0,
          rangeEndSec: 695,
          isChapterSeries: true,
        },
      ];
    },

    async probeVideoSources(paths: string[]): Promise<VideoSourceMeta[]> {
      return paths.map((p, idx) => {
        const fileName = p.split(/[\\/]/).pop() || `clip_${idx + 1}.mp4`;
        const durationSec = 680 + idx * 140;
        return {
          id: `src_${Date.now()}_${idx}`,
          path: p,
          fileName,
          durationSec,
          width: 1920,
          height: 1080,
          fps: 60,
          rangeStartSec: 0,
          rangeEndSec: durationSec,
          isChapterSeries: paths.length > 1,
        };
      });
    },

    async startAnalysis(request: StartAnalysisRequest): Promise<AnalysisJobHandle> {
      if (request.sources.length === 0) {
        throw new Error('At least one video source is required');
      }

      clearTimer();
      paused = false;
      stopped = false;

      const seq = sessions.length + 1;
      const sessionId = `sess_run_${String(seq).padStart(3, '0')}`;
      const jobId = `job_${String(seq).padStart(3, '0')}`;
      const name =
        request.sessionName?.trim() ||
        `Court Session #${String(seq).padStart(2, '0')}`;

      const totalDurationSec = request.sources.reduce(
        (acc, src) => acc + Math.max(1, src.rangeEndSec - src.rangeStartSec),
        0
      );
      const rimAnchorX =
        request.manualRimBoxes.length > 0
          ? request.manualRimBoxes[0].x + request.manualRimBoxes[0].width / 2
          : 0.5;

      const newSession: SessionDetail = recomputeSummary({
        summary: {
          id: sessionId,
          name,
          createdAt: 'Just now',
          sourceVideoCount: request.sources.length,
          totalDurationSec,
          cameraMode: request.cameraMode,
          rotated180: request.rotate180,
          mergedChapters: request.mergeAsSameGame,
          goalCount: 0,
          pendingCount: 0,
          excludedCount: 0,
          playerCount: 0,
        },
        players: [
          {
            id: `pl_${seq}_1`,
            name: '#3 Guard',
            slotNumber: 1,
            accentColor: '#FF8A2B',
            clipCount: 0,
          },
          {
            id: `pl_${seq}_2`,
            name: '#15 Wing',
            slotNumber: 2,
            accentColor: '#38BDF8',
            clipCount: 0,
          },
        ],
        clips: [
          {
            id: `clip_${seq}_1`,
            sessionId,
            index: 1,
            title: 'Goal #01 · Wing Catch-and-Shoot',
            sourceFileName: request.sources[0].fileName,
            sourceTimestampSec: 64.2,
            durationSec: request.leadSec + request.trailSec,
            leadSec: request.leadSec,
            trailSec: request.trailSec,
            verdict: 'pending',
            playerId: `pl_${seq}_1`,
            confidence: 0.94,
            framesUnderRim: 6,
            dropDelta: 0.136,
            rimAnchorX,
            tags: ['3PT'],
          },
          {
            id: `clip_${seq}_2`,
            sessionId,
            index: 2,
            title: 'Goal #02 · Baseline Drive',
            sourceFileName:
              request.sources[request.sources.length - 1].fileName,
            sourceTimestampSec: 215.7,
            durationSec: request.leadSec + request.trailSec,
            leadSec: request.leadSec,
            trailSec: request.trailSec,
            verdict: 'pending',
            playerId: `pl_${seq}_2`,
            confidence: 0.91,
            framesUnderRim: 5,
            dropDelta: 0.124,
            rimAnchorX,
            tags: [],
          },
        ],
      });

      sessions.unshift(newSession);

      const steps: Array<{
        stage: AnalysisStage;
        pct: number;
        fps: number;
        goals: number;
        rimLocked: boolean;
        logLine: string;
      }> = [
        {
          stage: 'init',
          pct: 12,
          fps: 0,
          goals: 0,
          rimLocked: request.manualRimBoxes.length > 0,
          logLine: 'Initialized bundled offline runtime (zero network access)',
        },
        {
          stage: 'calib',
          pct: 28,
          fps: 46.8,
          goals: 0,
          rimLocked: true,
          logLine:
            request.manualRimBoxes.length > 0
              ? `Using ${request.manualRimBoxes.length} manual rim anchor(s)`
              : `Locked hoop automatically (${request.cameraMode} camera mode)`,
        },
        {
          stage: 'analyz',
          pct: 58,
          fps: 57.4,
          goals: 1,
          rimLocked: true,
          logLine: 'Detected Goal #01 (net drop 0.136, 6 frames under rim)',
        },
        {
          stage: 'analyz',
          pct: 82,
          fps: 59.1,
          goals: 2,
          rimLocked: true,
          logLine: 'Detected Goal #02 (net drop 0.124, 5 frames under rim)',
        },
        {
          stage: 'clip',
          pct: 94,
          fps: 55.2,
          goals: 2,
          rimLocked: true,
          logLine: 'Generating lossless highlight clips & session manifest',
        },
        {
          stage: 'done',
          pct: 100,
          fps: 54.6,
          goals: 2,
          rimLocked: true,
          logLine: 'Analysis finished — 2 clips ready in Review Desk',
        },
      ];

      let cursor = 0;
      const runStep = () => {
        if (stopped) {
          clearTimer();
          emitAnalysis({
            jobId,
            sessionId,
            stage: 'stopped',
            progressPct: steps[Math.max(0, cursor - 1)].pct,
            currentFps: 0,
            avgFps: 51.2,
            goalsDetected: steps[Math.max(0, cursor - 1)].goals,
            videoIndex: 1,
            videoTotal: request.sources.length,
            elapsedSec: cursor * 1.1,
            rimLocked: true,
            paused: false,
            logLine: 'Analysis stopped by user',
          });
          return;
        }
        if (paused) {
          return;
        }

        const item = steps[cursor];
        emitAnalysis({
          jobId,
          sessionId,
          stage: item.stage,
          progressPct: item.pct,
          currentFps: item.fps,
          avgFps: item.fps || 52.0,
          goalsDetected: item.goals,
          videoIndex: Math.min(
            request.sources.length,
            Math.max(1, Math.ceil(((cursor + 1) / steps.length) * request.sources.length))
          ),
          videoTotal: request.sources.length,
          elapsedSec: Number(((cursor + 1) * 1.2).toFixed(1)),
          rimLocked: item.rimLocked,
          paused: false,
          logLine: item.logLine,
        });

        cursor += 1;
        if (cursor >= steps.length) {
          clearTimer();
        }
      };

      runStep();
      if (cursor < steps.length) {
        activeTimer = setInterval(runStep, tickIntervalMs);
      }

      return { jobId, sessionId };
    },

    async pauseAnalysis(): Promise<boolean> {
      paused = true;
      return true;
    },

    async resumeAnalysis(): Promise<boolean> {
      paused = false;
      return true;
    },

    async stopAnalysis(): Promise<boolean> {
      stopped = true;
      paused = false;
      return true;
    },

    async onAnalysisProgress(
      listener: (event: AnalysisProgressEvent) => void
    ): Promise<UnlistenFn> {
      analysisListeners.add(listener);
      return () => {
        analysisListeners.delete(listener);
      };
    },

    async updateClipVerdict(
      sessionId: string,
      clipId: string,
      verdict: ClipVerdict
    ): Promise<SessionDetail> {
      const session = findSession(sessionId);
      const clip = session.clips.find((c) => c.id === clipId);
      if (!clip) throw new Error(`Clip not found: ${clipId}`);
      clip.verdict = verdict;
      return clone(recomputeSummary(session));
    },

    async assignClipPlayer(
      sessionId: string,
      clipId: string,
      playerId: string | null
    ): Promise<SessionDetail> {
      const session = findSession(sessionId);
      const clip = session.clips.find((c) => c.id === clipId);
      if (!clip) throw new Error(`Clip not found: ${clipId}`);
      clip.playerId = playerId;
      clip.manualOverride = true;
      clip.needsReview = playerId === null;
      return clone(recomputeSummary(session));
    },

    async createPlayerGroup(
      sessionId: string,
      name: string,
      assignClipId?: string | null
    ): Promise<SessionDetail> {
      const trimmed = name.trim();
      if (!trimmed) throw new Error('Player name is required');
      const session = findSession(sessionId);
      const palette = ['#FF8A2B', '#38BDF8', '#34D399', '#A78BFA', '#F472B6'];
      const id = `pl_${sessionId}_${session.players.length + 1}`;
      session.players.push({
        id,
        name: trimmed,
        slotNumber: (session.players.length + 1) % 10,
        accentColor: palette[session.players.length % palette.length],
        clipCount: 0,
        manualOverride: true,
        needsReviewCount: 0,
      });
      if (assignClipId) {
        const clip = session.clips.find((c) => c.id === assignClipId);
        if (clip) {
          clip.playerId = id;
          clip.manualOverride = true;
          clip.needsReview = false;
        }
      }
      return clone(recomputeSummary(session));
    },

    async mergePlayerGroups(
      sessionId: string,
      sourcePlayerId: string,
      targetPlayerId: string
    ): Promise<SessionDetail> {
      if (sourcePlayerId === targetPlayerId) {
        throw new Error('Cannot merge player into itself');
      }
      const session = findSession(sessionId);
      for (const clip of session.clips) {
        if (clip.playerId === sourcePlayerId) {
          clip.playerId = targetPlayerId;
          clip.manualOverride = true;
          clip.needsReview = false;
        }
      }
      session.players = session.players.filter((p) => p.id !== sourcePlayerId);
      const target = session.players.find((p) => p.id === targetPlayerId);
      if (target) target.manualOverride = true;
      return clone(recomputeSummary(session));
    },

    async retrimClip(
      sessionId: string,
      clipId: string,
      leadSec: number,
      trailSec: number
    ): Promise<SessionDetail> {
      const session = findSession(sessionId);
      const clip = session.clips.find((c) => c.id === clipId);
      if (!clip) throw new Error(`Clip not found: ${clipId}`);
      clip.leadSec = Math.min(12, Math.max(1, Number(leadSec.toFixed(1))));
      clip.trailSec = Math.min(10, Math.max(0.5, Number(trailSec.toFixed(1))));
      clip.durationSec = Number((clip.leadSec + clip.trailSec).toFixed(1));
      return clone(session);
    },

    async exportHighlights(request: ExportRequest): Promise<ExportResult> {
      const session = findSession(request.sessionId);
      const activeClips = session.clips.filter((c) => c.verdict !== 'excluded');
      const totalFiles =
        request.mode === 'merged'
          ? 1
          : request.mode === 'perPlayer'
            ? Math.max(1, session.players.filter((p) => p.clipCount > 0).length)
            : Math.max(1, activeClips.length);
      const outputPath =
        request.outputDir ||
        `ClipHoopExports/${session.summary.id}_${request.aspectRatio}`;

      emitExport({
        sessionId: request.sessionId,
        currentIndex: 1,
        totalFiles,
        currentFileName: `${session.summary.id}_${request.mode}.mp4`,
        progressPct: 48,
        done: false,
        outputPath,
      });

      await new Promise((resolve) => setTimeout(resolve, Math.min(120, tickIntervalMs)));

      emitExport({
        sessionId: request.sessionId,
        currentIndex: totalFiles,
        totalFiles,
        currentFileName: `${session.summary.id}_${request.mode}.mp4`,
        progressPct: 100,
        done: true,
        outputPath,
      });

      return {
        exportedCount: activeClips.length,
        outputPath,
        mode: request.mode,
        aspectRatio: request.aspectRatio,
      };
    },

    async onExportProgress(
      listener: (event: ExportProgressEvent) => void
    ): Promise<UnlistenFn> {
      exportListeners.add(listener);
      return () => {
        exportListeners.delete(listener);
      };
    },

    async saveClipToGallery(clipId: string): Promise<MobileActionResult> {
      return {
        ok: true,
        clipId,
        destination: 'DCIM/ClipHoop',
      };
    },

    async shareClip(clipId: string): Promise<MobileActionResult> {
      return {
        ok: true,
        clipId,
        destination: 'system-share-sheet',
      };
    },

    async detectMediaCapabilities() {
      return {
        available: true,
        ffmpegPath: 'mock://ffmpeg',
        ffprobePath: 'mock://ffprobe',
        fromBundled: true,
        preferredHwaccel: 'mock-gpu',
        bestH264Encoder: {
          name: 'libx264',
          isHardware: false,
          platform: 'web-preview',
        },
        defaultThreads: 4,
      };
    },

    async probeMediaVideo(path: string) {
      const fileName = path.split(/[\\/]/).pop() || 'court_game.mp4';
      return {
        path,
        fileName,
        width: 1920,
        height: 1080,
        fps: 60,
        durationSec: 120,
        rotationDeg: 0,
        hasAudio: true,
        audioCodec: 'aac',
        videoCodec: 'h264',
        hwaccelPreferred: 'mock-gpu',
      };
    },

    async extractFrame(
      _path: string,
      timestampSec: number,
      maxWidth = 640,
      format = 'jpeg'
    ) {
      return {
        timestampSec,
        width: maxWidth,
        height: Math.round((maxWidth * 9) / 16),
        format,
        dataBase64: '',
        frameIndex: 0,
        usedHwaccel: false,
      };
    },

    async extractCandidateFrames(
      _path: string,
      count = 16,
      maxWidth = 640,
      format = 'jpeg'
    ) {
      const total = Math.max(1, Math.min(32, count));
      return Array.from({ length: total }, (_, idx) => ({
        timestampSec: Number(((idx + 0.5) * 7.5).toFixed(2)),
        width: maxWidth,
        height: Math.round((maxWidth * 9) / 16),
        format,
        dataBase64: '',
        frameIndex: idx,
        usedHwaccel: false,
      }));
    },

    async extractAudioClip(_path: string, startSec: number, durationSec: number) {
      return {
        startSec,
        durationSec,
        mimeType: 'audio/wav',
        dataBase64: '',
      };
    },

    async startVideoStream(request, onFrame) {
      const prev = activeMockStreams.get(request.streamId);
      if (prev) {
        clearInterval(prev.timer);
        activeMockStreams.delete(request.streamId);
      }

      const durationSec = request.durationSec ?? 6.5;
      const state = {
        paused: false,
        rate: request.playbackRate || 1,
        seq: 0,
        timestampSec: request.startSec,
        timer: setInterval(() => {
          if (state.paused) return;
          const step = 0.08 * state.rate;
          state.timestampSec += step;
          if (state.timestampSec >= request.startSec + durationSec) {
            state.timestampSec = request.startSec;
          }
          onFrame({
            streamId: request.streamId,
            seq: state.seq++,
            timestampSec: Number(state.timestampSec.toFixed(2)),
            durationSec,
            width: request.maxWidth || 640,
            height: Math.round(((request.maxWidth || 640) * 9) / 16),
            format: request.format,
            dataBase64: '',
            eof: false,
            usedHwaccel: false,
          });
        }, Math.max(40, Math.min(120, tickIntervalMs))),
      };
      activeMockStreams.set(request.streamId, state);
    },

    async pauseVideoStream(streamId: string): Promise<boolean> {
      const st = activeMockStreams.get(streamId);
      if (!st) return false;
      st.paused = true;
      return true;
    },

    async resumeVideoStream(streamId: string): Promise<boolean> {
      const st = activeMockStreams.get(streamId);
      if (!st) return false;
      st.paused = false;
      return true;
    },

    async setVideoStreamRate(streamId: string, rate: number): Promise<boolean> {
      const st = activeMockStreams.get(streamId);
      if (!st) return false;
      st.rate = Math.max(0.25, Math.min(4, rate));
      return true;
    },

    async cancelVideoStream(streamId: string): Promise<boolean> {
      const st = activeMockStreams.get(streamId);
      if (!st) return false;
      clearInterval(st.timer);
      activeMockStreams.delete(streamId);
      return true;
    },

    async exportDesktopVideo(spec) {
      const cancelled = cancelledExports.delete(spec.jobId);
      if (cancelled) {
        return {
          jobId: spec.jobId,
          outputPath: spec.outputPath,
          encoderUsed: 'cancelled',
          streamCopyUsed: false,
          rotationMetadataDeg: 0,
          elapsedMs: 12,
          cancelled: true,
        };
      }
      const streamCopyUsed =
        spec.preferStreamCopy &&
        spec.segments.length === 1 &&
        spec.aspectRatio === 'original';
      emitExport({
        sessionId: spec.sessionId,
        currentIndex: 1,
        totalFiles: 1,
        currentFileName: spec.outputPath.split(/[\\/]/).pop() || 'export.mp4',
        progressPct: 100,
        done: true,
        outputPath: spec.outputPath,
      });
      return {
        jobId: spec.jobId,
        outputPath: spec.outputPath,
        encoderUsed: streamCopyUsed ? 'copy' : 'libx264',
        streamCopyUsed,
        rotationMetadataDeg:
          streamCopyUsed && spec.segments[0]?.rotate180 ? 180 : 0,
        elapsedMs: 42,
        cancelled: false,
      };
    },

    async cancelDesktopExport(jobId: string): Promise<boolean> {
      cancelledExports.add(jobId);
      return true;
    },

    async prepareMobilePlayer(
      uris: string[],
      startIndex = 0,
      rotate180 = false,
      playbackRate = 1
    ) {
      return {
        ready: uris.length > 0,
        playing: uris.length > 0,
        currentIndex: Math.min(startIndex, Math.max(0, uris.length - 1)),
        clipCount: uris.length,
        positionMs: 0,
        durationMs: 6500,
        playbackRate,
        rotate180,
      };
    },

    async controlMobilePlayer(action, opts = {}) {
      return {
        ready: action !== 'release',
        playing: action === 'play',
        currentIndex: opts.clipIndex ?? 0,
        clipCount: 4,
        positionMs: opts.seekMs ?? 0,
        durationMs: 6500,
        playbackRate: opts.playbackRate ?? 1,
        rotate180: opts.rotate180 ?? false,
      };
    },

    async startMobileAnalysisService() {
      return {
        serviceRunning: true,
        thermalStatusCode: 0,
        thermalLevel: 'normal',
        lastTrimMemoryLevel: 0,
        cacheReleaseCount: 0,
      };
    },

    async updateMobileAnalysisService() {
      return {
        serviceRunning: true,
        thermalStatusCode: 0,
        thermalLevel: 'normal',
        lastTrimMemoryLevel: 0,
        cacheReleaseCount: 0,
      };
    },

    async stopMobileAnalysisService() {
      return {
        serviceRunning: false,
        thermalStatusCode: 0,
        thermalLevel: 'normal',
        lastTrimMemoryLevel: 0,
        cacheReleaseCount: 0,
      };
    },

    async extractAndroid720pFrames(_uri, intervalMs = 200, maxFrames = 16) {
      const count = Math.max(1, Math.min(16, maxFrames));
      return {
        extractedCount: count,
        width: 1280,
        height: 720,
        usedHardwareCodec: false,
        cancelled: false,
        timestampsSec: Array.from(
          { length: count },
          (_, i) => Number(((i * intervalMs) / 1000).toFixed(2))
        ),
      };
    },

    async getAndroidDeviceGuardStatus() {
      return {
        serviceRunning: false,
        thermalStatusCode: 0,
        thermalLevel: 'normal',
        lastTrimMemoryLevel: 0,
        cacheReleaseCount: 0,
      };
    },

    async loadPersistedSettings() {
      return {
        locale: null,
        detectionMode: 'balanced',
        cameraMode: 'fixed',
        leadSec: 4.0,
        trailSec: 2.5,
        defaultExportDir: null,
      };
    },

    async savePersistedSettings(settings) {
      return clone(settings);
    },

    async deleteSession(sessionId: string) {
      const idx = sessions.findIndex((s) => s.summary.id === sessionId);
      if (idx >= 0) {
        sessions.splice(idx, 1);
      }
      return sessions.map((s) => clone(s.summary));
    },

    async saveRimMarkSet(sessionId, rimMarkSet) {
      const session = findSession(sessionId);
      session.rimMarkSet = clone(rimMarkSet);
      return clone(session);
    },

    async saveReviewState(sessionId, reviewState) {
      const session = findSession(sessionId);
      session.reviewState = clone(reviewState);
      return clone(session);
    },

    async renamePlayerGroup(sessionId, playerId, newName) {
      const trimmed = newName.trim();
      if (!trimmed) throw new Error('Player name is required');
      const session = findSession(sessionId);
      const player = session.players.find((p) => p.id === playerId);
      if (!player) throw new Error(`Player not found: ${playerId}`);
      player.name = trimmed;
      player.manualOverride = true;
      return clone(session);
    },

    async runShooterGrouping(sessionId) {
      const session = findSession(sessionId);
      if (session.players.length === 0) {
        session.players.push({
          id: `pl_${sessionId}_auto_1`,
          name: '#1 Scorer',
          slotNumber: 1,
          accentColor: '#FF8A2B',
          clipCount: 0,
          manualOverride: false,
          needsReviewCount: 0,
        });
      }
      session.clips.forEach((clip, idx) => {
        if (clip.manualOverride) return;
        const target = session.players[idx % session.players.length];
        clip.playerId = target.id;
        clip.needsReview = clip.confidence < 0.88;
      });
      return clone(recomputeSummary(session));
    },

    async reanalyzeSession(sessionId, reuseRimMarks) {
      const session = findSession(sessionId);
      if (!reuseRimMarks) {
        session.rimMarkSet = { boxes: [], tier: 'none', candidateFrameCount: 16 };
      }
      session.clips.forEach((clip) => {
        if (!clip.manualOverride) {
          clip.verdict = 'pending';
        }
      });
      return clone(recomputeSummary(session));
    },
  };
}
