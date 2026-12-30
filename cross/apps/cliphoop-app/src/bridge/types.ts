export type CameraMode = 'fixed' | 'dynamic';
export type DetectionMode = 'strict' | 'balanced' | 'loose';
export type ClipVerdict = 'pending' | 'keep' | 'excluded';
export type ExportMode = 'single' | 'merged' | 'perPlayer';
export type AspectRatio = 'original' | 'vertical9x16';
export type AnalysisStage =
  | 'init'
  | 'calib'
  | 'analyz'
  | 'clip'
  | 'done'
  | 'stopped';

export interface RimBox {
  x: number;
  y: number;
  width: number;
  height: number;
  frameIndex: number;
}

export interface VideoSourceMeta {
  id: string;
  path: string;
  fileName: string;
  durationSec: number;
  width: number;
  height: number;
  fps: number;
  rangeStartSec: number;
  rangeEndSec: number;
  isChapterSeries: boolean;
}

export interface StartAnalysisRequest {
  sessionName?: string;
  sources: VideoSourceMeta[];
  mergeAsSameGame: boolean;
  rotate180: boolean;
  cameraMode: CameraMode;
  detectionMode: DetectionMode;
  manualRimBoxes: RimBox[];
  leadSec: number;
  trailSec: number;
}

export interface AnalysisJobHandle {
  jobId: string;
  sessionId: string;
}

export interface AnalysisProgressEvent {
  jobId: string;
  sessionId: string;
  stage: AnalysisStage;
  progressPct: number;
  currentFps: number;
  avgFps: number;
  goalsDetected: number;
  videoIndex: number;
  videoTotal: number;
  elapsedSec: number;
  rimLocked: boolean;
  paused: boolean;
  logLine: string;
}

export interface PlayerGroup {
  id: string;
  name: string;
  slotNumber: number;
  accentColor: string;
  clipCount: number;
  manualOverride?: boolean;
  needsReviewCount?: number;
}

export interface HighlightClip {
  id: string;
  sessionId: string;
  index: number;
  title: string;
  sourceFileName: string;
  sourceTimestampSec: number;
  durationSec: number;
  leadSec: number;
  trailSec: number;
  verdict: ClipVerdict;
  playerId: string | null;
  confidence: number;
  framesUnderRim: number;
  dropDelta: number;
  rimAnchorX: number;
  tags: string[];
  manualOverride?: boolean;
  needsReview?: boolean;
}

export interface SessionSummary {
  id: string;
  name: string;
  createdAt: string;
  sourceVideoCount: number;
  totalDurationSec: number;
  cameraMode: CameraMode;
  rotated180: boolean;
  mergedChapters: boolean;
  goalCount: number;
  pendingCount: number;
  excludedCount: number;
  playerCount: number;
  needsReviewCount?: number;
  sourcePaths?: string[];
}

export interface RimMarkSet {
  boxes: RimBox[];
  tier: string;
  candidateFrameCount: number;
}

export interface ReviewState {
  lastClipId: string | null;
  activeFilter: string;
  reviewedCount: number;
}

export interface PersistedSettings {
  locale: string | null;
  detectionMode: DetectionMode;
  cameraMode: CameraMode;
  leadSec: number;
  trailSec: number;
  defaultExportDir: string | null;
}

export interface SessionDetail {
  summary: SessionSummary;
  clips: HighlightClip[];
  players: PlayerGroup[];
  rimMarkSet?: RimMarkSet;
  reviewState?: ReviewState;
}

export interface ExportRequest {
  sessionId: string;
  mode: ExportMode;
  aspectRatio: AspectRatio;
  clipIds?: string[];
  playerId?: string;
  outputDir?: string;
}

export interface ExportProgressEvent {
  sessionId: string;
  currentIndex: number;
  totalFiles: number;
  currentFileName: string;
  progressPct: number;
  done: boolean;
  outputPath: string;
}

export interface ExportResult {
  exportedCount: number;
  outputPath: string;
  mode: ExportMode;
  aspectRatio: AspectRatio;
}

export interface MobileActionResult {
  ok: boolean;
  clipId: string;
  destination: string;
}

export interface BundledResourcesStatus {
  modelsBundled: boolean;
  ffmpegBundled: boolean;
  offlineOnly: boolean;
  resourceDir: string;
}

export interface AppRuntimeInfo {
  appName: string;
  appVersion: string;
  platform: string;
  arch: string;
  freeBetaV1: boolean;
  coreWired: boolean;
  resources: BundledResourcesStatus;
}

export type FrameFormat = 'jpeg' | 'webp' | 'rgba';

export interface MediaProbeResult {
  path: string;
  fileName: string;
  width: number;
  height: number;
  fps: number;
  durationSec: number;
  rotationDeg: number;
  hasAudio: boolean;
  audioCodec: string | null;
  videoCodec: string | null;
  hwaccelPreferred: string | null;
}

export interface ExtractedFrame {
  timestampSec: number;
  width: number;
  height: number;
  format: FrameFormat;
  dataBase64: string;
  frameIndex: number;
  usedHwaccel: boolean;
}

export interface ExtractedAudioClip {
  startSec: number;
  durationSec: number;
  mimeType: string;
  dataBase64: string;
}

export interface StreamControlRequest {
  streamId: string;
  path: string;
  startSec: number;
  durationSec?: number | null;
  fps: number;
  playbackRate: number;
  maxWidth: number;
  format: FrameFormat;
  rotate180: boolean;
}

export interface StreamFramePayload {
  streamId: string;
  seq: number;
  timestampSec: number;
  durationSec: number;
  width: number;
  height: number;
  format: FrameFormat;
  dataBase64: string;
  eof: boolean;
  usedHwaccel: boolean;
}

export interface ExportSegmentSpec {
  sourcePath: string;
  startSec: number;
  endSec: number;
  rimAnchorX: number;
  rotate180: boolean;
}

export interface DesktopExportJobSpec {
  jobId: string;
  sessionId: string;
  segments: ExportSegmentSpec[];
  outputPath: string;
  aspectRatio: AspectRatio;
  preferStreamCopy: boolean;
  threads?: number;
}

export interface DesktopExportOutcome {
  jobId: string;
  outputPath: string;
  encoderUsed: string;
  streamCopyUsed: boolean;
  rotationMetadataDeg: number;
  elapsedMs: number;
  cancelled: boolean;
}

export interface HardwareEncoderInfo {
  name: string;
  isHardware: boolean;
  platform: string;
}

export interface MediaCapabilities {
  available: boolean;
  ffmpegPath: string | null;
  ffprobePath: string | null;
  fromBundled: boolean;
  preferredHwaccel: string | null;
  bestH264Encoder: HardwareEncoderInfo | null;
  defaultThreads: number;
}

export interface DetectionOverlayBox {
  id: string;
  kind: 'rim' | 'player' | 'ball';
  label: string;
  confidence: number;
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface AndroidPlayerState {
  ready: boolean;
  playing: boolean;
  currentIndex: number;
  clipCount: number;
  positionMs: number;
  durationMs: number;
  playbackRate: number;
  rotate180: boolean;
}

export interface AndroidDeviceGuardStatus {
  serviceRunning: boolean;
  thermalStatusCode: number;
  thermalLevel: 'normal' | 'throttle_light' | 'throttle_heavy' | 'pause_recommended' | string;
  lastTrimMemoryLevel: number;
  cacheReleaseCount: number;
}

export interface AndroidExtract720pResult {
  extractedCount: number;
  width: number;
  height: number;
  usedHardwareCodec: boolean;
  cancelled: boolean;
  timestampsSec: number[];
}

export type PlatformKind = 'desktop' | 'android' | 'web-mock';

export type UnlistenFn = () => void;

export interface IpcClient {
  readonly mode: 'tauri' | 'mock';
  readonly platform: PlatformKind;
  getRuntimeInfo(): Promise<AppRuntimeInfo>;
  listSessions(): Promise<SessionSummary[]>;
  getSessionDetail(sessionId: string): Promise<SessionDetail>;
  renameSession(sessionId: string, newName: string): Promise<SessionSummary>;
  pickVideoFiles(): Promise<VideoSourceMeta[]>;
  probeVideoSources(paths: string[]): Promise<VideoSourceMeta[]>;
  startAnalysis(request: StartAnalysisRequest): Promise<AnalysisJobHandle>;
  pauseAnalysis(): Promise<boolean>;
  resumeAnalysis(): Promise<boolean>;
  stopAnalysis(): Promise<boolean>;
  onAnalysisProgress(
    listener: (event: AnalysisProgressEvent) => void
  ): Promise<UnlistenFn>;
  updateClipVerdict(
    sessionId: string,
    clipId: string,
    verdict: ClipVerdict
  ): Promise<SessionDetail>;
  assignClipPlayer(
    sessionId: string,
    clipId: string,
    playerId: string | null
  ): Promise<SessionDetail>;
  createPlayerGroup(
    sessionId: string,
    name: string,
    assignClipId?: string | null
  ): Promise<SessionDetail>;
  mergePlayerGroups(
    sessionId: string,
    sourcePlayerId: string,
    targetPlayerId: string
  ): Promise<SessionDetail>;
  retrimClip(
    sessionId: string,
    clipId: string,
    leadSec: number,
    trailSec: number
  ): Promise<SessionDetail>;
  exportHighlights(request: ExportRequest): Promise<ExportResult>;
  onExportProgress(
    listener: (event: ExportProgressEvent) => void
  ): Promise<UnlistenFn>;
  saveClipToGallery(clipId: string): Promise<MobileActionResult>;
  shareClip(clipId: string): Promise<MobileActionResult>;
  detectMediaCapabilities(): Promise<MediaCapabilities>;
  probeMediaVideo(path: string): Promise<MediaProbeResult>;
  extractFrame(
    path: string,
    timestampSec: number,
    maxWidth?: number,
    format?: FrameFormat
  ): Promise<ExtractedFrame>;
  extractCandidateFrames(
    path: string,
    count?: number,
    maxWidth?: number,
    format?: FrameFormat
  ): Promise<ExtractedFrame[]>;
  extractAudioClip(
    path: string,
    startSec: number,
    durationSec: number
  ): Promise<ExtractedAudioClip>;
  startVideoStream(
    request: StreamControlRequest,
    onFrame: (payload: StreamFramePayload) => void
  ): Promise<void>;
  pauseVideoStream(streamId: string): Promise<boolean>;
  resumeVideoStream(streamId: string): Promise<boolean>;
  setVideoStreamRate(streamId: string, rate: number): Promise<boolean>;
  cancelVideoStream(streamId: string): Promise<boolean>;
  exportDesktopVideo(spec: DesktopExportJobSpec): Promise<DesktopExportOutcome>;
  cancelDesktopExport(jobId: string): Promise<boolean>;
  prepareMobilePlayer(
    uris: string[],
    startIndex?: number,
    rotate180?: boolean,
    playbackRate?: number
  ): Promise<AndroidPlayerState>;
  controlMobilePlayer(
    action: 'play' | 'pause' | 'seek' | 'select' | 'release',
    options?: {
      seekMs?: number;
      clipIndex?: number;
      playbackRate?: number;
      rotate180?: boolean;
    }
  ): Promise<AndroidPlayerState>;
  startMobileAnalysisService(
    title?: string,
    progressPct?: number
  ): Promise<AndroidDeviceGuardStatus>;
  updateMobileAnalysisService(
    title: string,
    progressPct: number,
    goals: number,
    fps: number
  ): Promise<AndroidDeviceGuardStatus>;
  stopMobileAnalysisService(): Promise<AndroidDeviceGuardStatus>;
  extractAndroid720pFrames(
    uri: string,
    intervalMs?: number,
    maxFrames?: number,
    rotate180?: boolean
  ): Promise<AndroidExtract720pResult>;
  getAndroidDeviceGuardStatus(): Promise<AndroidDeviceGuardStatus>;
  loadPersistedSettings(): Promise<PersistedSettings>;
  savePersistedSettings(settings: PersistedSettings): Promise<PersistedSettings>;
  deleteSession(sessionId: string): Promise<SessionSummary[]>;
  saveRimMarkSet(sessionId: string, rimMarkSet: RimMarkSet): Promise<SessionDetail>;
  saveReviewState(sessionId: string, reviewState: ReviewState): Promise<SessionDetail>;
  renamePlayerGroup(
    sessionId: string,
    playerId: string,
    newName: string
  ): Promise<SessionDetail>;
  runShooterGrouping(sessionId: string): Promise<SessionDetail>;
  reanalyzeSession(
    sessionId: string,
    reuseRimMarks: boolean
  ): Promise<SessionDetail>;
}
