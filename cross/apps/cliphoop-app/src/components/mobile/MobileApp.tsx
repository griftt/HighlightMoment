import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  Camera,
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  ChevronUp,
  Cpu,
  Download,
  Film,
  Globe,
  Grid2x2,
  HardDrive,
  Home,
  List,
  Monitor,
  Pause,
  Play,
  Plus,
  RotateCw,
  Search,
  Settings,
  Share2,
  SlidersHorizontal,
  Sparkles,
  Square,
  Trash2,
  User,
  Users,
  X,
} from 'lucide-react';
import type { AspectRatio, ExportMode } from '../../bridge/types';
import type { useClipHoopStore } from '../../hooks/useClipHoopStore';
import { useI18n } from '../../i18n/I18nContext';
import { CameraGuideModal } from '../shared/CameraGuideModal';
import { CourtPreviewStage } from '../shared/CourtPreviewStage';
import { HoopBrandMark, IOSBrandWordmark } from '../shared/HoopBrandMark';

type IOSPrimaryTab = 'home' | 'games' | 'me';
type IOSRoute =
  | 'splash'
  | 'tabs'
  | 'import'
  | 'analysis'
  | 'workspace'
  | 'review'
  | 'export';

interface MobileAppProps {
  store: ReturnType<typeof useClipHoopStore>;
  skipSplash?: boolean;
  onSwitchToDesktop?: () => void;
}

function formatMMSS(sec: number): string {
  const safe = Math.max(0, Math.floor(sec));
  const m = Math.floor(safe / 60);
  const s = safe % 60;
  return `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
}

function getTimeGreeting(isCN: boolean): string {
  const h = new Date().getHours();
  if (h < 12) return isCN ? '早上好，准备开球。' : 'Good morning, ready to hoop.';
  if (h < 18) return isCN ? '下午好，打场好球。' : 'Good afternoon, great run.';
  return isCN ? '晚上好，打场好球。' : 'Good evening, great run.';
}

function ambientGlowStyle(intensity: number): React.CSSProperties {
  return {
    background: `radial-gradient(92% 48% at 90% 7%, rgba(255,107,26,${(0.78 * intensity).toFixed(2)}) 0%, rgba(214,78,12,${(0.46 * intensity).toFixed(2)}) 36%, rgba(86,30,6,${(0.19 * intensity).toFixed(2)}) 64%, transparent 88%)`,
  };
}

export const MobileApp: React.FC<MobileAppProps> = ({
  store,
  skipSplash = false,
  onSwitchToDesktop,
}) => {
  const { locale, toggleLocale, t } = useI18n();
  const isCN = locale === 'zh-CN';

  const [route, setRoute] = useState<IOSRoute>(skipSplash ? 'tabs' : 'splash');
  const [tab, setTab] = useState<IOSPrimaryTab>('home');
  const [searchQuery, setSearchQuery] = useState('');

  // Sheets & Modals
  const [showCameraGuide, setShowCameraGuide] = useState(false);
  const [showSettingsSheet, setShowSettingsSheet] = useState(false);
  const [showGroupingSheet, setShowGroupingSheet] = useState(false);
  const [iosThemeId, setIosThemeId] = useState<
    'courtOrange' | 'obsidianCyan' | 'royalGold' | 'proMono'
  >('courtOrange');
  const [importCacheMb, setImportCacheMb] = useState<number>(12.4);
  const [confirmClearCache, setConfirmClearCache] = useState(false);
  const [cacheFeedback, setCacheFeedback] = useState<string | null>(null);
  const isAnalyzing = Boolean(
    store.analysisProgress &&
      store.analysisProgress.stage !== 'done' &&
      store.analysisProgress.stage !== 'stopped'
  );

  // Import Pre-flight State (StudioImportSheetView)
  const [presetExpanded, setPresetExpanded] = useState(false);

  // Game Workspace State (GameWorkspaceView)
  const [workspaceLayout, setWorkspaceLayout] = useState<'list' | 'grid'>('list');
  const [workspacePlayerFilter, setWorkspacePlayerFilter] = useState<string>('all');
  const [showDiscarded, setShowDiscarded] = useState(false);

  // TikTok-style ClipReviewView State
  const [clipIndex, setClipIndex] = useState(0);
  const [playbackPct, setPlaybackPct] = useState(0);
  const [reviewSpeed, setReviewSpeed] = useState<0.5 | 1 | 1.5 | 2>(1);
  const [savedClipIds, setSavedClipIds] = useState<Record<string, boolean>>({});
  const pointerStartY = useRef<number | null>(null);

  // Export Highlight Sheet State
  const [exportScope, setExportScope] = useState<ExportMode>('merged');
  const [exportAspect, setExportAspect] = useState<AspectRatio>('original');
  const [exportDone, setExportDone] = useState(false);
  const [exportRunning, setExportRunning] = useState(false);

  // Auto-dismiss Splash after 850ms matching IOSLaunchSplashView
  useEffect(() => {
    if (route !== 'splash') return;
    const timer = setTimeout(() => setRoute('tabs'), 850);
    return () => clearTimeout(timer);
  }, [route]);

  const filteredSessions = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return store.sessions;
    return store.sessions.filter((s) => s.name.toLowerCase().includes(q));
  }, [searchQuery, store.sessions]);

  const latestSession = store.sessions[0] ?? null;
  const activeClips = store.activeSession?.clips ?? [];
  const activePlayers = store.activeSession?.players ?? [];

  const workspaceClips = useMemo(() => {
    return activeClips.filter((c) => {
      if (!showDiscarded && c.verdict === 'excluded') return false;
      if (workspacePlayerFilter !== 'all' && c.playerId !== workspacePlayerFilter) {
        return false;
      }
      return true;
    });
  }, [activeClips, showDiscarded, workspacePlayerFilter]);

  const reviewableClips = useMemo(
    () => activeClips.filter((c) => c.verdict !== 'excluded'),
    [activeClips]
  );

  const safeReviewIdx =
    reviewableClips.length === 0
      ? 0
      : Math.min(clipIndex, reviewableClips.length - 1);
  const currentClip = reviewableClips[safeReviewIdx] ?? null;

  const totalMakesAllGames = useMemo(
    () => store.sessions.reduce((acc, s) => acc + s.goalCount, 0),
    [store.sessions]
  );
  const avgPerGame =
    store.sessions.length > 0
      ? (totalMakesAllGames / store.sessions.length).toFixed(1)
      : '0.0';
  const recentFormBars = useMemo(() => {
    const counts = store.sessions.slice(0, 6).map((s) => s.goalCount);
    while (counts.length < 6) counts.push(0);
    const max = Math.max(1, ...counts);
    return counts.map((v) => ({ value: v, isPeak: v === max && v > 0, pct: v > 0 ? Math.max(22, Math.round((v / max) * 100)) : 0 }));
  }, [store.sessions]);

  const openWorkspace = async (sessionId: string) => {
    await store.loadSessionDetail(sessionId);
    setWorkspacePlayerFilter('all');
    setRoute('workspace');
  };

  const openClipReview = async (sessionId: string, startClipId?: string) => {
    const detail = await store.loadSessionDetail(sessionId);
    const active = detail.clips.filter((c) => c.verdict !== 'excluded');
    const idx = startClipId
      ? Math.max(0, active.findIndex((c) => c.id === startClipId))
      : 0;
    setClipIndex(idx);
    setPlaybackPct(0);
    setRoute('review');
  };

  const openImportFromHome = async () => {
    if (store.importDraft.sources.length === 0) {
      await store.pickSources();
    }
    setRoute('import');
  };

  const handleStartAnalysis = async () => {
    setRoute('analysis');
    await store.startAnalysis();
  };

  const stepReviewClip = (delta: number) => {
    if (reviewableClips.length <= 1) return;
    setClipIndex((prev) =>
      Math.max(0, Math.min(reviewableClips.length - 1, prev + delta))
    );
  };

  const handleDropAndAutoNext = async () => {
    if (!currentClip) return;
    const droppedId = currentClip.id;
    const remaining = reviewableClips.length - 1;
    await store.updateClipVerdict(droppedId, 'excluded');
    setClipIndex((prev) =>
      remaining <= 0 ? 0 : Math.min(prev, remaining - 1)
    );
    store.pushToast(t('mobile.dropped_auto_next'), droppedId);
  };

  const handleShareReview = async () => {
    if (!currentClip) return;
    await store.shareMobileClip(currentClip.id);
    store.pushToast(t('mobile.shared_toast'));
  };

  const handleSaveReview = async () => {
    if (!currentClip) return;
    await store.saveMobileClip(currentClip.id);
    setSavedClipIds((prev) => ({ ...prev, [currentClip.id]: true }));
    store.pushToast(t('mobile.saved_toast'));
  };

  const handleRunMobileExport = async () => {
    setExportRunning(true);
    try {
      await store.runExport(exportScope, exportAspect);
      setExportDone(true);
    } finally {
      setExportRunning(false);
    }
  };

  // =========================================================================
  // 0. COLD LAUNCH SPLASH — 1:1 IOSLaunchSplashView.swift
  // =========================================================================
  if (route === 'splash') {
    return (
      <div
        className="ios-shell"
        data-testid="mobile-splash"
        onClick={() => setRoute('tabs')}
        style={{
          justifyContent: 'space-between',
          alignItems: 'center',
          padding: '64px 24px 28px',
          textAlign: 'center',
        }}
      >
        <div className="ios-ambient-glow" style={ambientGlowStyle(0.92)} />
        <div />
        <div style={{ position: 'relative', zIndex: 2, display: 'grid', justifyItems: 'center' }}>
          <div
            style={{
              width: 92,
              height: 92,
              borderRadius: 24,
              marginBottom: 22,
              display: 'grid',
              placeItems: 'center',
              background:
                'linear-gradient(135deg, rgba(255,107,26,0.32) 0%, rgba(24,17,14,0.88) 100%)',
              border: '1px solid rgba(255,148,82,0.45)',
              boxShadow: '0 12px 24px rgba(255,107,26,0.32)',
            }}
          >
            <HoopBrandMark size={54} />
          </div>
          <div style={{ fontSize: 27, fontWeight: 750, letterSpacing: '-0.4px' }}>
            ClipHoop
          </div>
          <div style={{ fontSize: 15, color: 'var(--ios-text-2)', marginTop: 6 }}>
            {isCN ? '篮球高光自动剪辑' : 'Basketball Highlight Editor'}
          </div>
          <div
            style={{
              width: 48,
              height: 4,
              borderRadius: 99,
              background: 'rgba(255,255,255,0.14)',
              overflow: 'hidden',
              marginTop: 20,
            }}
          >
            <div
              style={{
                width: '55%',
                height: '100%',
                borderRadius: 99,
                background: 'linear-gradient(90deg, #FF6B1A, #FFB878)',
                animation: 'iosShimmerSlide 1.4s ease-in-out infinite',
              }}
            />
          </div>
        </div>
        <div
          className="mono"
          style={{
            position: 'relative',
            zIndex: 2,
            fontSize: 11,
            fontWeight: 600,
            letterSpacing: '1.6px',
            color: 'var(--ios-text-3)',
          }}
        >
          v{store.runtimeInfo?.appVersion ?? '0.1.0'} · ON-DEVICE LOCAL ENGINE
        </div>
      </div>
    );
  }

  // =========================================================================
  // 1. IMPORT PRE-FLIGHT — 1:1 StudioImportSheetView.swift (NO manual rim, NO BYOK)
  // =========================================================================
  if (route === 'import') {
    return (
      <div className="ios-shell" data-testid="mobile-import-page">
        <div className="ios-ambient-glow" style={ambientGlowStyle(0.72)} />
        <div className="ios-scroll" style={{ padding: '0 0 110px' }}>
          {/* Full-Bleed 240px First-Frame Hero */}
          <div
            style={{
              position: 'relative',
              height: 240,
              overflow: 'hidden',
              background:
                'radial-gradient(circle at 52% 38%, rgba(255,107,26,0.22), #100D0B 72%)',
            }}
          >
            <svg
              viewBox="0 0 360 240"
              style={{
                width: '100%',
                height: '100%',
                transform: store.importDraft.rotate180 ? 'rotate(180deg)' : 'none',
                transition: 'transform 340ms ease',
              }}
            >
              <rect x="128" y="34" width="104" height="62" rx="4" fill="rgba(255,255,255,0.05)" stroke="rgba(255,255,255,0.28)" strokeWidth="2" />
              <line x1="158" y1="88" x2="202" y2="88" stroke="#FF6B1A" strokeWidth="4" strokeLinecap="round" />
              <path d="M50 236 Q180 140 310 236" fill="none" stroke="rgba(255,255,255,0.1)" strokeWidth="2" />
            </svg>
            <div
              style={{
                position: 'absolute',
                inset: 0,
                background:
                  'linear-gradient(180deg, rgba(8,7,7,0.55) 0%, rgba(8,7,7,0.12) 44%, #080707 100%)',
              }}
            />

            {/* Top Overlay: Back Circle + Add Clip Capsule */}
            <div
              style={{
                position: 'absolute',
                top: 'calc(12px + env(safe-area-inset-top))',
                left: 14,
                right: 14,
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
              }}
            >
              <button
                type="button"
                className="ios-circle-btn"
                aria-label={t('mobile.back')}
                onClick={() => setRoute('tabs')}
              >
                <ChevronLeft size={18} />
              </button>
              <button
                type="button"
                className="ios-review-pill"
                style={{ height: 34 }}
                onClick={() => void store.pickSources()}
              >
                <Plus size={13} />
                {isCN ? '添加分段' : 'Add Clip'}
              </button>
            </div>

            {/* Bottom Hero Overlay: Analysis Setup + 180° Flip Capsule */}
            <div
              style={{
                position: 'absolute',
                left: 18,
                right: 18,
                bottom: 10,
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'flex-end',
                gap: 10,
              }}
            >
              <div>
                <div style={{ fontSize: 23, fontWeight: 750 }}>
                  {isCN ? '分析设置' : 'Analysis Setup'}
                </div>
                <div className="mono" style={{ fontSize: 12.5, color: 'var(--ios-text-2)' }}>
                  {isCN
                    ? `${store.importDraft.sources.length} 段素材`
                    : `${store.importDraft.sources.length} Segments`}
                </div>
              </div>
              <button
                type="button"
                data-testid="ios-flip-180-btn"
                style={{
                  height: 34,
                  padding: '0 12px',
                  borderRadius: 999,
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: 6,
                  fontSize: 12,
                  fontWeight: 600,
                  background: store.importDraft.rotate180
                    ? 'rgba(255,107,26,0.32)'
                    : 'rgba(255,255,255,0.1)',
                  border: store.importDraft.rotate180
                    ? '1px solid rgba(255,140,66,0.65)'
                    : '1px solid rgba(255,255,255,0.2)',
                }}
                onClick={() =>
                  store.setImportDraft((prev) => ({ ...prev, rotate180: !prev.rotate180 }))
                }
              >
                <RotateCw size={13} />
                {isCN ? '翻转 180°' : 'Flip Video 180°'}
              </button>
            </div>
          </div>

          {/* Form Cards */}
          <div style={{ padding: '8px 18px 0', display: 'grid', gap: 14 }}>
            {/* Session Name */}
            <div className="ios-glass-card" style={{ padding: '4px 12px', display: 'flex', alignItems: 'center', gap: 8 }}>
              <input
                style={{
                  flex: 1,
                  height: 40,
                  background: 'transparent',
                  border: 'none',
                  outline: 'none',
                  fontSize: 14.5,
                  fontWeight: 500,
                }}
                value={store.importDraft.sessionName}
                onChange={(e) =>
                  store.setImportDraft((prev) => ({ ...prev, sessionName: e.target.value }))
                }
                placeholder={t('library.session_name_placeholder')}
              />
            </div>

            {/* Numbered Multi-Segment List (01 / 02) */}
            <div className="ios-glass-card" style={{ padding: 8, display: 'grid', gap: 6 }}>
              {store.importDraft.sources.map((src, idx) => (
                <div
                  key={src.id}
                  style={{
                    padding: 10,
                    borderRadius: 13,
                    background:
                      idx === 0 ? 'var(--ios-glass-hi-fill)' : 'rgba(255,255,255,0.03)',
                    border:
                      idx === 0
                        ? '1px solid var(--ios-glass-hi-border)'
                        : '1px solid var(--ios-hairline)',
                    display: 'grid',
                    gap: 8,
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <span
                      className="mono"
                      style={{
                        width: 22,
                        fontSize: 12,
                        fontWeight: 700,
                        color: idx === 0 ? '#FF8C42' : 'var(--ios-text-3)',
                      }}
                    >
                      {String(idx + 1).padStart(2, '0')}
                    </span>
                    <div style={{ flex: 1, minWidth: 0 }}>
                      <div style={{ fontSize: 13.5, fontWeight: 600, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                        {src.fileName}
                      </div>
                      <div className="mono" style={{ fontSize: 11.5, color: 'var(--ios-text-2)' }}>
                        {formatMMSS(src.rangeStartSec)} – {formatMMSS(src.rangeEndSec)}
                      </div>
                    </div>
                    <button
                      type="button"
                      style={{ padding: 6, color: 'var(--ios-text-3)' }}
                      onClick={() => store.removeSource(src.id)}
                    >
                      <X size={14} />
                    </button>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                    <input
                      type="range"
                      min={0}
                      max={Math.max(1, src.durationSec - 3)}
                      value={src.rangeStartSec}
                      onChange={(e) =>
                        store.setSourceTimeRange(src.id, Number(e.target.value), src.rangeEndSec)
                      }
                      style={{ accentColor: '#FF6B1A' }}
                    />
                    <input
                      type="range"
                      min={3}
                      max={Math.max(3, src.durationSec)}
                      value={src.rangeEndSec}
                      onChange={(e) =>
                        store.setSourceTimeRange(src.id, src.rangeStartSec, Number(e.target.value))
                      }
                      style={{ accentColor: '#FF8C42' }}
                    />
                  </div>
                </div>
              ))}
            </div>

            {/* Expandable Detection Preset Card */}
            <div className="ios-glass-card" style={{ overflow: 'hidden' }}>
              <button
                type="button"
                style={{
                  width: '100%',
                  padding: '13px 14px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  gap: 10,
                }}
                onClick={() => setPresetExpanded((v) => !v)}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: 10, textAlign: 'left' }}>
                  <SlidersHorizontal size={15} color="#FF8C42" />
                  <div>
                    <div style={{ fontSize: 13.5, fontWeight: 650 }}>
                      {isCN ? '本场识别参数' : 'Detection Preset for This Game'}
                    </div>
                    <div className="mono" style={{ fontSize: 11.5, color: 'var(--ios-text-2)', marginTop: 2 }}>
                      {store.importDraft.cameraMode === 'fixed'
                        ? t('settings.camera_mode_fixed')
                        : t('settings.camera_mode_dynamic')}{' '}
                      · {t(`settings.mode_${store.settings.detectionMode}`)} · -
                      {store.settings.leadSec}s/+{store.settings.trailSec}s
                    </div>
                  </div>
                </div>
                <ChevronDown
                  size={15}
                  style={{
                    transform: presetExpanded ? 'rotate(180deg)' : 'none',
                    transition: 'transform 180ms ease',
                  }}
                />
              </button>

              {presetExpanded && (
                <div
                  style={{
                    padding: '0 14px 14px',
                    borderTop: '1px solid var(--ios-hairline)',
                    display: 'grid',
                    gap: 12,
                    paddingTop: 12,
                  }}
                >
                  <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 6 }}>
                    {(['fixed', 'dynamic'] as const).map((cm) => (
                      <button
                        key={cm}
                        type="button"
                        style={{
                          padding: 9,
                          borderRadius: 10,
                          fontSize: 12.5,
                          fontWeight: 600,
                          background:
                            store.importDraft.cameraMode === cm
                              ? 'var(--ios-glass-hi-fill)'
                              : 'rgba(255,255,255,0.05)',
                          border:
                            store.importDraft.cameraMode === cm
                              ? '1px solid var(--ios-glass-hi-border)'
                              : '1px solid var(--ios-hairline)',
                        }}
                        onClick={() =>
                          store.setImportDraft((prev) => ({ ...prev, cameraMode: cm }))
                        }
                      >
                        {cm === 'fixed'
                          ? t('settings.camera_mode_fixed')
                          : t('settings.camera_mode_dynamic')}
                      </button>
                    ))}
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 6 }}>
                    {(['balanced', 'strict'] as const).map((dm) => (
                      <button
                        key={dm}
                        type="button"
                        style={{
                          padding: 8,
                          borderRadius: 10,
                          fontSize: 12,
                          fontWeight: 600,
                          background:
                            store.settings.detectionMode === dm
                              ? 'var(--ios-glass-hi-fill)'
                              : 'rgba(255,255,255,0.05)',
                          border:
                            store.settings.detectionMode === dm
                              ? '1px solid var(--ios-glass-hi-border)'
                              : '1px solid var(--ios-hairline)',
                        }}
                        onClick={() =>
                          store.setSettings((prev) => ({ ...prev, detectionMode: dm }))
                        }
                      >
                        {t(`settings.mode_${dm}`)}
                      </button>
                    ))}
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
                    <label style={{ fontSize: 11, display: 'grid', gap: 4 }}>
                      <span>{t('settings.lead_time')}: <strong className="mono" style={{ color: '#FF8C42' }}>{store.settings.leadSec}s</strong></span>
                      <input
                        type="range"
                        min={0.5}
                        max={10}
                        step={0.5}
                        value={store.settings.leadSec}
                        onChange={(e) =>
                          store.setSettings((p) => ({ ...p, leadSec: Number(e.target.value) }))
                        }
                        style={{ accentColor: '#FF6B1A' }}
                      />
                    </label>
                    <label style={{ fontSize: 11, display: 'grid', gap: 4 }}>
                      <span>{t('settings.trail_time')}: <strong className="mono" style={{ color: '#FF8C42' }}>{store.settings.trailSec}s</strong></span>
                      <input
                        type="range"
                        min={0.5}
                        max={10}
                        step={0.5}
                        value={store.settings.trailSec}
                        onChange={(e) =>
                          store.setSettings((p) => ({ ...p, trailSec: Number(e.target.value) }))
                        }
                        style={{ accentColor: '#FF6B1A' }}
                      />
                    </label>
                  </div>
                </div>
              )}
            </div>

            {store.importDraft.sources.length > 1 && (
              <label className="ios-glass-card" style={{ padding: 14, display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 10 }}>
                <div>
                  <div style={{ fontSize: 13.5, fontWeight: 650 }}>{t('import.same_game_toggle')}</div>
                  <div style={{ fontSize: 11.5, color: 'var(--ios-text-2)', marginTop: 2 }}>
                    {t('import.same_game_desc')}
                  </div>
                </div>
                <input
                  type="checkbox"
                  checked={store.importDraft.mergeAsSameGame}
                  onChange={(e) =>
                    store.setImportDraft((p) => ({ ...p, mergeAsSameGame: e.target.checked }))
                  }
                />
              </label>
            )}
          </div>
        </div>

        {/* Sticky Pure White Primary Pill: Detect Goals */}
        <div
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            zIndex: 10,
            padding: '20px 18px calc(16px + env(safe-area-inset-bottom))',
            background:
              'linear-gradient(180deg, transparent 0%, rgba(8,7,7,0.92) 38%, #080707 100%)',
          }}
        >
          <button
            type="button"
            className="ios-btn-primary"
            style={{ width: '100%' }}
            onClick={() => void handleStartAnalysis()}
          >
            <Sparkles size={16} />
            {isCN ? '开始识别进球' : 'Detect Goals'}
          </button>
        </div>
      </div>
    );
  }

  // =========================================================================
  // 2. LIVE ANALYSIS — 1:1 StudioAnalysisProgressView.swift (Ring + FPS + Last 3)
  // =========================================================================
  if (route === 'analysis') {
    const prog = store.analysisProgress;
    const pct = Math.round(prog?.progressPct ?? 0);
    const radius = 38;
    const circumference = 2 * Math.PI * radius;
    const dashOffset = circumference * (1 - pct / 100);
    const last3 = (store.activeSession?.clips ?? []).slice(0, 3);

    return (
      <div className="ios-shell" data-testid="mobile-analysis-page">
        <div className="ios-ambient-glow" style={ambientGlowStyle(0.9)} />

        {/* Top Nav Bar */}
        <header
          style={{
            position: 'relative',
            zIndex: 4,
            padding: 'calc(10px + env(safe-area-inset-top)) 16px 8px',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
          }}
        >
          <button
            type="button"
            className="ios-circle-btn"
            aria-label={t('mobile.back')}
            onClick={() => {
              void store.stopAnalysis();
              setRoute('tabs');
            }}
          >
            <ChevronLeft size={18} />
          </button>
          <strong style={{ fontSize: 15 }}>
            {isCN ? '正在分析比赛录像' : 'Analyzing Footage'}
          </strong>
          <span
            className="mono"
            style={{
              padding: '5px 10px',
              borderRadius: 999,
              fontSize: 11.5,
              fontWeight: 600,
              color: '#FFB878',
              background: 'rgba(255,107,26,0.2)',
              border: '0.8px solid var(--ios-glass-hi-border)',
            }}
          >
            {isCN
              ? `第 ${prog?.videoIndex ?? 1}/${prog?.videoTotal ?? 1} 段`
              : `Seg ${prog?.videoIndex ?? 1}/${prog?.videoTotal ?? 1}`}
          </span>
        </header>

        <div className="ios-scroll" style={{ paddingTop: 10, display: 'grid', gap: 16, alignContent: 'start' }}>
          {/* Progress Hero Card (92px Glowing Ring + Telemetry + Live FPS Pill) */}
          <div
            className="ios-glass-card ios-glass-card-hi"
            style={{ padding: 18, display: 'flex', alignItems: 'center', gap: 18 }}
          >
            <div style={{ position: 'relative', width: 92, height: 92, flexShrink: 0 }}>
              <svg width="92" height="92" viewBox="0 0 92 92">
                <circle
                  cx="46"
                  cy="46"
                  r={radius}
                  fill="none"
                  stroke="rgba(255,255,255,0.12)"
                  strokeWidth="9"
                />
                <circle
                  cx="46"
                  cy="46"
                  r={radius}
                  fill="none"
                  stroke="url(#iosRingGrad)"
                  strokeWidth="9"
                  strokeLinecap="round"
                  strokeDasharray={circumference}
                  strokeDashoffset={dashOffset}
                  transform="rotate(-90 46 46)"
                />
                <defs>
                  <linearGradient id="iosRingGrad" x1="0" y1="0" x2="1" y2="1">
                    <stop offset="0%" stopColor="#FF6B1A" />
                    <stop offset="100%" stopColor="#FFB878" />
                  </linearGradient>
                </defs>
              </svg>
              <div
                className="mono"
                style={{
                  position: 'absolute',
                  inset: 0,
                  display: 'grid',
                  placeItems: 'center',
                  fontSize: 22,
                  fontWeight: 750,
                }}
              >
                {pct}%
              </div>
            </div>

            <div style={{ display: 'grid', gap: 6, minWidth: 0 }}>
              <div className="mono" style={{ fontSize: 22, fontWeight: 750 }}>
                {isCN
                  ? `已找到 ${prog?.goalsDetected ?? 0} 个进球`
                  : `${prog?.goalsDetected ?? 0} Goals Found`}
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
                <span style={{ fontSize: 13, fontWeight: 600, color: '#FF8C42' }}>
                  {(prog?.stage ?? 'analyz').toUpperCase()}
                </span>
                <span
                  className="mono"
                  data-testid="mobile-analysis-fps"
                  style={{
                    padding: '3px 8px',
                    borderRadius: 999,
                    fontSize: 11.5,
                    fontWeight: 700,
                    color: '#FFB878',
                    background: 'rgba(255,107,26,0.22)',
                    border: '0.75px solid var(--ios-glass-hi-border)',
                  }}
                >
                  {(prog?.currentFps ?? 0).toFixed(1)} FPS
                </span>
              </div>
              <div className="mono" style={{ fontSize: 11.5, color: 'var(--ios-text-2)' }}>
                {isCN
                  ? `已用 ${(prog?.elapsedSec ?? 0).toFixed(1)}s · 本地离线推理`
                  : `Elapsed ${(prog?.elapsedSec ?? 0).toFixed(1)}s · On-device`}
              </div>
            </div>
          </div>

          {/* Latest Makes (Strictly Latest 3) */}
          <div style={{ display: 'grid', gap: 9 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
              <strong style={{ color: 'rgba(255,255,255,0.88)' }}>
                {isCN ? '最新检出（最近 3 球）' : 'Latest Makes (Last 3)'}
              </strong>
              <span className="mono" style={{ color: 'var(--ios-text-2)' }}>
                {last3.length} / {activeClips.length}
              </span>
            </div>

            {last3.map((clip, idx) => (
              <div
                key={clip.id}
                className={`ios-glass-card ${idx === 0 ? 'ios-glass-card-hi' : ''}`}
                style={{ padding: 10, display: 'flex', alignItems: 'center', gap: 12 }}
              >
                <div
                  style={{
                    width: 80,
                    height: 46,
                    borderRadius: 9,
                    background:
                      'linear-gradient(145deg, rgba(255,107,26,0.24), #120F0E)',
                    display: 'grid',
                    placeItems: 'center',
                    fontSize: 11,
                    fontWeight: 700,
                  }}
                  className="mono"
                >
                  {clip.durationSec.toFixed(1)}s
                </div>
                <div style={{ flex: 1 }}>
                  <div style={{ fontSize: 14, fontWeight: 700 }}>
                    {isCN ? `进球 #${clip.index}` : `Goal #${clip.index}`}
                  </div>
                  <div className="mono" style={{ fontSize: 12, color: 'var(--ios-text-2)' }}>
                    {formatMMSS(clip.sourceTimestampSec)}
                  </div>
                </div>
                <Check size={18} color="#FF8C42" />
              </div>
            ))}
          </div>
        </div>

        {/* Sticky Bottom Controls */}
        <div
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            zIndex: 8,
            padding: '16px 18px calc(16px + env(safe-area-inset-bottom))',
            background:
              'linear-gradient(180deg, transparent 0%, rgba(8,7,7,0.92) 38%, #080707 100%)',
            display: 'grid',
            gap: 10,
          }}
        >
          {prog?.stage === 'done' ? (
            <button
              type="button"
              className="ios-btn-primary"
              style={{ width: '100%' }}
              onClick={() => {
                if (store.activeSessionId) {
                  void openWorkspace(store.activeSessionId);
                } else {
                  setRoute('tabs');
                }
              }}
            >
              {t('summary.btn_review')}
            </button>
          ) : (
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 12 }}>
              <button
                type="button"
                className={store.analysisPaused ? 'ios-btn-primary' : 'ios-btn-secondary'}
                onClick={() => void store.togglePauseAnalysis()}
              >
                {store.analysisPaused ? <Play size={15} /> : <Pause size={15} />}
                {store.analysisPaused ? t('dashboard.resume') : t('dashboard.pause')}
              </button>
              <button
                type="button"
                className="ios-btn-destructive"
                onClick={() => void store.stopAnalysis()}
              >
                <Square size={14} />
                {t('dashboard.terminate')}
              </button>
            </div>
          )}
        </div>
      </div>
    );
  }

  // =========================================================================
  // 3. GAME WORKSPACE — 1:1 GameWorkspaceView.swift
  // =========================================================================
  if (route === 'workspace') {
    const sess = store.activeSession?.summary;
    const excludedCount = activeClips.filter((c) => c.verdict === 'excluded').length;

    return (
      <div className="ios-shell" data-testid="ios-game-workspace">
        <div className="ios-ambient-glow" style={ambientGlowStyle(0.65)} />
        <div className="ios-scroll" style={{ padding: '0 0 124px' }}>
          {/* 216px Full-Bleed Court Hero */}
          <div
            style={{
              position: 'relative',
              height: 216,
              background:
                'radial-gradient(circle at 60% 34%, rgba(255,107,26,0.28), #120E0C 70%)',
              display: 'flex',
              flexDirection: 'column',
              justifyContent: 'space-between',
              padding: 'calc(12px + env(safe-area-inset-top)) 14px 12px',
            }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <button
                type="button"
                className="ios-circle-btn"
                aria-label={t('mobile.back')}
                onClick={() => setRoute('tabs')}
              >
                <ChevronLeft size={18} />
              </button>
              <button
                type="button"
                className="ios-review-pill"
                style={{ height: 34 }}
                onClick={() =>
                  setWorkspaceLayout((m) => (m === 'list' ? 'grid' : 'list'))
                }
              >
                {workspaceLayout === 'list' ? <Grid2x2 size={14} /> : <List size={14} />}
                {workspaceLayout === 'list'
                  ? isCN
                    ? '网格'
                    : 'Grid'
                  : isCN
                    ? '列表'
                    : 'List'}
              </button>
            </div>

            <div style={{ paddingInline: 4 }}>
              <div style={{ fontSize: 24, fontWeight: 750, letterSpacing: '-0.4px' }}>
                {sess?.name}
              </div>
              <div className="mono" style={{ fontSize: 12.5, marginTop: 4, color: 'var(--ios-text-2)' }}>
                <span style={{ color: '#FF8C42', fontWeight: 650 }}>
                  {isCN ? `${sess?.goalCount ?? 0} 保留` : `${sess?.goalCount ?? 0} kept`}
                </span>{' '}
                · {t('library.player_count', sess?.playerCount ?? 0)} ·{' '}
                {formatMMSS(sess?.totalDurationSec ?? 0)}
              </div>
            </div>
          </div>

          <div style={{ padding: '12px 18px 0', display: 'grid', gap: 14 }}>
            {/* In-Page Player Grouping Section */}
            {activePlayers.length === 0 ? (
              <div
                className="ios-glass-card ios-glass-card-hi"
                style={{ padding: 13, display: 'flex', alignItems: 'center', gap: 12 }}
              >
                <span
                  style={{
                    width: 36,
                    height: 36,
                    borderRadius: 10,
                    background: 'rgba(255,107,26,0.22)',
                    color: '#FF8C42',
                    display: 'grid',
                    placeItems: 'center',
                    flexShrink: 0,
                  }}
                >
                  <Users size={17} />
                </span>
                <div style={{ flex: 1 }}>
                  <div style={{ fontSize: 14, fontWeight: 650 }}>
                    {isCN ? '按球员分组' : 'Group by Player'}
                  </div>
                  <div style={{ fontSize: 11.5, color: 'var(--ios-text-2)' }}>
                    {isCN ? '端侧离线识别每位进球人' : 'Identify each shooter on-device'}
                  </div>
                </div>
                <button
                  type="button"
                  style={{
                    height: 32,
                    padding: '0 13px',
                    borderRadius: 999,
                    background: '#FFFFFF',
                    color: '#0B0A0A',
                    fontSize: 12,
                    fontWeight: 700,
                  }}
                  onClick={() => void store.runShooterGrouping()}
                >
                  {isCN ? '分组' : 'Group'}
                </button>
              </div>
            ) : (
              <div style={{ display: 'flex', gap: 8, overflowX: 'auto', paddingBottom: 2 }}>
                <button
                  type="button"
                  style={{
                    height: 32,
                    padding: '0 12px',
                    borderRadius: 999,
                    fontSize: 12,
                    fontWeight: 600,
                    flexShrink: 0,
                    background:
                      workspacePlayerFilter === 'all'
                        ? 'rgba(255,107,26,0.24)'
                        : 'var(--ios-glass-fill)',
                    border:
                      workspacePlayerFilter === 'all'
                        ? '1px solid rgba(255,140,66,0.6)'
                        : '1px solid var(--ios-glass-border)',
                  }}
                  onClick={() => setWorkspacePlayerFilter('all')}
                >
                  {t('results.group_all')} · {reviewableClips.length}
                </button>
                {activePlayers.map((p) => (
                  <button
                    key={p.id}
                    type="button"
                    style={{
                      height: 32,
                      padding: '0 12px',
                      borderRadius: 999,
                      fontSize: 12,
                      fontWeight: 600,
                      flexShrink: 0,
                      background:
                        workspacePlayerFilter === p.id
                          ? 'rgba(255,107,26,0.24)'
                          : 'var(--ios-glass-fill)',
                      border:
                        workspacePlayerFilter === p.id
                          ? '1px solid rgba(255,140,66,0.6)'
                          : '1px solid var(--ios-glass-border)',
                    }}
                    onClick={() =>
                      setWorkspacePlayerFilter(
                        workspacePlayerFilter === p.id ? 'all' : p.id
                      )
                    }
                  >
                    {p.name} · {p.clipCount}
                  </button>
                ))}
                <button
                  type="button"
                  style={{
                    height: 32,
                    padding: '0 12px',
                    borderRadius: 999,
                    fontSize: 12,
                    fontWeight: 600,
                    flexShrink: 0,
                    color: '#FF8C42',
                    border: '1px solid var(--ios-glass-hi-border)',
                  }}
                  onClick={() => setShowGroupingSheet(true)}
                >
                  {isCN ? '管理' : 'Manage'}
                </button>
              </div>
            )}

            {/* 01~NN Smoked-Glass Clip List or 2-Col Grid */}
            {workspaceLayout === 'list' ? (
              <div className="ios-glass-card" style={{ padding: 6, display: 'grid', gap: 3 }}>
                {workspaceClips.map((clip, idx) => {
                  const owner = activePlayers.find((p) => p.id === clip.playerId);
                  return (
                    <div
                      key={clip.id}
                      style={{
                        padding: '8px 10px',
                        borderRadius: 12,
                        display: 'flex',
                        alignItems: 'center',
                        gap: 10,
                        opacity: clip.verdict === 'excluded' ? 0.48 : 1,
                        background:
                          idx === 0 ? 'var(--ios-glass-hi-fill)' : 'transparent',
                        border:
                          idx === 0
                            ? '1px solid var(--ios-glass-hi-border)'
                            : '1px solid transparent',
                      }}
                    >
                      <button
                        type="button"
                        style={{ flex: 1, display: 'flex', alignItems: 'center', gap: 10, textAlign: 'left' }}
                        onClick={() => {
                          if (sess) void openClipReview(sess.id, clip.id);
                        }}
                      >
                        <span
                          className="mono"
                          style={{
                            width: 20,
                            fontSize: 12,
                            fontWeight: 700,
                            color: idx === 0 ? '#FF8C42' : 'var(--ios-text-3)',
                          }}
                        >
                          {String(clip.index).padStart(2, '0')}
                        </span>
                        <div
                          style={{
                            width: 48,
                            height: 30,
                            borderRadius: 7,
                            background:
                              'linear-gradient(145deg, rgba(255,107,26,0.28), #141110)',
                            border: '0.75px solid rgba(255,255,255,0.16)',
                            flexShrink: 0,
                          }}
                        />
                        <div style={{ flex: 1, minWidth: 0 }}>
                          <div style={{ fontSize: 13.5, fontWeight: 650 }}>
                            {isCN ? `进球 #${clip.index}` : `Goal #${clip.index}`}{' '}
                            {owner && (
                              <span style={{ fontSize: 11.5, color: '#FFB878', fontWeight: 500 }}>
                                · {owner.name}
                              </span>
                            )}
                          </div>
                          <div className="mono" style={{ fontSize: 11.5, color: 'var(--ios-text-2)' }}>
                            {formatMMSS(clip.sourceTimestampSec)} · {clip.durationSec.toFixed(1)}s
                          </div>
                        </div>
                      </button>

                      <button
                        type="button"
                        aria-label={t('mobile.action_share')}
                        style={{
                          width: 30,
                          height: 30,
                          borderRadius: 999,
                          background: 'rgba(255,255,255,0.1)',
                          border: '0.8px solid rgba(255,255,255,0.18)',
                          display: 'grid',
                          placeItems: 'center',
                        }}
                        onClick={() => {
                          void store.shareMobileClip(clip.id);
                          store.pushToast(t('mobile.shared_toast'));
                        }}
                      >
                        <Share2 size={13} />
                      </button>
                    </div>
                  );
                })}
              </div>
            ) : (
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
                {workspaceClips.map((clip) => (
                  <button
                    key={clip.id}
                    type="button"
                    className="ios-glass-card"
                    style={{ overflow: 'hidden', textAlign: 'left' }}
                    onClick={() => {
                      if (sess) void openClipReview(sess.id, clip.id);
                    }}
                  >
                    <div
                      style={{
                        height: 88,
                        padding: 8,
                        background:
                          'linear-gradient(155deg, rgba(255,107,26,0.24), #110F0E)',
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'flex-start',
                      }}
                    >
                      <span className="badge mono" style={{ background: 'rgba(8,7,7,0.7)' }}>
                        #{clip.index}
                      </span>
                      <span className="badge mono" style={{ background: 'rgba(8,7,7,0.7)' }}>
                        {clip.durationSec.toFixed(0)}s
                      </span>
                    </div>
                    <div style={{ padding: 10 }}>
                      <div className="mono" style={{ fontSize: 12, fontWeight: 650 }}>
                        {formatMMSS(clip.sourceTimestampSec)}
                      </div>
                      <div style={{ fontSize: 10.5, color: 'var(--ios-text-2)', marginTop: 2 }}>
                        {clip.title}
                      </div>
                    </div>
                  </button>
                ))}
              </div>
            )}

            {excludedCount > 0 && (
              <button
                type="button"
                style={{ fontSize: 12.5, color: 'var(--ios-text-2)', padding: 6 }}
                onClick={() => setShowDiscarded((v) => !v)}
              >
                {showDiscarded
                  ? isCN
                    ? `隐藏已剔除 (${excludedCount})`
                    : `Hide Discarded (${excludedCount})`
                  : isCN
                    ? `查看已剔除 (${excludedCount})`
                    : `Show Discarded (${excludedCount})`}
              </button>
            )}
          </div>
        </div>

        {/* Sticky Bottom Pure White Export CTA */}
        <div
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            zIndex: 8,
            padding: '18px 18px calc(14px + env(safe-area-inset-bottom))',
            background:
              'linear-gradient(180deg, transparent 0%, rgba(8,7,7,0.92) 38%, #080707 100%)',
            textAlign: 'center',
            display: 'grid',
            gap: 6,
          }}
        >
          <button
            type="button"
            className="ios-btn-primary"
            style={{ width: '100%' }}
            onClick={() => {
              setExportDone(false);
              setRoute('export');
            }}
          >
            {isCN
              ? `导出整场高光 (${reviewableClips.length})`
              : `Export Full Game (${reviewableClips.length})`}
          </button>
          <div style={{ fontSize: 11, color: 'var(--ios-text-3)' }}>
            {isCN ? '原画高清导出 · 完成后一键转发' : 'Original HD export · 1-tap share when done'}
          </div>
        </div>

        {/* Shooter Grouping Modal Sheet */}
        {showGroupingSheet && (
          <div className="modal-backdrop" onClick={() => setShowGroupingSheet(false)}>
            <div
              className="ios-glass-card"
              onClick={(e) => e.stopPropagation()}
              style={{
                width: 'min(420px, 92vw)',
                padding: 18,
                background: '#131110',
                display: 'grid',
                gap: 12,
              }}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <strong style={{ fontSize: 16 }}>{isCN ? '球员分组' : 'Players'}</strong>
                <button type="button" onClick={() => setShowGroupingSheet(false)} style={{ color: '#FF8C42', fontWeight: 700, fontSize: 13 }}>
                  {t('common.done')}
                </button>
              </div>
              <button
                type="button"
                className="ios-btn-primary"
                style={{ minHeight: 40, fontSize: 13.5 }}
                onClick={() => void store.runShooterGrouping()}
              >
                <Sparkles size={14} />
                {t('results.regroup_shooters')}
              </button>
              <div style={{ display: 'grid', gap: 8 }}>
                {activePlayers.map((p) => (
                  <div
                    key={p.id}
                    className="ios-glass-card"
                    style={{ padding: '10px 12px', display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
                  >
                    <span style={{ fontWeight: 600, fontSize: 14 }}>{p.name}</span>
                    <span className="mono" style={{ fontSize: 12, color: '#FFB878' }}>
                      {p.clipCount} clips
                    </span>
                  </div>
                ))}
              </div>
            </div>
          </div>
        )}
      </div>
    );
  }

  // =========================================================================
  // 4. TIKTOK-STYLE VERTICAL CLIP REVIEW — 1:1 ClipReviewView.swift
  // =========================================================================
  if (route === 'review') {
    const owner = activePlayers.find((p) => p.id === currentClip?.playerId);
    const isSaved = currentClip ? Boolean(savedClipIds[currentClip.id]) : false;

    return (
      <div
        className="ios-review-shell"
        data-testid="mobile-swipe-review"
        onPointerDown={(e) => {
          pointerStartY.current = e.clientY;
        }}
        onPointerUp={(e) => {
          if (pointerStartY.current === null) return;
          const dy = e.clientY - pointerStartY.current;
          pointerStartY.current = null;
          if (dy < -40) stepReviewClip(1);
          else if (dy > 40) stepReviewClip(-1);
        }}
        onWheel={(e) => {
          if (e.deltaY > 24) stepReviewClip(1);
          else if (e.deltaY < -24) stepReviewClip(-1);
        }}
      >
        <div className="ios-ambient-glow" style={ambientGlowStyle(0.3)} />

        {/* Top Floating HUD: Back Circle + Center Counter/Player Pill + Speed Pill */}
        <div className="ios-review-top-hud">
          <button
            type="button"
            className="ios-circle-btn"
            aria-label={t('mobile.back')}
            onClick={() => setRoute('tabs')}
          >
            <ChevronLeft size={18} />
          </button>

          <div className="ios-review-pill mono">
            <span>
              {reviewableClips.length > 0
                ? `${safeReviewIdx + 1} / ${reviewableClips.length}`
                : '0 / 0'}
            </span>
            {currentClip && (
              <span style={{ color: 'var(--ios-text-2)' }}>
                · {formatMMSS(currentClip.sourceTimestampSec)}
              </span>
            )}
            {owner && (
              <span style={{ color: '#FF8C42', fontWeight: 700 }}>· {owner.name}</span>
            )}
          </div>

          <button
            type="button"
            className="ios-review-pill mono"
            style={{ minWidth: 44, justifyContent: 'center' }}
            onClick={() =>
              setReviewSpeed((r) => (r === 0.5 ? 1 : r === 1 ? 1.5 : r === 1.5 ? 2 : 0.5))
            }
          >
            {reviewSpeed}x
          </button>
        </div>

        {/* Full-Screen Stage */}
        {currentClip ? (
          <>
            <CourtPreviewStage
              clip={currentClip}
              rotated180={store.activeSession?.summary.rotated180}
              compact
              onProgressChange={setPlaybackPct}
            />

            {/* Right-Side Translucent 2-Char Action Rail (46x46 circles: 剔除 / 转发 / 保存) */}
            <div className="ios-review-rail">
              <button
                type="button"
                className="ios-rail-action"
                data-testid="swipe-drop-btn"
                onClick={() => void handleDropAndAutoNext()}
              >
                <span className="ios-rail-circle">
                  <Trash2 size={18} color="#FFFFFF" />
                </span>
                <span>{t('mobile.action_drop')}</span>
              </button>

              <button
                type="button"
                className="ios-rail-action"
                data-testid="swipe-share-btn"
                onClick={() => void handleShareReview()}
              >
                <span
                  className="ios-rail-circle"
                  style={{
                    background: 'rgba(255,107,26,0.22)',
                    borderColor: 'rgba(255,140,66,0.56)',
                  }}
                >
                  <Share2 size={18} color="#FFB878" />
                </span>
                <span>{t('mobile.action_share')}</span>
              </button>

              <button
                type="button"
                className="ios-rail-action"
                data-testid="swipe-save-btn"
                onClick={() => void handleSaveReview()}
              >
                <span
                  className="ios-rail-circle"
                  style={
                    isSaved
                      ? {
                          background: 'rgba(52,199,89,0.22)',
                          borderColor: 'rgba(52,199,89,0.5)',
                        }
                      : undefined
                  }
                >
                  {isSaved ? (
                    <Check size={18} color="#8AF0A8" />
                  ) : (
                    <Download size={18} color="#FFFFFF" />
                  )}
                </span>
                <span>
                  {isSaved
                    ? isCN
                      ? '已存'
                      : 'Saved'
                    : t('mobile.action_save')}
                </span>
              </button>
            </div>

            {/* Bottom Title Overlay + Subtle Prev/Next for Non-Touch Testing */}
            <div
              style={{
                position: 'absolute',
                left: 16,
                right: 78,
                bottom: 'calc(44px + env(safe-area-inset-bottom))',
                zIndex: 15,
                display: 'grid',
                gap: 4,
              }}
            >
              <div
                data-testid="swipe-current-title"
                style={{ fontSize: 15.5, fontWeight: 700, textShadow: '0 1px 4px rgba(0,0,0,0.85)' }}
              >
                {currentClip.title}
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                <span style={{ fontSize: 11.5, color: 'var(--ios-text-2)' }}>
                  {t('mobile.swipe_hint')}
                </span>
                <button
                  type="button"
                  style={{ padding: 2, color: 'var(--ios-text-2)' }}
                  disabled={safeReviewIdx <= 0}
                  onClick={() => stepReviewClip(-1)}
                  aria-label={t('library.prev_clip')}
                >
                  <ChevronUp size={14} />
                </button>
                <button
                  type="button"
                  style={{ padding: 2, color: 'var(--ios-text-2)' }}
                  disabled={safeReviewIdx >= reviewableClips.length - 1}
                  onClick={() => stepReviewClip(1)}
                  aria-label={t('library.next_clip')}
                >
                  <ChevronDown size={14} />
                </button>
              </div>
            </div>

            {/* Bottom Ultra-Slim 3px Scrubber (ClipReviewView.swift) */}
            <div
              className="ios-scrubber-bar"
              data-testid="swipe-hairline-progress"
            >
              <span className="mono" style={{ fontSize: 11, fontWeight: 600, color: 'rgba(255,255,255,0.88)' }}>
                {formatMMSS((playbackPct / 100) * currentClip.durationSec)}
              </span>
              <div className="ios-scrubber-track">
                <div
                  className="ios-scrubber-fill"
                  style={{ width: `${playbackPct}%` }}
                >
                  <span className="ios-scrubber-thumb" />
                </div>
              </div>
              <span className="mono" style={{ fontSize: 11, fontWeight: 600, color: 'rgba(255,255,255,0.62)' }}>
                {formatMMSS(currentClip.durationSec)}
              </span>
            </div>
          </>
        ) : (
          <div style={{ height: '100%', display: 'grid', placeItems: 'center', padding: 28, textAlign: 'center' }}>
            <div style={{ display: 'grid', gap: 12 }}>
              <strong>{t('mobile.all_reviewed_title')}</strong>
              <span style={{ fontSize: 13, color: 'var(--ios-text-2)' }}>
                {t('mobile.all_reviewed_desc')}
              </span>
              <button type="button" className="ios-btn-primary" onClick={() => setRoute('tabs')}>
                {t('mobile.back')}
              </button>
            </div>
          </div>
        )}
      </div>
    );
  }

  // =========================================================================
  // 5. EXPORT HIGHLIGHT SHEET — 1:1 ExportHighlightSheet.swift
  // =========================================================================
  if (route === 'export') {
    const sess = store.activeSession?.summary;
    return (
      <div className="ios-shell" data-testid="ios-export-sheet">
        <div className="ios-ambient-glow" style={ambientGlowStyle(0.8)} />
        <header
          style={{
            position: 'relative',
            zIndex: 4,
            padding: 'calc(10px + env(safe-area-inset-top)) 14px 8px',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
          }}
        >
          <button
            type="button"
            className="ios-circle-btn"
            disabled={exportRunning}
            aria-label={t('mobile.back')}
            onClick={() => setRoute('workspace')}
          >
            <ChevronLeft size={18} />
          </button>
          <strong style={{ fontSize: 16 }}>
            {isCN ? '导出精彩高光' : 'Export Highlights'}
          </strong>
          <span style={{ width: 36 }} />
        </header>

        <div className="ios-scroll" style={{ paddingTop: 10, display: 'grid', gap: 14, alignContent: 'start' }}>
          {!exportDone ? (
            <>
              <div
                className="ios-glass-card"
                style={{
                  height: 170,
                  overflow: 'hidden',
                  padding: 16,
                  background:
                    'radial-gradient(circle at 60% 30%, rgba(255,107,26,0.28), #110E0D 75%)',
                  display: 'flex',
                  flexDirection: 'column',
                  justifyContent: 'flex-end',
                  gap: 6,
                }}
              >
                <span
                  style={{
                    alignSelf: 'flex-start',
                    padding: '3px 9px',
                    borderRadius: 999,
                    fontSize: 10.5,
                    fontWeight: 700,
                    color: '#FFB878',
                    background: 'rgba(255,107,26,0.24)',
                  }}
                >
                  {exportAspect === 'original'
                    ? isCN
                      ? '原画高清 · 无裁剪'
                      : 'Original HD · Uncropped'
                    : isCN
                      ? '9:16 竖屏 · 篮筐锚点'
                      : '9:16 Vertical · Rim Anchor'}
                </span>
                <div style={{ fontSize: 19, fontWeight: 750 }}>{sess?.name}</div>
              </div>

              <div className="ios-glass-card" style={{ padding: 14, display: 'grid', gap: 10 }}>
                <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 6 }}>
                  {(
                    [
                      ['single', t('library.export_single')],
                      ['merged', t('library.export_merged')],
                      ['perPlayer', t('library.export_per_player')],
                    ] as const
                  ).map(([k, lbl]) => (
                    <button
                      key={k}
                      type="button"
                      style={{
                        padding: '8px 4px',
                        borderRadius: 10,
                        fontSize: 12,
                        fontWeight: 600,
                        background:
                          exportScope === k
                            ? 'var(--ios-glass-hi-fill)'
                            : 'rgba(255,255,255,0.05)',
                        border:
                          exportScope === k
                            ? '1px solid var(--ios-glass-hi-border)'
                            : '1px solid var(--ios-hairline)',
                      }}
                      onClick={() => setExportScope(k)}
                    >
                      {lbl}
                    </button>
                  ))}
                </div>

                <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 6 }}>
                  {(
                    [
                      ['original', isCN ? '原画比例' : 'Original HD'],
                      ['vertical9x16', isCN ? '9:16 竖屏' : '9:16 Vertical'],
                    ] as const
                  ).map(([k, lbl]) => (
                    <button
                      key={k}
                      type="button"
                      style={{
                        padding: 8,
                        borderRadius: 10,
                        fontSize: 12,
                        fontWeight: 600,
                        background:
                          exportAspect === k
                            ? 'var(--ios-glass-hi-fill)'
                            : 'rgba(255,255,255,0.05)',
                        border:
                          exportAspect === k
                            ? '1px solid var(--ios-glass-hi-border)'
                            : '1px solid var(--ios-hairline)',
                      }}
                      onClick={() => setExportAspect(k)}
                    >
                      {lbl}
                    </button>
                  ))}
                </div>
              </div>
            </>
          ) : (
            <>
              <div className="ios-glass-card ios-glass-card-hi" style={{ padding: 24, textAlign: 'center', display: 'grid', justifyItems: 'center', gap: 10 }}>
                <div
                  style={{
                    width: 60,
                    height: 60,
                    borderRadius: 999,
                    background: 'rgba(255,107,26,0.18)',
                    border: '2.5px solid #FF6B1A',
                    boxShadow: '0 0 14px rgba(255,107,26,0.45)',
                    display: 'grid',
                    placeItems: 'center',
                  }}
                >
                  <Check size={26} color="#FFFFFF" />
                </div>
                <div style={{ fontSize: 20, fontWeight: 750 }}>
                  {isCN ? '已保存到系统相册' : 'Saved to Photo Library'}
                </div>
                <div className="mono" style={{ fontSize: 13, color: 'var(--ios-text-2)' }}>
                  {reviewableClips.length} clips
                </div>
              </div>

              <div className="ios-glass-card" style={{ padding: 14, display: 'grid', gap: 12 }}>
                <strong style={{ fontSize: 13.5 }}>
                  {isCN ? '转发给球友' : 'Share with Teammates'}
                </strong>
                <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 10 }}>
                  {[
                    [isCN ? '微信' : 'WeChat', 'rgba(15,184,128,0.32)'],
                    [isCN ? '抖音' : 'Douyin', 'rgba(255,255,255,0.08)'],
                    [isCN ? '快传' : 'Nearby', 'rgba(59,130,246,0.32)'],
                    [isCN ? '更多' : 'More', 'rgba(255,107,26,0.32)'],
                  ].map(([lbl, bg]) => (
                    <button
                      key={lbl}
                      type="button"
                      style={{ display: 'grid', justifyItems: 'center', gap: 6 }}
                      onClick={() => store.pushToast(t('mobile.shared_toast'))}
                    >
                      <span
                        style={{
                          width: 46,
                          height: 46,
                          borderRadius: 14,
                          background: bg,
                          border: '0.8px solid rgba(255,255,255,0.18)',
                          display: 'grid',
                          placeItems: 'center',
                        }}
                      >
                        <Share2 size={17} />
                      </span>
                      <span style={{ fontSize: 11 }}>{lbl}</span>
                    </button>
                  ))}
                </div>
              </div>
            </>
          )}
        </div>

        <div
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            zIndex: 8,
            padding: '18px 18px calc(16px + env(safe-area-inset-bottom))',
            background:
              'linear-gradient(180deg, transparent 0%, rgba(8,7,7,0.92) 38%, #080707 100%)',
          }}
        >
          <button
            type="button"
            className="ios-btn-primary"
            style={{ width: '100%' }}
            disabled={exportRunning}
            onClick={() => {
              if (exportDone) {
                setRoute('tabs');
                setTab('games');
              } else {
                void handleRunMobileExport();
              }
            }}
          >
            {exportDone
              ? isCN
                ? '返回高光列表'
                : 'Back to Highlights'
              : isCN
                ? '导出并保存到相册'
                : 'Export & Save to Photos'}
          </button>
        </div>
      </div>
    );
  }

  // =========================================================================
  // 6. PRIMARY 3-TAB SHELL — Home / Highlights / Me + 60px Floating Dock
  // =========================================================================
  return (
    <div className="ios-shell" data-testid="mobile-shell">
      <div className="ios-ambient-glow" style={ambientGlowStyle(1.0)} />

      <div className="ios-scroll">
        {/* TAB 1: HOME (HomeTabView.swift — Sole Import Entry) */}
        {tab === 'home' && (
          <div style={{ display: 'grid', gap: 15 }}>
            {/* Top Bar */}
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <IOSBrandWordmark text="CLIPHOOP" />
              <div style={{ display: 'flex', gap: 8 }}>
                {onSwitchToDesktop && (
                  <button
                    type="button"
                    className="ios-circle-btn"
                    title={t('desktop.viewport_desktop')}
                    onClick={onSwitchToDesktop}
                  >
                    <Monitor size={15} />
                  </button>
                )}
                <button
                  type="button"
                  className="ios-circle-btn"
                  data-testid="ios-home-guide-btn"
                  aria-label={isCN ? '拍摄指南' : 'Shooting Guide'}
                  onClick={() => setShowCameraGuide(true)}
                >
                  <Camera size={16} />
                </button>
              </div>
            </div>

            {/* Greeting */}
            <div style={{ display: 'grid', gap: 4 }}>
              <h1 style={{ margin: 0, fontSize: 26, fontWeight: 750, letterSpacing: '-0.4px' }}>
                {getTimeGreeting(isCN)}
              </h1>
              <div style={{ fontSize: 13.5, color: 'var(--ios-text-2)' }}>
                {isCN
                  ? '从整场录像里自动留住每一记关键进球。'
                  : 'Keep every clutch bucket from your full-game footage.'}
              </div>
            </div>

            {/* Featured Latest Game Hero Card OR 1:1 HomeTabView.swift First-Run Empty Hero (16:10.2, maxHeight 240) */}
            {latestSession ? (
              <button
                type="button"
                data-testid="ios-featured-hero"
                onClick={() => void openClipReview(latestSession.id)}
                style={{
                  position: 'relative',
                  width: '100%',
                  aspectRatio: '16 / 10.2',
                  maxHeight: 240,
                  minHeight: 196,
                  borderRadius: 20,
                  overflow: 'hidden',
                  border: '1px solid rgba(255,255,255,0.16)',
                  background:
                    'radial-gradient(circle at 72% 28%, rgba(255,107,26,0.34), #130F0D 66%)',
                  display: 'flex',
                  alignItems: 'flex-end',
                  justifyContent: 'space-between',
                  padding: '0 16px 15px',
                  textAlign: 'left',
                }}
              >
                <div style={{ display: 'grid', gap: 3, zIndex: 1 }}>
                  <span style={{ fontSize: 10.5, fontWeight: 750, letterSpacing: '1px', color: '#FF8C42' }}>
                    {isCN ? '最近一场' : 'LATEST GAME'}
                  </span>
                  <div style={{ fontSize: 20, fontWeight: 750, color: '#F8F6F4' }}>
                    {latestSession.name}
                  </div>
                  <div className="mono" style={{ fontSize: 12, color: 'var(--ios-text-2)' }}>
                    {isCN
                      ? `${latestSession.goalCount} 球 · ${latestSession.playerCount} 人 · ${formatMMSS(latestSession.totalDurationSec)}`
                      : `${latestSession.goalCount} kept · ${latestSession.playerCount} players · ${formatMMSS(latestSession.totalDurationSec)}`}
                  </div>
                </div>
                <span
                  style={{
                    width: 36,
                    height: 36,
                    borderRadius: 999,
                    background: 'rgba(255,255,255,0.12)',
                    border: '1px solid rgba(255,255,255,0.22)',
                    display: 'grid',
                    placeItems: 'center',
                    flexShrink: 0,
                  }}
                >
                  <Play size={14} fill="#FFFFFF" />
                </span>
              </button>
            ) : (
              <div
                data-testid="ios-first-run-hero"
                style={{
                  position: 'relative',
                  width: '100%',
                  aspectRatio: '16 / 10.2',
                  maxHeight: 240,
                  minHeight: 196,
                  borderRadius: 20,
                  overflow: 'hidden',
                  border: '1px solid rgba(255,255,255,0.16)',
                  background: '#120E0C',
                  display: 'flex',
                  flexDirection: 'column',
                  justifyContent: 'flex-end',
                  textAlign: 'left',
                }}
              >
                {/* Warm Orange Top-Right Radial Glow (1:1 HomeTabView.swift firstRunHeroCard) */}
                <div
                  style={{
                    position: 'absolute',
                    inset: 0,
                    background:
                      'radial-gradient(210px 180px at 78% 22%, rgba(255,107,26,0.34), transparent 72%)',
                    pointerEvents: 'none',
                  }}
                />
                {/* Centered Brand Mark offset upward -24px */}
                <div
                  style={{
                    position: 'absolute',
                    inset: 0,
                    display: 'grid',
                    placeItems: 'center',
                    transform: 'translateY(-24px)',
                    pointerEvents: 'none',
                  }}
                >
                  <HoopBrandMark size={62} />
                </div>
                {/* Bottom Obsidian Scrim */}
                <div
                  style={{
                    position: 'absolute',
                    inset: 0,
                    background:
                      'linear-gradient(180deg, transparent 36%, rgba(8,7,7,0.92) 100%)',
                    pointerEvents: 'none',
                  }}
                />
                {/* Bottom-Left Headline & Subheadline */}
                <div style={{ position: 'relative', zIndex: 1, padding: 16, display: 'grid', gap: 5 }}>
                  <div style={{ fontSize: 20, fontWeight: 750, color: '#F8F6F4', lineHeight: 1.2 }}>
                    {isCN ? '打完球，集锦自动就位' : 'Every Make, Ready to Share'}
                  </div>
                  <div
                    style={{
                      fontSize: 12.5,
                      color: 'var(--ios-text-2)',
                      lineHeight: 1.45,
                      display: '-webkit-box',
                      WebkitLineClamp: 2,
                      WebkitBoxOrient: 'vertical',
                      overflow: 'hidden',
                    }}
                  >
                    {isCN
                      ? '导入球场录像，自动抓出每一球，按球员一键生成个人集锦。'
                      : 'Import game footage to automatically clip every bucket and build reels by player.'}
                  </div>
                </div>
              </div>
            )}

            {/* Shortcut Tiles (1:1 HomeTabView.swift: 2-col HStack when games exist, full-width Shooting Guide w/ chevron when 0 games) */}
            {store.sessions.length > 0 ? (
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
                <button
                  type="button"
                  className="ios-glass-card"
                  style={{
                    padding: 13,
                    borderRadius: 16,
                    textAlign: 'left',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 10,
                    minHeight: 60,
                  }}
                  onClick={() => setTab('games')}
                >
                  <Film size={17} color="rgba(255,255,255,0.88)" style={{ flexShrink: 0 }} />
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontSize: 13.5, fontWeight: 650 }}>
                      {isCN ? '全部场次' : 'All Games'}
                    </div>
                    <div className="mono" style={{ fontSize: 11.5, color: 'var(--ios-text-2)', marginTop: 2 }}>
                      {isCN ? `${store.sessions.length} 场` : `${store.sessions.length} Games`}
                    </div>
                  </div>
                </button>
                <button
                  type="button"
                  className="ios-glass-card"
                  style={{
                    padding: 13,
                    borderRadius: 16,
                    textAlign: 'left',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 10,
                    minHeight: 60,
                  }}
                  onClick={() => setShowCameraGuide(true)}
                >
                  <Camera size={17} color="#FF8C42" style={{ flexShrink: 0 }} />
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontSize: 13.5, fontWeight: 650 }}>
                      {isCN ? '拍摄指南' : 'Shooting Guide'}
                    </div>
                    <div style={{ fontSize: 11.5, color: 'var(--ios-text-2)', marginTop: 2 }}>
                      {isCN ? '机位与 1080p/4K' : '1080p/4K & Angles'}
                    </div>
                  </div>
                </button>
              </div>
            ) : (
              <button
                type="button"
                className="ios-glass-card"
                data-testid="ios-empty-guide-tile"
                style={{
                  padding: 13,
                  borderRadius: 16,
                  textAlign: 'left',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 10,
                  minHeight: 60,
                }}
                onClick={() => setShowCameraGuide(true)}
              >
                <Camera size={18} color="#FF8C42" style={{ flexShrink: 0 }} />
                <div style={{ flex: 1, minWidth: 0 }}>
                  <div style={{ fontSize: 13.5, fontWeight: 650 }}>
                    {isCN ? '拍摄指南' : 'Shooting Guide'}
                  </div>
                  <div style={{ fontSize: 11.5, color: 'var(--ios-text-2)', marginTop: 2 }}>
                    {isCN ? '机位与 1080p/4K' : '1080p/4K & Angles'}
                  </div>
                </div>
                <ChevronRight size={14} color="var(--ios-text-3)" />
              </button>
            )}

            {/* Sole Import Entry Pure White Primary Pill */}
            <button
              type="button"
              className="ios-btn-primary"
              data-testid="mobile-single-import-cta"
              style={{ width: '100%' }}
              onClick={() => void openImportFromHome()}
            >
              <Plus size={17} />
              {t('mobile.home_import_cta')}
            </button>
          </div>
        )}

        {/* TAB 2: HIGHLIGHTS / 高光 (HighlightsGamesTabView.swift — Search + 16:9 Cards, NO Import) */}
        {tab === 'games' && (
          <div style={{ display: 'grid', gap: 14 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <IOSBrandWordmark text="HIGHLIGHTS" />
              <span className="mono" style={{ fontSize: 12, color: 'var(--ios-text-2)' }}>
                {isCN ? `${store.sessions.length} 场` : `${store.sessions.length} Games`}
              </span>
            </div>

            <div>
              <h1 style={{ margin: 0, fontSize: 26, fontWeight: 750, letterSpacing: '-0.4px' }}>
                {isCN ? '比赛高光' : 'Highlight Games'}
              </h1>
              <div style={{ fontSize: 13, color: 'var(--ios-text-2)', marginTop: 4 }}>
                {isCN
                  ? '点开任意一场球局，按球员筛选或导出集锦。'
                  : 'Tap any game to filter by player or export reels.'}
              </div>
            </div>

            {/* Smoked-Glass Name Search Bar */}
            <div
              style={{
                height: 42,
                padding: '0 12px',
                borderRadius: 14,
                display: 'flex',
                alignItems: 'center',
                gap: 8,
                background: 'rgba(255,255,255,0.07)',
                border: searchQuery
                  ? '1px solid var(--ios-glass-hi-border)'
                  : '1px solid var(--ios-glass-border)',
              }}
            >
              <Search size={14} color="rgba(248,240,234,0.45)" />
              <input
                style={{
                  flex: 1,
                  background: 'transparent',
                  border: 'none',
                  outline: 'none',
                  fontSize: 13.5,
                  color: '#F8F6F4',
                }}
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                placeholder={t('mobile.home_search_placeholder')}
              />
              {searchQuery && (
                <button type="button" onClick={() => setSearchQuery('')}>
                  <X size={14} color="rgba(248,240,234,0.55)" />
                </button>
              )}
            </div>

            {/* Cinematic 16:9 Game Cards / Empty Library & Search States (1:1 HighlightsGamesTabView.swift) */}
            {store.sessions.length === 0 ? (
              <div
                className="ios-glass-card"
                data-testid="ios-games-empty-card"
                style={{
                  padding: 24,
                  borderRadius: 20,
                  display: 'grid',
                  justifyItems: 'center',
                  textAlign: 'center',
                  gap: 12,
                }}
              >
                <HoopBrandMark size={48} />
                <strong style={{ fontSize: 16 }}>
                  {isCN ? '暂无精彩集锦' : 'No Highlights Yet'}
                </strong>
                <div style={{ fontSize: 13, color: 'var(--ios-text-2)', lineHeight: 1.5 }}>
                  {isCN
                    ? '前往「首页」导入你的第一场篮球录像。'
                    : 'Import your first basketball game from Home to get started.'}
                </div>
                <button
                  type="button"
                  className="ios-btn-secondary"
                  style={{ minHeight: 38, paddingInline: 18, fontSize: 13 }}
                  onClick={() => setTab('home')}
                >
                  {t('mobile.tab_home')}
                </button>
              </div>
            ) : filteredSessions.length === 0 ? (
              <div
                className="ios-glass-card"
                style={{
                  padding: 24,
                  borderRadius: 18,
                  display: 'grid',
                  justifyItems: 'center',
                  textAlign: 'center',
                  gap: 10,
                }}
              >
                <Search size={24} color="var(--ios-text-3)" />
                <div style={{ fontSize: 13, color: 'var(--ios-text-2)' }}>
                  {isCN
                    ? `未找到包含「${searchQuery.trim()}」的比赛`
                    : `No games matching "${searchQuery.trim()}"`}
                </div>
              </div>
            ) : (
            <div style={{ display: 'grid', gap: 14 }}>
              {filteredSessions.map((sess) => (
                <button
                  key={sess.id}
                  type="button"
                  className="ios-glass-card"
                  style={{ overflow: 'hidden', textAlign: 'left', borderRadius: 20 }}
                  onClick={() => void openWorkspace(sess.id)}
                >
                  <div
                    style={{
                      position: 'relative',
                      aspectRatio: '16 / 9',
                      background:
                        'radial-gradient(circle at 65% 32%, rgba(255,107,26,0.3), #110E0D 72%)',
                      display: 'flex',
                      alignItems: 'flex-end',
                      padding: 12,
                    }}
                  >
                    <span
                      className="mono"
                      style={{
                        padding: '5px 10px',
                        borderRadius: 999,
                        fontSize: 11.5,
                        fontWeight: 650,
                        background: 'rgba(8,7,7,0.56)',
                        border: '0.75px solid rgba(255,255,255,0.18)',
                      }}
                    >
                      🏀 {sess.goalCount} {isCN ? '球' : 'kept'} · {formatMMSS(sess.totalDurationSec)}
                    </span>
                  </div>
                  <div
                    style={{
                      padding: '12px 14px',
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      gap: 10,
                    }}
                  >
                    <div style={{ minWidth: 0 }}>
                      <div style={{ fontSize: 16, fontWeight: 700, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                        {sess.name}
                      </div>
                      <div style={{ fontSize: 12, color: 'var(--ios-text-2)', marginTop: 3 }}>
                        {sess.createdAt} · {t('library.player_count', sess.playerCount)}
                      </div>
                    </div>
                    <span
                      style={{
                        padding: '4px 9px',
                        borderRadius: 999,
                        fontSize: 11,
                        fontWeight: 650,
                        color: '#FF8C42',
                        background: 'rgba(255,107,26,0.16)',
                        border: '0.75px solid var(--ios-glass-hi-border)',
                        flexShrink: 0,
                      }}
                    >
                      {sess.playerCount > 0
                        ? `${sess.playerCount} ${isCN ? '人' : 'players'}`
                        : isCN
                          ? '球员分组'
                          : 'Group Players'}
                    </span>
                  </div>
                </button>
              ))}
            </div>
            )}
          </div>
        )}

        {/* TAB 3: ME / 我的 (MeTabView.swift — Flagship Animated Stats Hero + V1 Founding + 4 Grouped Rows) */}
        {tab === 'me' && (
          <div style={{ display: 'grid', gap: 14 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <IOSBrandWordmark text="MY COURT" />
              <button
                type="button"
                className="ios-circle-btn"
                aria-label={t('nav.settings')}
                onClick={() => setShowSettingsSheet(true)}
              >
                <Settings size={16} />
              </button>
            </div>

            {/* Flagship Animated Basketball Stats Hero Card (r=22) */}
            <div
              data-testid="ios-me-stats-hero"
              style={{
                position: 'relative',
                padding: 18,
                borderRadius: 22,
                overflow: 'hidden',
                background:
                  'linear-gradient(225deg, rgba(255,107,26,0.18) 0%, rgba(255,255,255,0.05) 46%, rgba(8,7,7,0.5) 100%)',
                border: '1px solid rgba(255,140,66,0.42)',
                boxShadow: '0 10px 20px rgba(255,107,26,0.12)',
                display: 'grid',
                gap: 16,
              }}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-end', gap: 12 }}>
                <div>
                  <div style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
                    <span style={{ width: 6, height: 6, borderRadius: 99, background: '#FF6B1A', boxShadow: '0 0 6px #FF6B1A' }} />
                    <span style={{ fontSize: 11.5, fontWeight: 700, letterSpacing: '0.6px', color: '#FFB878' }}>
                      {isCN ? '累计进球' : 'TOTAL MAKES'}
                    </span>
                  </div>
                  <div style={{ display: 'flex', alignItems: 'baseline', gap: 6, marginTop: 4 }}>
                    <span
                      className="mono"
                      style={{
                        fontSize: 50,
                        fontWeight: 800,
                        letterSpacing: '-1.4px',
                        lineHeight: 1,
                        textShadow: '0 4px 14px rgba(255,107,26,0.3)',
                      }}
                    >
                      {totalMakesAllGames}
                    </span>
                    <span style={{ fontSize: 14, fontWeight: 600, color: 'var(--ios-text-2)' }}>
                      {isCN ? '球' : 'goals'}
                    </span>
                  </div>
                </div>

                {/* RECENT FORM 6-Bar Mini Chart */}
                <div style={{ display: 'grid', gap: 6, justifyItems: 'end' }}>
                  <span style={{ fontSize: 10, fontWeight: 650, letterSpacing: '0.5px', color: 'var(--ios-text-3)' }}>
                    {isCN ? '近期状态' : 'RECENT FORM'}
                  </span>
                  <div style={{ display: 'flex', alignItems: 'flex-end', gap: 6, height: 52 }}>
                    {recentFormBars.map((bar, idx) => (
                      <div
                        key={idx}
                        style={{
                          width: 11,
                          height: bar.value > 0 ? `${bar.pct}%` : 10,
                          borderRadius: 4,
                          background: bar.isPeak
                            ? 'linear-gradient(180deg, #FFB878 0%, #FF6B1A 55%, #D64E0C 100%)'
                            : bar.value > 0
                              ? 'linear-gradient(180deg, rgba(255,140,66,0.88), rgba(214,78,12,0.52))'
                              : 'rgba(255,255,255,0.08)',
                          boxShadow: bar.isPeak ? '0 2px 6px rgba(255,107,26,0.55)' : 'none',
                        }}
                      />
                    ))}
                  </div>
                </div>
              </div>

              <div style={{ height: 1, background: 'linear-gradient(90deg, rgba(255,255,255,0.04), rgba(255,255,255,0.14), rgba(255,255,255,0.04))' }} />

              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', textAlign: 'center' }}>
                <div>
                  <div className="mono" style={{ fontSize: 15, fontWeight: 750 }}>{store.sessions.length}</div>
                  <div style={{ fontSize: 11, color: 'var(--ios-text-3)', marginTop: 2 }}>{isCN ? '场次' : 'Games'}</div>
                </div>
                <div style={{ borderLeft: '1px solid rgba(255,255,255,0.1)', borderRight: '1px solid rgba(255,255,255,0.1)' }}>
                  <div className="mono" style={{ fontSize: 15, fontWeight: 750, color: '#FFB878' }}>{avgPerGame} /g</div>
                  <div style={{ fontSize: 11, color: 'var(--ios-text-3)', marginTop: 2 }}>{isCN ? '场均' : 'Avg / Game'}</div>
                </div>
                <div>
                  <div className="mono" style={{ fontSize: 15, fontWeight: 750 }}>{store.lastExportOutcomes.length}</div>
                  <div style={{ fontSize: 11, color: 'var(--ios-text-3)', marginTop: 2 }}>{isCN ? '集锦' : 'Reels'}</div>
                </div>
              </div>
            </div>

            {/* 1-Line V1 Founding Free Badge Strip */}
            <div
              className="ios-glass-card ios-glass-card-hi"
              style={{ padding: 14, display: 'flex', alignItems: 'center', gap: 10 }}
            >
              <Sparkles size={15} color="#FF8C42" />
              <strong style={{ fontSize: 14.5, flex: 1 }}>
                {isCN ? 'V1 创始免费公测' : 'V1 Founding'}
              </strong>
              <span
                style={{
                  padding: '4px 9px',
                  borderRadius: 999,
                  fontSize: 11,
                  fontWeight: 700,
                  color: '#FFB878',
                  background: 'rgba(255,107,26,0.22)',
                  border: '0.75px solid rgba(255,140,66,0.36)',
                }}
              >
                {isCN ? '免费' : 'Free'}
              </span>
              <span
                style={{
                  width: 19,
                  height: 19,
                  borderRadius: 999,
                  background: '#FF6B1A',
                  display: 'grid',
                  placeItems: 'center',
                }}
              >
                <Check size={10} color="#FFFFFF" />
              </span>
            </div>

            {/* Minimal 4-Row Smoked-Glass Grouped Actions Card */}
            <div className="ios-glass-card" style={{ overflow: 'hidden' }}>
              {[
                {
                  icon: <SlidersHorizontal size={16} color="rgba(255,255,255,0.84)" />,
                  label: isCN ? '识别参数' : 'Detection',
                  value: `${store.settings.cameraMode === 'fixed' ? t('settings.camera_mode_fixed') : t('settings.camera_mode_dynamic')} · ${t(`settings.mode_${store.settings.detectionMode}`)}`,
                  onClick: () => setShowSettingsSheet(true),
                },
                {
                  icon: <Camera size={16} color="#FF8C42" />,
                  label: isCN ? '拍摄指南' : 'Shooting Guide',
                  value: '1080p / 4K',
                  onClick: () => setShowCameraGuide(true),
                },
                {
                  icon: <Globe size={16} color="rgba(255,255,255,0.84)" />,
                  label: t('mobile.me_language_section'),
                  value: locale === 'en' ? 'English' : '简体中文',
                  onClick: toggleLocale,
                },
                {
                  icon: <Trash2 size={16} color="rgba(255,255,255,0.84)" />,
                  label: isCN ? '清理缓存' : 'Clear Cache',
                  value: importCacheMb > 0 ? `${importCacheMb.toFixed(1)} MB` : '0 B',
                  onClick: () => {
                    const freed = importCacheMb;
                    setImportCacheMb(0);
                    store.pushToast(
                      isCN
                        ? `已释放 ${freed > 0 ? `${freed.toFixed(1)} MB` : '0 B'} 临时缓存`
                        : `Freed ${freed > 0 ? `${freed.toFixed(1)} MB` : '0 B'} cache`
                    );
                  },
                },
              ].map((row, idx) => (
                <button
                  key={row.label}
                  type="button"
                  onClick={row.onClick}
                  style={{
                    width: '100%',
                    minHeight: 52,
                    padding: '0 16px',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 12,
                    borderTop: idx > 0 ? '1px solid var(--ios-hairline)' : 'none',
                  }}
                >
                  {row.icon}
                  <span style={{ flex: 1, textAlign: 'left', fontSize: 14.5, fontWeight: 550 }}>
                    {row.label}
                  </span>
                  <span style={{ fontSize: 13, color: 'var(--ios-text-2)' }}>
                    {row.value}
                  </span>
                  <ChevronRight size={13} color="var(--ios-text-3)" />
                </button>
              ))}
            </div>

            <div className="mono" style={{ textAlign: 'center', fontSize: 12, color: 'var(--ios-text-3)', paddingTop: 4 }}>
              v{store.runtimeInfo?.appVersion ?? '0.1.0'}
            </div>
          </div>
        )}
      </div>

      {/* 3-Tab Floating Smoked-Glass Capsule Dock (IOSFloatingTabDock, 60px) */}
      <nav className="ios-tab-dock" aria-label="Primary Tabs" data-testid="ios-floating-tab-dock">
        <button
          type="button"
          className={`ios-tab-item ${tab === 'home' ? 'active' : ''}`}
          onClick={() => setTab('home')}
        >
          <Home size={19} />
          <span>{t('mobile.tab_home')}</span>
        </button>
        <button
          type="button"
          className={`ios-tab-item ${tab === 'games' ? 'active' : ''}`}
          onClick={() => setTab('games')}
        >
          <Film size={19} />
          <span>{isCN ? '高光' : 'Highlights'}</span>
        </button>
        <button
          type="button"
          className={`ios-tab-item ${tab === 'me' ? 'active' : ''}`}
          onClick={() => setTab('me')}
        >
          <User size={19} />
          <span>{t('mobile.tab_me')}</span>
        </button>
      </nav>

      {/* iOS Camera & Quality Guide Sheet */}
      {showCameraGuide && (
        <CameraGuideModal variant="ios" onClose={() => setShowCameraGuide(false)} />
      )}

      {/* 1:1 Replica of iOS IOSSettingsView.swift (Full-height Secondary Page inside Phone Frame) */}
      {showSettingsSheet && (
        <div
          className="ios-shell"
          data-testid="ios-settings-view"
          style={{ position: 'absolute', inset: 0, zIndex: 45 }}
        >
          <div className="ios-ambient-glow" style={ambientGlowStyle(0.75)} />

          {/* Standard iOS Top Navigation Bar with 36px Back Circle + Centered Title + Done */}
          <header
            style={{
              position: 'relative',
              zIndex: 2,
              padding: 'calc(12px + env(safe-area-inset-top)) 16px 12px',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: 10,
              borderBottom: '1px solid var(--ios-hairline)',
              background: 'rgba(8,7,7,0.72)',
              backdropFilter: 'blur(20px)',
            }}
          >
            <button
              type="button"
              className="ios-circle-btn"
              aria-label={t('mobile.back')}
              onClick={() => {
                setConfirmClearCache(false);
                setShowSettingsSheet(false);
              }}
            >
              <ChevronLeft size={17} />
            </button>
            <strong style={{ fontSize: 16.5, fontWeight: 700, color: '#F8F6F4' }}>
              {t('nav.settings')}
            </strong>
            <button
              type="button"
              data-testid="ios-settings-done-btn"
              style={{
                color: '#FF8C42',
                fontWeight: 700,
                fontSize: 14,
                padding: '6px 8px',
              }}
              onClick={() => {
                setConfirmClearCache(false);
                setShowSettingsSheet(false);
              }}
            >
              {t('common.done')}
            </button>
          </header>

          {/* Inset-Grouped Scrollable Settings Sections */}
          <div
            className="ios-scroll"
            style={{
              padding: '16px 16px 40px',
              display: 'grid',
              gap: 18,
              alignContent: 'start',
            }}
          >
            {/* SECTION 1: Appearance & Language */}
            <div style={{ display: 'grid', gap: 8 }}>
              <div className="ios-settings-section-title">
                {isCN ? '外观与语言' : 'Appearance & Language'}
              </div>
              <div className="ios-glass-card" style={{ padding: 14, display: 'grid', gap: 14 }}>
                {/* Language Segmented Control */}
                <div style={{ display: 'grid', gap: 8 }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                    <span style={{ fontSize: 14, fontWeight: 600 }}>
                      {isCN ? '界面语言' : 'Language'}
                    </span>
                    <span style={{ fontSize: 12, color: 'var(--ios-text-2)' }}>
                      {locale === 'zh-CN' ? '简体中文' : 'English'}
                    </span>
                  </div>
                  <div className="ios-segmented" style={{ gridTemplateColumns: '1fr 1fr' }}>
                    <button
                      type="button"
                      className={`ios-segmented-btn ${locale === 'zh-CN' ? 'active' : ''}`}
                      onClick={() => {
                        if (locale !== 'zh-CN') toggleLocale();
                      }}
                    >
                      简体中文
                    </button>
                    <button
                      type="button"
                      className={`ios-segmented-btn ${locale === 'en' ? 'active' : ''}`}
                      onClick={() => {
                        if (locale !== 'en') toggleLocale();
                      }}
                    >
                      English
                    </button>
                  </div>
                </div>

                <div style={{ height: 1, background: 'var(--ios-hairline)' }} />

                {/* 4 Color Theme Swatches (matches IOSSettingsView themeDotButton) */}
                <div style={{ display: 'grid', gap: 10 }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                    <span style={{ fontSize: 14, fontWeight: 600 }}>
                      {isCN ? '主题配色' : 'Color Theme'}
                    </span>
                    <span style={{ fontSize: 12, color: 'var(--ios-text-2)' }}>
                      {iosThemeId === 'courtOrange'
                        ? isCN
                          ? '球馆炽橙'
                          : 'Court Orange'
                        : iosThemeId === 'obsidianCyan'
                          ? isCN
                            ? '夜场电青'
                            : 'Electric Cyan'
                          : iosThemeId === 'royalGold'
                            ? isCN
                              ? '紫金王朝'
                              : 'Royal Gold'
                            : isCN
                              ? '静谧黑棚'
                              : 'Pro Mono'}
                    </span>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 8 }}>
                    {(
                      [
                        { id: 'courtOrange', color: '#FF6B1A', zh: '球馆炽橙', en: 'Court' },
                        { id: 'obsidianCyan', color: '#00D9FF', zh: '夜场电青', en: 'Cyan' },
                        { id: 'royalGold', color: '#F5B82E', zh: '紫金王朝', en: 'Gold' },
                        { id: 'proMono', color: '#B0B8C8', zh: '静谧黑棚', en: 'Mono' },
                      ] as const
                    ).map((item) => {
                      const active = iosThemeId === item.id;
                      return (
                        <button
                          key={item.id}
                          type="button"
                          onClick={() => setIosThemeId(item.id)}
                          style={{
                            display: 'grid',
                            justifyItems: 'center',
                            gap: 5,
                            padding: '4px 0',
                          }}
                        >
                          <span
                            style={{
                              width: 34,
                              height: 34,
                              borderRadius: 999,
                              display: 'grid',
                              placeItems: 'center',
                              border: active
                                ? `2px solid ${item.color}`
                                : '1px solid transparent',
                            }}
                          >
                            <span
                              style={{
                                width: 24,
                                height: 24,
                                borderRadius: 999,
                                background: item.color,
                                display: 'grid',
                                placeItems: 'center',
                              }}
                            >
                              {active && <Check size={12} color="#080707" strokeWidth={3} />}
                            </span>
                          </span>
                          <span
                            style={{
                              fontSize: 10.5,
                              fontWeight: active ? 650 : 450,
                              color: active ? '#F8F6F4' : 'var(--ios-text-2)',
                            }}
                          >
                            {isCN ? item.zh : item.en}
                          </span>
                        </button>
                      );
                    })}
                  </div>
                </div>
              </div>
            </div>

            {/* SECTION 2: Detection & Clipping (1:1 IOSSettingsView.swift, strictly 2 modes: Balanced / Strict) */}
            <div style={{ display: 'grid', gap: 8 }}>
              <div className="ios-settings-section-title">
                {isCN ? '检测与剪辑' : 'Detection & Clipping'}
              </div>
              <div className="ios-glass-card" style={{ padding: 14, display: 'grid', gap: 14 }}>
                {/* Default Camera Mode */}
                <div style={{ display: 'grid', gap: 8 }}>
                  <span style={{ fontSize: 14, fontWeight: 600 }}>
                    {isCN ? '默认机位模式' : 'Default Camera Mode'}
                  </span>
                  <div className="ios-segmented" style={{ gridTemplateColumns: '1fr 1fr' }}>
                    {(['fixed', 'dynamic'] as const).map((cm) => (
                      <button
                        key={cm}
                        type="button"
                        data-testid={`ios-settings-camera-${cm}`}
                        className={`ios-segmented-btn ${store.settings.cameraMode === cm ? 'active' : ''}`}
                        onClick={() =>
                          store.setSettings((prev) => ({ ...prev, cameraMode: cm }))
                        }
                      >
                        {cm === 'fixed'
                          ? t('settings.camera_mode_fixed')
                          : t('settings.camera_mode_dynamic')}
                      </button>
                    ))}
                  </div>
                  <div style={{ fontSize: 11.5, color: 'var(--ios-text-2)', lineHeight: 1.45 }}>
                    {store.settings.cameraMode === 'dynamic'
                      ? isCN
                        ? '逐帧追踪篮筐，适合手持追拍、摇镜及角度变化场景。'
                        : 'Tracks the rim every frame to handle panning, handheld footage, and angle changes.'
                      : isCN
                        ? '开局校准后锁定篮筐位置，适合三脚架或围网固定机位。'
                        : 'Locks onto the rim after initial calibration. Best for tripods and fence mounts.'}
                  </div>
                </div>

                <div style={{ height: 1, background: 'var(--ios-hairline)' }} />

                {/* Detection Sensitivity — STRICTLY 2 Tiers: Balanced & Strict */}
                <div style={{ display: 'grid', gap: 8 }}>
                  <span style={{ fontSize: 14, fontWeight: 600 }}>
                    {isCN ? '检测灵敏度' : 'Detection Sensitivity'}
                  </span>
                  <div className="ios-segmented" style={{ gridTemplateColumns: '1fr 1fr' }}>
                    {(['balanced', 'strict'] as const).map((dm) => (
                      <button
                        key={dm}
                        type="button"
                        data-testid={`ios-detection-mode-${dm}`}
                        className={`ios-segmented-btn ${store.settings.detectionMode === dm ? 'active' : ''}`}
                        onClick={() =>
                          store.setSettings((prev) => ({ ...prev, detectionMode: dm }))
                        }
                      >
                        {t(`settings.mode_${dm}`)}
                      </button>
                    ))}
                  </div>
                  <div style={{ fontSize: 11.5, color: 'var(--ios-text-2)', lineHeight: 1.45 }}>
                    {t(`settings.mode_${store.settings.detectionMode}_desc`)}
                  </div>
                </div>

                <div style={{ height: 1, background: 'var(--ios-hairline)' }} />

                {/* Lead Time Slider (0.0s - 10.0s, step 0.5s) */}
                <label style={{ display: 'grid', gap: 6 }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                    <span style={{ fontSize: 13.5, fontWeight: 600 }}>
                      {isCN ? '前置保留（进球前）' : 'Lead Time (Before Goal)'}
                    </span>
                    <span className="mono" style={{ fontSize: 13, fontWeight: 700, color: '#FF8C42' }}>
                      {isCN
                        ? `${store.settings.leadSec.toFixed(1)} 秒`
                        : `${store.settings.leadSec.toFixed(1)}s`}
                    </span>
                  </div>
                  <input
                    type="range"
                    min={0}
                    max={10}
                    step={0.5}
                    value={store.settings.leadSec}
                    onChange={(e) =>
                      store.setSettings((prev) => ({
                        ...prev,
                        leadSec: Number(e.target.value),
                      }))
                    }
                    style={{ accentColor: '#FF6B1A', width: '100%' }}
                  />
                </label>

                {/* Trail Time Slider (0.0s - 10.0s, step 0.5s) */}
                <label style={{ display: 'grid', gap: 6 }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                    <span style={{ fontSize: 13.5, fontWeight: 600 }}>
                      {isCN ? '后置保留（进球后）' : 'Trail Time (After Goal)'}
                    </span>
                    <span className="mono" style={{ fontSize: 13, fontWeight: 700, color: '#FF8C42' }}>
                      {isCN
                        ? `${store.settings.trailSec.toFixed(1)} 秒`
                        : `${store.settings.trailSec.toFixed(1)}s`}
                    </span>
                  </div>
                  <input
                    type="range"
                    min={0}
                    max={10}
                    step={0.5}
                    value={store.settings.trailSec}
                    onChange={(e) =>
                      store.setSettings((prev) => ({
                        ...prev,
                        trailSec: Number(e.target.value),
                      }))
                    }
                    style={{ accentColor: '#FF6B1A', width: '100%' }}
                  />
                </label>
              </div>
            </div>

            {/* SECTION 3: Storage & Bundled Offline Models */}
            <div style={{ display: 'grid', gap: 8 }}>
              <div className="ios-settings-section-title">
                {isCN ? '存储空间与本地模型' : 'Storage & On-Device Models'}
              </div>
              <div className="ios-glass-card" style={{ overflow: 'hidden' }}>
                <div
                  style={{
                    padding: '13px 14px',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: 10,
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <Cpu size={15} color="#30D159" />
                    <div>
                      <div style={{ fontSize: 13.5, fontWeight: 600 }}>
                        {isCN ? '本地内置 AI 模型' : 'Bundled Offline Models'}
                      </div>
                      <div style={{ fontSize: 11, color: 'var(--ios-text-3)', marginTop: 2 }}>
                        YOLO26 · OC-SORT · OSNet
                      </div>
                    </div>
                  </div>
                  <span
                    className="mono"
                    style={{
                      padding: '3px 8px',
                      borderRadius: 999,
                      fontSize: 11,
                      fontWeight: 650,
                      color: '#6EE7B7',
                      background: 'rgba(48,209,89,0.16)',
                    }}
                  >
                    {isCN ? '已内置 · ~48 MB' : 'Ready · ~48 MB'}
                  </span>
                </div>

                <div style={{ height: 1, background: 'var(--ios-hairline)', marginLeft: 40 }} />

                <div
                  style={{
                    padding: '13px 14px',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: 10,
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <HardDrive size={15} color="rgba(255,255,255,0.78)" />
                    <span style={{ fontSize: 13.5, fontWeight: 550 }}>
                      {isCN ? '导入原视频缓存' : 'Imported Video Cache'}
                    </span>
                  </div>
                  <span className="mono" style={{ fontSize: 13, color: 'var(--ios-text-2)' }}>
                    {importCacheMb > 0 ? `${importCacheMb.toFixed(1)} MB` : '0 B'}
                  </span>
                </div>

                <div style={{ height: 1, background: 'var(--ios-hairline)', marginLeft: 40 }} />

                {confirmClearCache ? (
                  <div style={{ padding: 12, display: 'grid', gap: 8, background: 'rgba(255,59,48,0.08)' }}>
                    <div style={{ fontSize: 12, color: 'var(--ios-text-2)', lineHeight: 1.45 }}>
                      {isCN
                        ? '将清理临时导入的原始比赛视频以释放空间，已生成的进球集锦片段会保留。'
                        : 'Removes temporary imported source videos while keeping your exported highlight clips intact.'}
                    </div>
                    <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                      <button
                        type="button"
                        className="ios-btn-secondary"
                        style={{ minHeight: 36, fontSize: 12.5 }}
                        onClick={() => setConfirmClearCache(false)}
                      >
                        {t('common.cancel')}
                      </button>
                      <button
                        type="button"
                        className="ios-btn-destructive"
                        data-testid="ios-confirm-clear-cache-btn"
                        style={{ minHeight: 36, fontSize: 12.5 }}
                        onClick={() => {
                          const freed = importCacheMb;
                          setImportCacheMb(0);
                          setConfirmClearCache(false);
                          setCacheFeedback(
                            isCN
                              ? `已释放 ${freed.toFixed(1)} MB`
                              : `Freed ${freed.toFixed(1)} MB`
                          );
                        }}
                      >
                        {isCN ? '确认清理' : 'Clear'}
                      </button>
                    </div>
                  </div>
                ) : (
                  <button
                    type="button"
                    data-testid="ios-clear-cache-btn"
                    disabled={isAnalyzing || importCacheMb === 0}
                    onClick={() => setConfirmClearCache(true)}
                    style={{
                      width: '100%',
                      padding: '13px 14px',
                      textAlign: 'left',
                      fontSize: 13.5,
                      fontWeight: 600,
                      color:
                        isAnalyzing || importCacheMb === 0
                          ? 'var(--ios-text-3)'
                          : 'var(--ios-red)',
                      opacity: isAnalyzing || importCacheMb === 0 ? 0.55 : 1,
                    }}
                  >
                    {isCN ? '清理导入缓存' : 'Clear Import Cache'}
                  </button>
                )}
              </div>
              {cacheFeedback && (
                <div style={{ fontSize: 11.5, color: '#6EE7B7', paddingInline: 6 }}>
                  {cacheFeedback}
                </div>
              )}
            </div>

            {/* SECTION 4: Shooting Guide Entry */}
            <div style={{ display: 'grid', gap: 8 }}>
              <div className="ios-settings-section-title">
                {isCN ? '拍摄辅助' : 'Shooting Assistance'}
              </div>
              <button
                type="button"
                className="ios-glass-card"
                data-testid="ios-settings-guide-btn"
                onClick={() => setShowCameraGuide(true)}
                style={{
                  width: '100%',
                  padding: '13px 14px',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 10,
                }}
              >
                <Camera size={16} color="#FF8C42" />
                <span style={{ flex: 1, textAlign: 'left', fontSize: 14, fontWeight: 550 }}>
                  {isCN ? '拍摄与画质指南' : 'Camera & Quality Guide'}
                </span>
                <span style={{ fontSize: 12.5, color: 'var(--ios-text-2)' }}>1080p / 4K</span>
                <ChevronRight size={14} color="var(--ios-text-3)" />
              </button>
            </div>

            {/* SECTION 5: About & Privacy (Zero BYOK / Zero Paywall) */}
            <div style={{ display: 'grid', gap: 8 }}>
              <div className="ios-settings-section-title">
                {isCN ? '关于' : 'About'}
              </div>
              <div className="ios-glass-card" style={{ overflow: 'hidden' }}>
                <div
                  style={{
                    padding: '13px 14px',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                  }}
                >
                  <span style={{ fontSize: 14, fontWeight: 600 }}>ClipHoop</span>
                  <span style={{ fontSize: 12.5, fontWeight: 650, color: '#FF8C42' }}>
                    {isCN ? '100% 本地运行 · V1 免费公测' : '100% On-Device · V1 Free'}
                  </span>
                </div>
                <div style={{ height: 1, background: 'var(--ios-hairline)', marginLeft: 14 }} />
                <div
                  style={{
                    padding: '13px 14px',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                  }}
                >
                  <span style={{ fontSize: 14, fontWeight: 550 }}>
                    {isCN ? '版本' : 'Version'}
                  </span>
                  <span className="mono" style={{ fontSize: 13, color: 'var(--ios-text-2)' }}>
                    v{store.runtimeInfo?.appVersion ?? '0.1.0'}
                  </span>
                </div>
              </div>
              <div
                style={{
                  fontSize: 11.5,
                  color: 'var(--ios-text-3)',
                  lineHeight: 1.55,
                  paddingInline: 6,
                }}
              >
                {isCN
                  ? '进球检测、球员分组与集锦导出均在您的设备本地离线完成，不会上传任何视频或画面数据。'
                  : 'All goal detection, player grouping, and video exports run 100% offline on your device. No videos or frames are uploaded.'}
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
