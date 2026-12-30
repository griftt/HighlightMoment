import { Channel, invoke } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { open } from '@tauri-apps/plugin-dialog';
import { createMockIpcAdapter } from './mockAdapter';
import type {
  AnalysisJobHandle,
  AnalysisProgressEvent,
  AndroidDeviceGuardStatus,
  AndroidExtract720pResult,
  AndroidPlayerState,
  AppRuntimeInfo,
  ClipVerdict,
  DesktopExportJobSpec,
  DesktopExportOutcome,
  ExportProgressEvent,
  ExportRequest,
  ExportResult,
  ExtractedAudioClip,
  ExtractedFrame,
  FrameFormat,
  IpcClient,
  MediaCapabilities,
  MediaProbeResult,
  MobileActionResult,
  PersistedSettings,
  PlatformKind,
  ReviewState,
  RimMarkSet,
  SessionDetail,
  SessionSummary,
  StartAnalysisRequest,
  StreamControlRequest,
  StreamFramePayload,
  UnlistenFn,
  VideoSourceMeta,
} from './types';

export const EVENT_ANALYSIS_PROGRESS = 'cliphoop://analysis-progress';
export const EVENT_EXPORT_PROGRESS = 'cliphoop://export-progress';

interface AndroidVideoMetaDto {
  uri: string;
  fileName: string;
  width: number;
  height: number;
  durationSec: number;
  fps: number;
  rotationDeg: number;
  hasAudio: boolean;
  sizeBytes: number;
  mimeType: string;
}

export function isTauriRuntime(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;
}

export function isAndroidRuntime(userAgent?: string): boolean {
  const ua =
    userAgent ??
    (typeof navigator !== 'undefined' ? navigator.userAgent : '');
  return /android/i.test(ua);
}

export function detectRuntimePlatform(options?: {
  tauriRuntime?: boolean;
  userAgent?: string;
}): PlatformKind {
  const inTauri = options?.tauriRuntime ?? isTauriRuntime();
  if (!inTauri) return 'web-mock';
  return isAndroidRuntime(options?.userAgent) ? 'android' : 'desktop';
}

function createTauriIpcAdapter(isAndroid: boolean): IpcClient {
  return {
    mode: 'tauri',
    platform: isAndroid ? 'android' : 'desktop',

    getRuntimeInfo(): Promise<AppRuntimeInfo> {
      return invoke<AppRuntimeInfo>('get_runtime_info');
    },

    listSessions(): Promise<SessionSummary[]> {
      return invoke<SessionSummary[]>('list_sessions');
    },

    getSessionDetail(sessionId: string): Promise<SessionDetail> {
      return invoke<SessionDetail>('get_session_detail', { sessionId });
    },

    renameSession(sessionId: string, newName: string): Promise<SessionSummary> {
      return invoke<SessionSummary>('rename_session', { sessionId, newName });
    },

    async pickVideoFiles(): Promise<VideoSourceMeta[]> {
      if (isAndroid) {
        const resp = await invoke<{ videos: AndroidVideoMetaDto[] }>(
          'android_pick_videos',
          {
            allowMultiple: true,
            usePhotoPicker: false,
          }
        );
        const list = resp.videos ?? [];
        return list.map((v, idx) => ({
          id: `android_src_${idx}_${Date.now()}`,
          path: v.uri,
          fileName: v.fileName,
          durationSec: v.durationSec,
          width: v.width,
          height: v.height,
          fps: v.fps,
          rangeStartSec: 0,
          rangeEndSec: v.durationSec,
          isChapterSeries: list.length > 1,
        }));
      }

      const selected = await open({
        multiple: true,
        filters: [
          {
            name: 'Video',
            extensions: ['mp4', 'mov', 'm4v', 'mkv'],
          },
        ],
      });
      if (!selected) return [];
      const paths = Array.isArray(selected) ? selected : [selected];
      if (paths.length === 0) return [];
      return invoke<VideoSourceMeta[]>('probe_video_sources', { paths });
    },

    async probeVideoSources(paths: string[]): Promise<VideoSourceMeta[]> {
      if (isAndroid) {
        const metas = await Promise.all(
          paths.map((uri) =>
            invoke<AndroidVideoMetaDto>('android_probe_content_uri', { uri })
          )
        );
        return metas.map((v, idx) => ({
          id: `android_probe_${idx}`,
          path: v.uri,
          fileName: v.fileName,
          durationSec: v.durationSec,
          width: v.width,
          height: v.height,
          fps: v.fps,
          rangeStartSec: 0,
          rangeEndSec: v.durationSec,
          isChapterSeries: metas.length > 1,
        }));
      }
      return invoke<VideoSourceMeta[]>('probe_video_sources', { paths });
    },

    startAnalysis(request: StartAnalysisRequest): Promise<AnalysisJobHandle> {
      return invoke<AnalysisJobHandle>('start_analysis', { request });
    },

    pauseAnalysis(): Promise<boolean> {
      return invoke<boolean>('pause_analysis');
    },

    resumeAnalysis(): Promise<boolean> {
      return invoke<boolean>('resume_analysis');
    },

    stopAnalysis(): Promise<boolean> {
      return invoke<boolean>('stop_analysis');
    },

    async onAnalysisProgress(
      listener: (event: AnalysisProgressEvent) => void
    ): Promise<UnlistenFn> {
      return listen<AnalysisProgressEvent>(EVENT_ANALYSIS_PROGRESS, (evt) => {
        listener(evt.payload);
      });
    },

    updateClipVerdict(
      sessionId: string,
      clipId: string,
      verdict: ClipVerdict
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('update_clip_verdict', {
        sessionId,
        clipId,
        verdict,
      });
    },

    assignClipPlayer(
      sessionId: string,
      clipId: string,
      playerId: string | null
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('assign_clip_player', {
        sessionId,
        clipId,
        playerId,
      });
    },

    createPlayerGroup(
      sessionId: string,
      name: string,
      assignClipId?: string | null
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('create_player_group', {
        sessionId,
        name,
        assignClipId: assignClipId ?? null,
      });
    },

    mergePlayerGroups(
      sessionId: string,
      sourcePlayerId: string,
      targetPlayerId: string
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('merge_player_groups', {
        sessionId,
        sourcePlayerId,
        targetPlayerId,
      });
    },

    retrimClip(
      sessionId: string,
      clipId: string,
      leadSec: number,
      trailSec: number
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('retrim_clip', {
        sessionId,
        clipId,
        leadSec,
        trailSec,
      });
    },

    exportHighlights(request: ExportRequest): Promise<ExportResult> {
      return invoke<ExportResult>('export_highlights', { request });
    },

    async onExportProgress(
      listener: (event: ExportProgressEvent) => void
    ): Promise<UnlistenFn> {
      return listen<ExportProgressEvent>(EVENT_EXPORT_PROGRESS, (evt) => {
        listener(evt.payload);
      });
    },

    async saveClipToGallery(clipId: string): Promise<MobileActionResult> {
      if (isAndroid) {
        const res = await invoke<{ ok: boolean; galleryUri: string }>(
          'android_save_video_to_gallery',
          {
            sourcePath: clipId,
            displayName: `ClipHoop_${clipId.replace(/[^a-zA-Z0-9_-]/g, '_')}.mp4`,
          }
        );
        return {
          ok: res.ok,
          clipId,
          destination: res.galleryUri,
        };
      }
      return invoke<MobileActionResult>('save_clip_to_gallery', { clipId });
    },

    shareClip(clipId: string): Promise<MobileActionResult> {
      return invoke<MobileActionResult>('share_clip', { clipId });
    },

    detectMediaCapabilities(): Promise<MediaCapabilities> {
      return invoke<MediaCapabilities>('media_detect_capabilities');
    },

    async probeMediaVideo(path: string): Promise<MediaProbeResult> {
      if (isAndroid) {
        const meta = await invoke<AndroidVideoMetaDto>(
          'android_probe_content_uri',
          { uri: path }
        );
        return {
          path: meta.uri,
          fileName: meta.fileName,
          width: meta.width,
          height: meta.height,
          fps: meta.fps,
          durationSec: meta.durationSec,
          rotationDeg: meta.rotationDeg,
          hasAudio: meta.hasAudio,
          audioCodec: meta.hasAudio ? 'aac' : null,
          videoCodec: meta.mimeType,
          hwaccelPreferred: 'mediacodec',
        };
      }
      return invoke<MediaProbeResult>('media_probe_video', { path });
    },

    extractFrame(
      path: string,
      timestampSec: number,
      maxWidth?: number,
      format?: FrameFormat
    ): Promise<ExtractedFrame> {
      return invoke<ExtractedFrame>('media_extract_frame', {
        path,
        timestampSec,
        maxWidth: maxWidth ?? null,
        format: format ?? null,
      });
    },

    extractCandidateFrames(
      path: string,
      count?: number,
      maxWidth?: number,
      format?: FrameFormat
    ): Promise<ExtractedFrame[]> {
      return invoke<ExtractedFrame[]>('media_extract_candidate_frames', {
        path,
        count: count ?? 16,
        maxWidth: maxWidth ?? 640,
        format: format ?? 'jpeg',
      });
    },

    extractAudioClip(
      path: string,
      startSec: number,
      durationSec: number
    ): Promise<ExtractedAudioClip> {
      return invoke<ExtractedAudioClip>('media_extract_audio_clip', {
        path,
        startSec,
        durationSec,
      });
    },

    startVideoStream(
      request: StreamControlRequest,
      onFrame: (payload: StreamFramePayload) => void
    ): Promise<void> {
      const channel = new Channel<StreamFramePayload>();
      channel.onmessage = onFrame;
      return invoke<void>('media_start_stream', {
        request,
        onFrame: channel,
      });
    },

    pauseVideoStream(streamId: string): Promise<boolean> {
      return invoke<boolean>('media_pause_stream', { streamId });
    },

    resumeVideoStream(streamId: string): Promise<boolean> {
      return invoke<boolean>('media_resume_stream', { streamId });
    },

    setVideoStreamRate(streamId: string, rate: number): Promise<boolean> {
      return invoke<boolean>('media_set_stream_rate', { streamId, rate });
    },

    cancelVideoStream(streamId: string): Promise<boolean> {
      return invoke<boolean>('media_cancel_stream', { streamId });
    },

    async exportDesktopVideo(
      spec: DesktopExportJobSpec
    ): Promise<DesktopExportOutcome> {
      if (isAndroid) {
        const fileName =
          spec.outputPath.split(/[\\/]/).pop() || 'cliphoop_export.mp4';
        const started = await invoke<{
          jobId: string;
          outputPath: string;
          started: boolean;
        }>('android_export_video', {
          request: {
            jobId: spec.jobId,
            sessionId: spec.sessionId,
            segments: spec.segments.map((s) => ({
              uri: s.sourcePath,
              startMs: Math.round(s.startSec * 1000),
              endMs: Math.round(s.endSec * 1000),
              rimAnchorX: s.rimAnchorX,
              rotate180: s.rotate180,
            })),
            outputFileName: fileName,
            vertical9x16: spec.aspectRatio === 'vertical9x16',
            saveToGallery: true,
          },
        });
        return {
          jobId: started.jobId,
          outputPath: started.outputPath,
          encoderUsed: 'media3-transformer',
          streamCopyUsed: false,
          rotationMetadataDeg: 0,
          elapsedMs: 0,
          cancelled: !started.started,
        };
      }
      return invoke<DesktopExportOutcome>('media_export_video', { spec });
    },

    async cancelDesktopExport(jobId: string): Promise<boolean> {
      if (isAndroid) {
        const res = await invoke<{ cancelled: boolean }>(
          'android_cancel_export',
          { jobId }
        );
        return res.cancelled;
      }
      return invoke<boolean>('media_cancel_export', { jobId });
    },

    prepareMobilePlayer(
      uris: string[],
      startIndex = 0,
      rotate180 = false,
      playbackRate = 1.0
    ): Promise<AndroidPlayerState> {
      return invoke<AndroidPlayerState>('android_player_prepare', {
        request: { uris, startIndex, rotate180, playbackRate },
      });
    },

    controlMobilePlayer(action, options = {}): Promise<AndroidPlayerState> {
      return invoke<AndroidPlayerState>('android_player_control', {
        request: {
          action,
          seekMs: options.seekMs ?? null,
          clipIndex: options.clipIndex ?? null,
          playbackRate: options.playbackRate ?? null,
          rotate180: options.rotate180 ?? null,
        },
      });
    },

    startMobileAnalysisService(
      title?: string,
      progressPct?: number
    ): Promise<AndroidDeviceGuardStatus> {
      return invoke<AndroidDeviceGuardStatus>(
        'android_start_analysis_service',
        {
          title: title ?? null,
          progressPct: progressPct ?? null,
        }
      );
    },

    updateMobileAnalysisService(
      title: string,
      progressPct: number,
      goals: number,
      fps: number
    ): Promise<AndroidDeviceGuardStatus> {
      return invoke<AndroidDeviceGuardStatus>(
        'android_update_analysis_service',
        { title, progressPct, goals, fps }
      );
    },

    stopMobileAnalysisService(): Promise<AndroidDeviceGuardStatus> {
      return invoke<AndroidDeviceGuardStatus>('android_stop_analysis_service');
    },

    extractAndroid720pFrames(
      uri: string,
      intervalMs = 200,
      maxFrames = 16,
      rotate180 = false
    ): Promise<AndroidExtract720pResult> {
      return invoke<AndroidExtract720pResult>('android_extract_720p_frames', {
        uri,
        intervalMs,
        maxFrames,
        rotate180,
      });
    },

    getAndroidDeviceGuardStatus(): Promise<AndroidDeviceGuardStatus> {
      return invoke<AndroidDeviceGuardStatus>(
        'android_get_device_guard_status'
      );
    },

    loadPersistedSettings(): Promise<PersistedSettings> {
      return invoke<PersistedSettings>('storage_load_settings');
    },

    savePersistedSettings(
      settings: PersistedSettings
    ): Promise<PersistedSettings> {
      return invoke<PersistedSettings>('storage_save_settings', { settings });
    },

    deleteSession(sessionId: string): Promise<SessionSummary[]> {
      return invoke<SessionSummary[]>('storage_delete_session', { sessionId });
    },

    saveRimMarkSet(
      sessionId: string,
      rimMarkSet: RimMarkSet
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('storage_save_rim_mark_set', {
        sessionId,
        rimMarkSet,
      });
    },

    saveReviewState(
      sessionId: string,
      reviewState: ReviewState
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('storage_save_review_state', {
        sessionId,
        reviewState,
      });
    },

    renamePlayerGroup(
      sessionId: string,
      playerId: string,
      newName: string
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('storage_rename_player_group', {
        sessionId,
        playerId,
        newName,
      });
    },

    runShooterGrouping(sessionId: string): Promise<SessionDetail> {
      return invoke<SessionDetail>('storage_run_shooter_grouping', {
        sessionId,
      });
    },

    reanalyzeSession(
      sessionId: string,
      reuseRimMarks: boolean
    ): Promise<SessionDetail> {
      return invoke<SessionDetail>('storage_reanalyze_session', {
        sessionId,
        reuseRimMarks,
      });
    },
  };
}

export function createIpcClient(options?: {
  forceMock?: boolean;
  forceAndroid?: boolean;
}): IpcClient {
  if (!options?.forceMock && isTauriRuntime()) {
    const android = options?.forceAndroid ?? isAndroidRuntime();
    return createTauriIpcAdapter(android);
  }
  return createMockIpcAdapter();
}

export const ipc: IpcClient = createIpcClient();
export * from './types';
export { createMockIpcAdapter } from './mockAdapter';
