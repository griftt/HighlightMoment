import React, { useEffect, useMemo, useState } from 'react';
import {
  Camera,
  Check,
  ChevronLeft,
  ChevronRight,
  Clock,
  Download,
  Edit3,
  Eye,
  EyeOff,
  Film,
  FolderPlus,
  Keyboard,
  Lock,
  Monitor,
  PanelRight,
  Pause,
  Play,
  Plus,
  Redo2,
  RefreshCw,
  Scissors,
  SlidersHorizontal,
  Smartphone,
  Sparkles,
  Square,
  Undo2,
  UserPlus,
  X,
  Zap,
} from 'lucide-react';
import type { useClipHoopStore } from '../../hooks/useClipHoopStore';
import type { ViewportOverride } from '../../hooks/useViewportMode';
import { useI18n } from '../../i18n/I18nContext';
import { ExportStudioPanel } from '../ExportStudioPanel';
import { ImportWizard } from '../ImportWizard';
import { CameraGuideModal } from '../shared/CameraGuideModal';
import {
  BilliardBallBadge,
  CourtBlueprintWatermark,
} from '../shared/HoopBrandMark';
import { LiveDetectionStage } from '../shared/LiveDetectionStage';
import { VideoCanvasPlayer } from '../VideoCanvasPlayer';

type MacSidebarTab = 'dashboard' | 'results' | 'settings';
type MacThemeId = 'courtOrange' | 'obsidianCyan' | 'royalGold' | 'proMono';
type InspectorTab = 'groups' | 'trim';
type ClipFilter = 'all' | 'pending' | 'excluded' | 'needsReview' | string;

export const MAX_DEFAULT_LATEST_CLIPS = 5;

const MAC_THEMES: Array<{
  id: MacThemeId;
  accent: string;
  bg: string;
  titleKey: string;
  descKey: string;
}> = [
  {
    id: 'courtOrange',
    accent: '#FA8C17',
    bg: '#14161A',
    titleKey: 'theme.court_orange',
    descKey: 'theme.court_orange_desc',
  },
  {
    id: 'obsidianCyan',
    accent: '#0FBDEB',
    bg: '#0E141D',
    titleKey: 'theme.obsidian_cyan',
    descKey: 'theme.obsidian_cyan_desc',
  },
  {
    id: 'royalGold',
    accent: '#F5B814',
    bg: '#161121',
    titleKey: 'theme.royal_gold',
    descKey: 'theme.royal_gold_desc',
  },
  {
    id: 'proMono',
    accent: '#E3A85C',
    bg: '#17171A',
    titleKey: 'theme.pro_mono',
    descKey: 'theme.pro_mono_desc',
  },
];

interface DesktopAppProps {
  store: ReturnType<typeof useClipHoopStore>;
  viewportOverride: ViewportOverride;
  onChangeViewportOverride: (next: ViewportOverride) => void;
}

function getInitials(name: string): string {
  const clean = name.replace(/^#\d+\s*/, '').trim();
  if (!clean) return name.slice(0, 2).toUpperCase();
  return clean.slice(0, 2).toUpperCase();
}

function formatMMSS(sec: number): string {
  const safe = Math.max(0, Math.floor(sec));
  const m = Math.floor(safe / 60);
  const s = safe % 60;
  return `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
}

export const DesktopApp: React.FC<DesktopAppProps> = ({
  store,
  viewportOverride,
  onChangeViewportOverride,
}) => {
  const { locale, setLocale, t } = useI18n();
  const isCN = locale === 'zh-CN';

  // Exact macOS 3-tab navigation (ModernAutoEditorView + ModernSidebar)
  const [sidebarTab, setSidebarTab] = useState<MacSidebarTab>('dashboard');
  const [macTheme, setMacTheme] = useState<MacThemeId>('courtOrange');
  const [matrixBgEnabled, setMatrixBgEnabled] = useState(true);

  // Dashboard sub-states (Idle Dropzone | ImportWizard | ProcessingHUD | Completion)
  const [showImportWizard, setShowImportWizard] = useState(false);
  const [liveVisionEnabled, setLiveVisionEnabled] = useState(true);
  const [goalFlyEnabled, setGoalFlyEnabled] = useState(true);
  const [visionPace, setVisionPace] = useState<'full' | '2x' | '1x'>('full');
  const [showLiveLogs, setShowLiveLogs] = useState(false);

  // Library 2-level flow (SessionListView -> ModernResultsView immersive)
  const [inSessionReview, setInSessionReview] = useState(false);
  const [expandAllSessions, setExpandAllSessions] = useState(false);
  const [selectedClipId, setSelectedClipId] = useState<string | null>(null);
  const [clipFilter, setClipFilter] = useState<ClipFilter>('all');
  const [showAllClips, setShowAllClips] = useState(false);
  const [showInspector, setShowInspector] = useState(true);
  const [inspectorTab, setInspectorTab] = useState<InspectorTab>('groups');

  // Modals & inline editors
  const [showCameraGuide, setShowCameraGuide] = useState(false);
  const [showExportModal, setShowExportModal] = useState(false);
  const [showShortcutTips, setShowShortcutTips] = useState(false);
  const [newPlayerName, setNewPlayerName] = useState('');
  const [editingPlayerId, setEditingPlayerId] = useState<string | null>(null);
  const [editingPlayerName, setEditingPlayerName] = useState('');
  const [mergeSourceId, setMergeSourceId] = useState<string | null>(null);
  const [editingSessionId, setEditingSessionId] = useState<string | null>(null);
  const [editingSessionName, setEditingSessionName] = useState('');

  const isAnalyzing =
    store.analysisProgress !== null &&
    store.analysisProgress.stage !== 'done' &&
    store.analysisProgress.stage !== 'stopped';
  const hasCompletedSummary =
    store.analysisProgress !== null &&
    (store.analysisProgress.stage === 'done' ||
      store.analysisProgress.stage === 'stopped');

  const clips = store.activeSession?.clips ?? [];
  const players = store.activeSession?.players ?? [];

  const filteredClips = useMemo(() => {
    return clips.filter((clip) => {
      if (clipFilter === 'all') return clip.verdict !== 'excluded';
      if (clipFilter === 'pending') return clip.verdict === 'pending';
      if (clipFilter === 'excluded') return clip.verdict === 'excluded';
      if (clipFilter === 'needsReview') {
        return clip.verdict !== 'excluded' && (Boolean(clip.needsReview) || !clip.playerId);
      }
      return clip.verdict !== 'excluded' && clip.playerId === clipFilter;
    });
  }, [clipFilter, clips]);

  // macOS Rule: max 5 latest clip cards by default + expand all toggle
  const latestOrderedClips = useMemo(
    () => [...filteredClips].sort((a, b) => b.index - a.index),
    [filteredClips]
  );
  const visibleClips = showAllClips
    ? latestOrderedClips
    : latestOrderedClips.slice(0, MAX_DEFAULT_LATEST_CLIPS);

  const activeClip =
    filteredClips.find((c) => c.id === selectedClipId) ??
    visibleClips[0] ??
    filteredClips[0] ??
    clips[0] ??
    null;

  // Library Hero Session selection rule (SessionListView.swift):
  // First session with pendingCount > 0, else latest session
  const heroSession = useMemo(
    () =>
      store.sessions.find((s) => s.pendingCount > 0) ??
      store.sessions[0] ??
      null,
    [store.sessions]
  );
  const otherSessions = useMemo(
    () => store.sessions.filter((s) => s.id !== heroSession?.id),
    [heroSession?.id, store.sessions]
  );

  // Immersive collapse: macOS collapses left sidebar inside Session Review Desk
  const sidebarCollapsed = sidebarTab === 'results' && inSessionReview;

  // macOS Desktop Keyboard Shortcuts (ModernResultsView.swift)
  useEffect(() => {
    if (!(sidebarTab === 'results' && inSessionReview)) return;
    const handleKeyDown = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      if (
        target &&
        (target.tagName === 'INPUT' ||
          target.tagName === 'TEXTAREA' ||
          target.isContentEditable)
      ) {
        return;
      }

      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z') {
        e.preventDefault();
        if (e.shiftKey) void store.redoReviewAction();
        else void store.undoReviewAction();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.key === '[') {
        e.preventDefault();
        if (clipFilter !== 'all') setClipFilter('all');
        else setInSessionReview(false);
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'e') {
        e.preventDefault();
        setShowExportModal(true);
        return;
      }
      if (e.key === '?') {
        e.preventDefault();
        setShowShortcutTips((v) => !v);
        return;
      }

      if (!activeClip) return;
      const curIdx = filteredClips.findIndex((c) => c.id === activeClip.id);
      if (e.key === 'ArrowDown' || e.key === 'ArrowRight') {
        e.preventDefault();
        if (curIdx >= 0 && curIdx + 1 < filteredClips.length) {
          setSelectedClipId(filteredClips[curIdx + 1].id);
        }
      } else if (e.key === 'ArrowUp' || e.key === 'ArrowLeft') {
        e.preventDefault();
        if (curIdx > 0) {
          setSelectedClipId(filteredClips[curIdx - 1].id);
        }
      } else if (e.key === 'Enter') {
        e.preventDefault();
        void store.updateClipVerdict(activeClip.id, 'keep');
      } else if (e.key.toLowerCase() === 'x') {
        e.preventDefault();
        void store.updateClipVerdict(
          activeClip.id,
          activeClip.verdict === 'excluded' ? 'keep' : 'excluded'
        );
      } else if (/^[1-9]$/.test(e.key)) {
        const slot = Number(e.key);
        const targetPlayer = players.find((p) => p.slotNumber === slot);
        if (targetPlayer) {
          e.preventDefault();
          void store.assignClipPlayer(activeClip.id, targetPlayer.id);
        }
      }
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [activeClip, clipFilter, filteredClips, inSessionReview, players, sidebarTab, store]);

  const openBrowseAndWizard = async () => {
    await store.pickSources();
    setShowImportWizard(true);
  };

  const enterSessionReview = async (sessionId: string) => {
    await store.loadSessionDetail(sessionId);
    setSelectedClipId(null);
    setClipFilter('all');
    setShowAllClips(false);
    setSidebarTab('results');
    setInSessionReview(true);
  };

  const handleAddPlayer = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newPlayerName.trim()) return;
    await store.createPlayer(newPlayerName.trim(), activeClip?.id ?? null);
    setNewPlayerName('');
  };

  const handleRenamePlayer = async (playerId: string) => {
    if (editingPlayerName.trim()) {
      await store.renamePlayer(playerId, editingPlayerName.trim());
    }
    setEditingPlayerId(null);
    setEditingPlayerName('');
  };

  const handleRenameSession = async (sessionId: string) => {
    if (editingSessionName.trim()) {
      await store.renameSession(sessionId, editingSessionName.trim());
    }
    setEditingSessionId(null);
    setEditingSessionName('');
  };

  const trayItems = (store.activeSession?.clips ?? []).slice(0, MAX_DEFAULT_LATEST_CLIPS);
  const clipTotalDuration = store.settings.leadSec + store.settings.trailSec;

  return (
    <div
      className="mac-shell"
      data-mac-theme={macTheme}
      data-testid="desktop-shell"
    >
      {/* ======================================================
          LEFT SIDEBAR — 1:1 macOS ModernSidebar.swift (240px)
          Auto-collapses inside Session Review Desk (immersive)
          ====================================================== */}
      {!sidebarCollapsed && (
        <aside className="mac-sidebar" data-testid="mac-sidebar">
          {/* Brand Area (padding: 30px 20px 0) */}
          <div
            style={{
              padding: '28px 20px 18px',
              display: 'flex',
              alignItems: 'center',
              gap: 9,
            }}
          >
            <span
              style={{
                width: 28,
                height: 28,
                borderRadius: 999,
                display: 'grid',
                placeItems: 'center',
                background: 'color-mix(in srgb, var(--mac-accent) 18%, transparent)',
                color: 'var(--mac-accent)',
                boxShadow: '0 0 10px color-mix(in srgb, var(--mac-accent) 42%, transparent)',
                fontSize: 16,
              }}
            >
              🏀
            </span>
            <span
              style={{
                fontSize: 20,
                fontWeight: 800,
                fontStyle: 'italic',
                letterSpacing: '-0.02em',
                color: '#FFFFFF',
              }}
            >
              ClipHoop
            </span>
          </div>

          {/* Exact 3 macOS Navigation Items: AI Studio / Library / Settings */}
          <nav
            style={{ padding: '0 12px', display: 'grid', gap: 6 }}
            role="tablist"
            aria-label="Primary Navigation"
          >
            {(
              [
                ['dashboard', Zap, t('nav.studio')],
                ['results', Film, t('nav.library')],
                ['settings', SlidersHorizontal, t('nav.settings')],
              ] as const
            ).map(([key, Icon, label]) => {
              const active = sidebarTab === key;
              return (
                <button
                  key={key}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  data-testid={`mac-nav-${key}`}
                  className={`mac-sidebar-btn ${active ? 'active' : ''}`}
                  onClick={() => {
                    setSidebarTab(key);
                    if (key !== 'results') setInSessionReview(false);
                  }}
                >
                  <Icon
                    size={16}
                    color={active ? 'var(--mac-accent)' : 'rgba(255,255,255,0.62)'}
                  />
                  <span style={{ flex: 1, textAlign: 'left' }}>{label}</span>
                  <span
                    style={{
                      width: 6,
                      height: 6,
                      borderRadius: 999,
                      background: 'var(--mac-accent)',
                      opacity: active ? 1 : 0,
                      transform: active ? 'scale(1)' : 'scale(0.5)',
                      transition: 'all 180ms ease',
                    }}
                  />
                </button>
              );
            })}
          </nav>

          <div style={{ flex: 1 }} />

          {/* Bottom SidebarUpdateBadge + Dev Viewport Switcher */}
          <div style={{ padding: '0 14px 16px', display: 'grid', gap: 10 }}>
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: 6,
                padding: '6px 10px',
                borderRadius: 999,
                background: 'rgba(255,255,255,0.04)',
                border: '1px solid rgba(255,255,255,0.08)',
              }}
            >
              <span className="mono" style={{ fontSize: 10.5, color: 'rgba(255,255,255,0.55)' }}>
                v{store.runtimeInfo?.appVersion ?? '0.1.0'} · {t('beta.badge')}
              </span>
            </div>

            {/* Dev Preview Switcher (Desktop / Mobile) */}
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: '1fr 1fr',
                gap: 4,
                padding: 3,
                borderRadius: 8,
                background: 'rgba(255,255,255,0.04)',
                border: '1px solid rgba(255,255,255,0.07)',
              }}
              title={t('desktop.viewport_preview_label')}
            >
              <button
                type="button"
                aria-label={t('desktop.viewport_desktop')}
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  gap: 5,
                  padding: '5px 6px',
                  borderRadius: 6,
                  fontSize: 11,
                  fontWeight: 600,
                  background:
                    viewportOverride !== 'mobile'
                      ? 'rgba(255,255,255,0.12)'
                      : 'transparent',
                  color:
                    viewportOverride !== 'mobile'
                      ? '#FFFFFF'
                      : 'var(--text-muted)',
                }}
                onClick={() => onChangeViewportOverride('desktop')}
              >
                <Monitor size={12} />
                {isCN ? '桌面' : 'Desktop'}
              </button>
              <button
                type="button"
                aria-label={t('desktop.viewport_mobile')}
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  gap: 5,
                  padding: '5px 6px',
                  borderRadius: 6,
                  fontSize: 11,
                  fontWeight: 600,
                  background:
                    viewportOverride === 'mobile'
                      ? 'rgba(255,255,255,0.12)'
                      : 'transparent',
                  color:
                    viewportOverride === 'mobile'
                      ? '#FFFFFF'
                      : 'var(--text-muted)',
                }}
                onClick={() => onChangeViewportOverride('mobile')}
              >
                <Smartphone size={12} />
                {isCN ? '手机' : 'Mobile'}
              </button>
            </div>
          </div>
        </aside>
      )}

      {/* ======================================================
          MAIN DETAIL CANVAS
          ====================================================== */}
      <main className="mac-detail">
        {/* ====================================================
            TAB 1: AI STUDIO / AI 工作台 (DashboardContent.swift)
            ==================================================== */}
        {sidebarTab === 'dashboard' && (
          <div style={{ flex: 1, overflowY: 'auto', display: 'flex', flexDirection: 'column' }}>
            {showImportWizard ? (
              /* macOS ImportWizardView Shell */
              <div style={{ flex: 1, display: 'flex', flexDirection: 'column' }}>
                <div
                  style={{
                    padding: '16px 26px',
                    background: 'rgba(0,0,0,0.25)',
                    borderBottom: '1px solid rgba(255,255,255,0.08)',
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                  }}
                >
                  <div>
                    <div style={{ fontSize: 20, fontWeight: 700 }}>
                      {t('import.wizard_title')}
                    </div>
                    <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                      {t('import.wizard_subtitle', store.importDraft.sources.length)}
                    </div>
                  </div>
                  <button
                    type="button"
                    className="mac-btn mac-btn-secondary mac-btn-compact"
                    onClick={() => setShowImportWizard(false)}
                  >
                    <ChevronLeft size={14} />
                    {t('import.back_home')}
                  </button>
                </div>

                <div style={{ padding: 24, flex: 1, overflowY: 'auto' }}>
                  <ImportWizard
                    store={store}
                    variant="desktop"
                    onFinishToReview={() => {
                      setShowImportWizard(false);
                      setSidebarTab('results');
                      setInSessionReview(true);
                    }}
                  />
                </div>
              </div>
            ) : isAnalyzing ? (
              /* macOS ProcessingHUD — LiveVisionMonitor + 220px ReviewTrayRail (max 5 cards) */
              <div style={{ padding: '14px 18px 24px', display: 'grid', gap: 12 }}>
                <div
                  className="mac-glass-card"
                  style={{ padding: 14, borderRadius: 18, display: 'grid', gap: 12 }}
                >
                  {/* processingTopBar */}
                  <div
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      gap: 10,
                      flexWrap: 'wrap',
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                      <span
                        className="badge"
                        style={{
                          padding: '5px 11px',
                          borderColor: store.analysisProgress?.rimLocked
                            ? 'rgba(48,209,89,0.34)'
                            : 'rgba(250,140,23,0.34)',
                        }}
                      >
                        <span
                          style={{
                            width: 7,
                            height: 7,
                            borderRadius: 99,
                            background: store.analysisProgress?.rimLocked
                              ? '#30D159'
                              : '#FA8C17',
                          }}
                        />
                        {store.analysisProgress?.rimLocked
                          ? t('dashboard.rim_locked')
                          : t('dashboard.rim_calibrating')}
                      </span>
                      <span className="badge mono">
                        {t(
                          'dashboard.batch_progress',
                          store.analysisProgress?.videoIndex ?? 1,
                          store.analysisProgress?.videoTotal ?? 1
                        )}
                      </span>
                    </div>

                    <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                      <button
                        type="button"
                        className="badge"
                        style={{
                          padding: '5px 10px',
                          background: liveVisionEnabled
                            ? 'rgba(48,209,89,0.2)'
                            : 'rgba(255,255,255,0.05)',
                          borderColor: liveVisionEnabled
                            ? 'rgba(48,209,89,0.55)'
                            : 'rgba(255,255,255,0.12)',
                        }}
                        onClick={() => setLiveVisionEnabled((v) => !v)}
                      >
                        {liveVisionEnabled ? <Eye size={12} /> : <EyeOff size={12} />}
                        Live Vision
                      </button>
                      <button
                        type="button"
                        className="badge"
                        style={{
                          padding: '5px 10px',
                          background: goalFlyEnabled
                            ? 'rgba(250,140,23,0.2)'
                            : 'rgba(255,255,255,0.05)',
                          borderColor: goalFlyEnabled
                            ? 'rgba(250,140,23,0.55)'
                            : 'rgba(255,255,255,0.12)',
                        }}
                        onClick={() => setGoalFlyEnabled((v) => !v)}
                      >
                        <Sparkles size={12} />
                        Goal Fly
                      </button>
                      <div
                        style={{
                          display: 'inline-flex',
                          padding: 2,
                          borderRadius: 999,
                          background: 'rgba(255,255,255,0.06)',
                          gap: 2,
                        }}
                      >
                        {(['full', '2x', '1x'] as const).map((p) => (
                          <button
                            key={p}
                            type="button"
                            style={{
                              padding: '3px 7px',
                              borderRadius: 999,
                              fontSize: 10,
                              fontWeight: 700,
                              background:
                                visionPace === p
                                  ? 'rgba(250,140,23,0.28)'
                                  : 'transparent',
                            }}
                            onClick={() => setVisionPace(p)}
                          >
                            {p.toUpperCase()}
                          </button>
                        ))}
                      </div>
                      <span className="badge mono" style={{ color: '#30D159' }}>
                        OC-SORT · {store.analysisPaused ? 'PAUSED' : 'LIVE'}
                      </span>
                    </div>
                  </div>

                  {/* Theater Grid: Left LiveVisionMonitor + Controls | Right 220px ReviewTrayRail */}
                  <div
                    style={{
                      display: 'grid',
                      gridTemplateColumns: 'minmax(0, 1fr) 220px',
                      gap: 12,
                      alignItems: 'start',
                    }}
                  >
                    <div style={{ display: 'grid', gap: 10 }}>
                      <LiveDetectionStage
                        progressPct={store.analysisProgress?.progressPct ?? 0}
                        paused={store.analysisPaused}
                        rimLocked={Boolean(store.analysisProgress?.rimLocked)}
                        stageLabel={(store.analysisProgress?.stage ?? 'analyz').toUpperCase()}
                        elapsedSec={store.analysisProgress?.elapsedSec ?? 0}
                        liveVisionEnabled={liveVisionEnabled}
                      />

                      {/* theaterControlStrip */}
                      <div
                        style={{
                          padding: '9px 12px',
                          borderRadius: 13,
                          background: 'rgba(0,0,0,0.34)',
                          border: '1px solid rgba(250,140,23,0.24)',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'space-between',
                          gap: 12,
                          flexWrap: 'wrap',
                        }}
                      >
                        <div style={{ display: 'flex', alignItems: 'center', gap: 10, flex: 1 }}>
                          <span className="mono" style={{ fontSize: 24, fontWeight: 700 }}>
                            {Math.round(store.analysisProgress?.progressPct ?? 0)}
                            <span style={{ fontSize: 11, color: 'var(--mac-accent)' }}>%</span>
                          </span>
                          <div
                            style={{
                              flex: 1,
                              minWidth: 110,
                              maxWidth: 260,
                              height: 6,
                              borderRadius: 999,
                              background: 'rgba(255,255,255,0.1)',
                              overflow: 'hidden',
                            }}
                          >
                            <div
                              style={{
                                width: `${store.analysisProgress?.progressPct ?? 0}%`,
                                height: '100%',
                                background:
                                  'linear-gradient(90deg, var(--mac-accent-light), var(--mac-accent), var(--mac-red))',
                              }}
                            />
                          </div>
                        </div>

                        <div style={{ display: 'flex', alignItems: 'center', gap: 16 }}>
                          <div style={{ textAlign: 'center' }}>
                            <div className="mono" style={{ fontSize: 14, fontWeight: 700, color: 'var(--mac-accent)' }}>
                              {store.analysisProgress?.goalsDetected ?? 0}
                            </div>
                            <div style={{ fontSize: 8.5, color: 'rgba(255,255,255,0.45)' }}>
                              {t('dashboard.stat_goals')}
                            </div>
                          </div>
                          <div style={{ textAlign: 'center' }}>
                            <div
                              className="mono"
                              data-testid="analysis-fps-value"
                              style={{ fontSize: 14, fontWeight: 700, color: 'var(--mac-blue)' }}
                            >
                              {(store.analysisProgress?.currentFps ?? 0).toFixed(1)}
                            </div>
                            <div style={{ fontSize: 8.5, color: 'rgba(255,255,255,0.45)' }}>
                              {t('dashboard.stat_fps')}
                            </div>
                          </div>
                          <div style={{ textAlign: 'center' }}>
                            <div className="mono" style={{ fontSize: 13, fontWeight: 700, color: 'var(--mac-green)' }}>
                              {(store.analysisProgress?.stage ?? 'analyz').toUpperCase()}
                            </div>
                            <div style={{ fontSize: 8.5, color: 'rgba(255,255,255,0.45)' }}>
                              {t('dashboard.stat_status')}
                            </div>
                          </div>
                        </div>

                        <div style={{ display: 'flex', gap: 8 }}>
                          <button
                            type="button"
                            className="mac-btn mac-btn-tinted mac-btn-compact"
                            style={{ borderRadius: 999 }}
                            onClick={() => void store.togglePauseAnalysis()}
                          >
                            {store.analysisPaused ? <Play size={12} /> : <Pause size={12} />}
                            {store.analysisPaused ? t('dashboard.resume') : t('dashboard.pause')}
                          </button>
                          <button
                            type="button"
                            className="mac-btn mac-btn-destructive mac-btn-compact"
                            style={{ borderRadius: 999 }}
                            onClick={() => void store.stopAnalysis()}
                          >
                            <Square size={12} />
                            {t('dashboard.terminate')}
                          </button>
                        </div>
                      </div>

                      {/* Collapsible LIVE LOGS drawer */}
                      <div
                        style={{
                          padding: '9px 13px',
                          borderRadius: 12,
                          background: 'rgba(0,0,0,0.34)',
                          border: '1px solid rgba(255,255,255,0.08)',
                        }}
                      >
                        <button
                          type="button"
                          style={{
                            width: '100%',
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'center',
                            fontSize: 11,
                            fontWeight: 700,
                          }}
                          onClick={() => setShowLiveLogs((v) => !v)}
                        >
                          <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
                            <span style={{ width: 6, height: 6, borderRadius: 99, background: '#30D159' }} />
                            {t('dashboard.live_logs')}
                          </span>
                          <span style={{ color: 'var(--text-muted)' }}>
                            {showLiveLogs ? '▾' : '▸'}
                          </span>
                        </button>
                        {showLiveLogs && (
                          <div
                            className="mono"
                            style={{
                              marginTop: 8,
                              maxHeight: 120,
                              overflowY: 'auto',
                              fontSize: 11,
                              color: 'var(--text-secondary)',
                              display: 'grid',
                              gap: 4,
                            }}
                          >
                            {store.analysisLogs.map((l, i) => (
                              <div key={`${i}-${l}`}>› {l}</div>
                            ))}
                          </div>
                        )}
                      </div>
                    </div>

                    {/* Right 220px ReviewTrayRail (max 5 latest clips) */}
                    <aside
                      data-testid="mac-review-tray-rail"
                      style={{
                        width: 220,
                        padding: 10,
                        borderRadius: 16,
                        background: 'rgba(0,0,0,0.32)',
                        border: '1px solid rgba(250,140,23,0.28)',
                        display: 'grid',
                        gap: 10,
                      }}
                    >
                      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                        <div>
                          <div style={{ fontSize: 12.5, fontWeight: 700 }}>
                            {t('results.latest')}
                          </div>
                          <div style={{ fontSize: 9.5, color: 'rgba(255,255,255,0.45)' }}>
                            {isCN ? '最多展示最新 5 球' : 'Latest 5 shots'}
                          </div>
                        </div>
                        <span className="badge badge-amber mono">{trayItems.length}</span>
                      </div>

                      {trayItems.map((clip) => (
                        <button
                          key={clip.id}
                          type="button"
                          onClick={() => {
                            if (store.activeSessionId) {
                              void enterSessionReview(store.activeSessionId);
                            }
                          }}
                          style={{
                            position: 'relative',
                            width: '100%',
                            height: 106,
                            borderRadius: 12,
                            padding: 8,
                            overflow: 'hidden',
                            background:
                              'linear-gradient(155deg, rgba(250,140,23,0.24), rgba(10,12,16,0.92))',
                            border: '1px solid rgba(255,255,255,0.16)',
                            display: 'flex',
                            flexDirection: 'column',
                            justifyContent: 'space-between',
                            textAlign: 'left',
                          }}
                        >
                          <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                            <span className="badge mono" style={{ background: 'rgba(0,0,0,0.68)' }}>
                              #{String(clip.index).padStart(2, '0')}
                            </span>
                            <span className="badge badge-emerald">✓</span>
                          </div>
                          <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 10 }}>
                            <span className="mono">{formatMMSS(clip.sourceTimestampSec)}</span>
                            <span className="mono" style={{ color: '#30D159' }}>
                              {clip.durationSec.toFixed(1)}s
                            </span>
                          </div>
                        </button>
                      ))}
                    </aside>
                  </div>
                </div>
              </div>
            ) : hasCompletedSummary ? (
              /* macOS Completion Summary View */
              <div
                style={{
                  flex: 1,
                  display: 'grid',
                  placeItems: 'center',
                  padding: 36,
                  textAlign: 'center',
                }}
              >
                <div style={{ display: 'grid', gap: 20, justifyItems: 'center', maxWidth: 560 }}>
                  <div
                    style={{
                      width: 84,
                      height: 84,
                      borderRadius: 999,
                      background: 'rgba(48,209,89,0.16)',
                      color: '#30D159',
                      display: 'grid',
                      placeItems: 'center',
                    }}
                  >
                    <Check size={40} />
                  </div>
                  <div>
                    <h1 style={{ margin: 0, fontSize: 24 }}>
                      {store.analysisProgress?.stage === 'done'
                        ? t('summary.done_title')
                        : t('summary.stopped_title')}
                    </h1>
                    <p style={{ margin: '6px 0 0', fontSize: 13, color: 'var(--text-secondary)' }}>
                      {t(
                        'summary.subtitle',
                        store.analysisProgress?.videoTotal ?? 1,
                        store.analysisProgress?.goalsDetected ?? 0
                      )}
                    </p>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 14, width: '100%' }}>
                    <div className="mac-glass-card" style={{ padding: 14 }}>
                      <div style={{ fontSize: 10, color: 'var(--text-muted)' }}>{t('dashboard.stat_goals')}</div>
                      <div className="mono" style={{ fontSize: 22, fontWeight: 700, color: 'var(--mac-accent)', marginTop: 4 }}>
                        {store.analysisProgress?.goalsDetected ?? 0}
                      </div>
                    </div>
                    <div className="mac-glass-card" style={{ padding: 14 }}>
                      <div style={{ fontSize: 10, color: 'var(--text-muted)' }}>{t('summary.stat_time')}</div>
                      <div className="mono" style={{ fontSize: 22, fontWeight: 700, color: 'var(--mac-blue)', marginTop: 4 }}>
                        {(store.analysisProgress?.elapsedSec ?? 0).toFixed(1)}s
                      </div>
                    </div>
                    <div className="mac-glass-card" style={{ padding: 14 }}>
                      <div style={{ fontSize: 10, color: 'var(--text-muted)' }}>{t('summary.stat_avg_fps')}</div>
                      <div className="mono" style={{ fontSize: 22, fontWeight: 700, color: 'var(--mac-green)', marginTop: 4 }}>
                        {(store.analysisProgress?.avgFps ?? 0).toFixed(1)}
                      </div>
                    </div>
                  </div>
                  <div style={{ display: 'flex', gap: 12 }}>
                    <button
                      type="button"
                      className="mac-btn mac-btn-primary mac-btn-large"
                      style={{
                        background: 'linear-gradient(90deg, var(--mac-accent), var(--mac-red))',
                      }}
                      onClick={() => {
                        if (store.activeSessionId) {
                          void enterSessionReview(store.activeSessionId);
                        } else {
                          setSidebarTab('results');
                        }
                      }}
                    >
                      <Film size={15} />
                      {t('summary.btn_review')}
                    </button>
                    <button
                      type="button"
                      className="mac-btn mac-btn-secondary mac-btn-large"
                      onClick={() => setShowImportWizard(true)}
                    >
                      <Plus size={15} />
                      {t('summary.btn_new')}
                    </button>
                  </div>
                </div>
              </div>
            ) : (
              /* macOS Idle Import Dropzone (DashboardContent.swift idleImportView) */
              <div
                data-testid="mac-idle-dashboard"
                style={{
                  position: 'relative',
                  flex: 1,
                  display: 'grid',
                  placeItems: 'center',
                  padding: '24px 40px',
                  background: matrixBgEnabled
                    ? 'radial-gradient(ellipse 78% 58% at 50% 96%, color-mix(in srgb, var(--mac-ambient-glow) 18%, transparent), var(--mac-matrix-bg) 72%)'
                    : 'var(--mac-dark-bg)',
                }}
              >
                <div style={{ width: '100%', maxWidth: 660, display: 'grid', gap: 16 }}>
                  {/* Greeting Header */}
                  <div style={{ display: 'flex', alignItems: 'center', gap: 9, paddingLeft: 4 }}>
                    <span style={{ fontSize: 18 }}>🏀</span>
                    <h1 style={{ margin: 0, fontSize: 20, fontWeight: 700, color: 'rgba(255,255,255,0.95)' }}>
                      {isCN ? '准备剪辑哪场球？' : 'Ready to clip your game?'}
                    </h1>
                  </div>

                  {/* Main Matte Charcoal Panel (maxWidth 660, r=20) */}
                  <div className="mac-dropzone-panel" style={{ display: 'grid', gap: 12 }}>
                    {/* Panel Top Bar: Camera Angle Guide tinted button */}
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                      <span className="badge badge-emerald">
                        {t('beta.bundled_models_title')}
                      </span>
                      <button
                        type="button"
                        className="mac-btn mac-btn-tinted mac-btn-compact"
                        data-testid="mac-camera-guide-btn"
                        onClick={() => setShowCameraGuide(true)}
                      >
                        <Camera size={12} color="var(--mac-accent)" />
                        {t('guide.open_btn')}
                      </button>
                    </div>

                    {/* Inner Dropzone Card (height 236px, CourtBlueprintWatermark) */}
                    <div
                      className="mac-dropzone-inner"
                      data-testid="mac-import-dropzone"
                      role="button"
                      tabIndex={0}
                      onClick={() => void openBrowseAndWizard()}
                      onKeyDown={(e) => {
                        if (e.key === 'Enter' || e.key === ' ') {
                          e.preventDefault();
                          void openBrowseAndWizard();
                        }
                      }}
                    >
                      <CourtBlueprintWatermark />

                      <div
                        style={{
                          width: 54,
                          height: 54,
                          borderRadius: 999,
                          background: 'color-mix(in srgb, var(--mac-accent) 14%, transparent)',
                          border: '1px solid color-mix(in srgb, var(--mac-accent) 36%, transparent)',
                          color: 'var(--mac-accent)',
                          display: 'grid',
                          placeItems: 'center',
                          zIndex: 1,
                        }}
                      >
                        <Plus size={22} />
                      </div>

                      <div style={{ textAlign: 'center', zIndex: 1 }}>
                        <div style={{ fontSize: 18, fontWeight: 650, color: '#FFFFFF' }}>
                          {t('dashboard.import_title')}
                        </div>
                        <div style={{ fontSize: 12.5, color: 'rgba(255,255,255,0.6)', marginTop: 4 }}>
                          {t('dashboard.import_subtitle')}
                        </div>
                      </div>

                      <button
                        type="button"
                        className="mac-btn mac-btn-primary mac-btn-compact"
                        style={{ zIndex: 1, paddingInline: 14, minHeight: 32 }}
                        onClick={(e) => {
                          e.stopPropagation();
                          void openBrowseAndWizard();
                        }}
                      >
                        <FolderPlus size={13} />
                        {isCN ? '选择比赛视频' : 'Browse Videos'}
                        <span className="keycap" style={{ background: 'rgba(0,0,0,0.22)', color: '#FFF' }}>
                          Ctrl+O
                        </span>
                      </button>

                      <div style={{ fontSize: 11, color: 'rgba(255,255,255,0.38)', zIndex: 1 }}>
                        {t('dashboard.format_hint')}
                      </div>
                    </div>

                    {/* Bottom Compact Parameter Strip */}
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                      <span style={{ fontSize: 11, color: 'rgba(255,255,255,0.42)' }}>
                        {t('dashboard.local_privacy')}
                      </span>
                      <div
                        style={{
                          padding: '5px 10px',
                          borderRadius: 7,
                          background: 'rgba(255,255,255,0.035)',
                          border: '1px solid rgba(255,255,255,0.07)',
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: 10,
                          fontSize: 11,
                        }}
                      >
                        <span style={{ color: 'rgba(255,255,255,0.68)' }}>
                          {t(`settings.mode_${store.settings.detectionMode}`)}
                        </span>
                        <span className="mono" style={{ fontSize: 10, fontWeight: 700, color: 'var(--mac-accent)' }}>
                          OC-SORT
                        </span>
                        <span style={{ width: 1, height: 11, background: 'rgba(255,255,255,0.12)' }} />
                        <span className="mono" style={{ color: 'rgba(255,255,255,0.58)' }}>
                          {isCN ? `单球 ${clipTotalDuration.toFixed(1)}s` : `Clip ${clipTotalDuration.toFixed(1)}s`}
                        </span>
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            )}
          </div>
        )}

        {/* ====================================================
            TAB 2: LIBRARY / 精彩库 (2-Level Flow: SessionListView -> ModernResultsView)
            ==================================================== */}
        {sidebarTab === 'results' && !inSessionReview && (
          /* Level 1: SessionListView.swift (Hero Card + 4-Column Poster Grid) */
          <div
            data-testid="mac-library-sessions"
            style={{ flex: 1, overflowY: 'auto', padding: 22, display: 'grid', gap: 18, alignContent: 'start' }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'baseline' }}>
              <h1 style={{ margin: 0, fontSize: 30, fontWeight: 750 }}>
                {t('library.title')}
              </h1>
              <span className="mono" style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                {t('library.sessions', store.sessions.length)}
              </span>
            </div>

            {heroSession ? (
              <>
                {/* Hero Latest Session Card (320px tall, r=16) */}
                <div className="mac-hero-session" data-testid="mac-session-hero">
                  <div style={{ display: 'grid', gap: 12, maxWidth: 620 }}>
                    <span
                      style={{
                        justifySelf: 'start',
                        height: 25,
                        padding: '0 9px',
                        borderRadius: 6,
                        background: 'color-mix(in srgb, var(--mac-accent) 16%, transparent)',
                        border: '1px solid color-mix(in srgb, var(--mac-accent) 36%, transparent)',
                        color: '#FFC49C',
                        fontSize: 11.5,
                        fontWeight: 600,
                        display: 'inline-flex',
                        alignItems: 'center',
                        gap: 6,
                      }}
                    >
                      <span style={{ width: 6, height: 6, borderRadius: 99, background: 'var(--mac-accent)' }} />
                      {heroSession.pendingCount > 0
                        ? t('library.hero_continue_tag', heroSession.pendingCount)
                        : t('library.hero_ready')}
                    </span>

                    {editingSessionId === heroSession.id ? (
                      <form
                        onSubmit={(e) => {
                          e.preventDefault();
                          void handleRenameSession(heroSession.id);
                        }}
                        style={{ display: 'flex', gap: 8, maxWidth: 360 }}
                      >
                        <input
                          className="input-glass"
                          value={editingSessionName}
                          onChange={(e) => setEditingSessionName(e.target.value)}
                          autoFocus
                        />
                        <button type="submit" className="mac-btn mac-btn-primary mac-btn-compact">
                          {t('library.save')}
                        </button>
                      </form>
                    ) : (
                      <h2 style={{ margin: 0, fontSize: 32, fontWeight: 750, lineHeight: 1.15 }}>
                        {heroSession.name}
                      </h2>
                    )}

                    {/* 4 Metrics */}
                    <div style={{ display: 'flex', gap: 24, flexWrap: 'wrap' }}>
                      <div>
                        <div className="mono" style={{ fontSize: 20, fontWeight: 700 }}>{heroSession.goalCount}</div>
                        <div style={{ fontSize: 12, color: 'rgba(255,255,255,0.68)' }}>{t('library.goal_count_short')}</div>
                      </div>
                      <div>
                        <div className="mono" style={{ fontSize: 20, fontWeight: 700 }}>{heroSession.playerCount}</div>
                        <div style={{ fontSize: 12, color: 'rgba(255,255,255,0.68)' }}>{t('library.player_count_short')}</div>
                      </div>
                      <div>
                        <div className="mono" style={{ fontSize: 20, fontWeight: 700 }}>{heroSession.sourceVideoCount}</div>
                        <div style={{ fontSize: 12, color: 'rgba(255,255,255,0.68)' }}>{t('library.source_video_count_short')}</div>
                      </div>
                      {heroSession.pendingCount > 0 && (
                        <div>
                          <div className="mono" style={{ fontSize: 20, fontWeight: 700, color: '#FAC738' }}>
                            {heroSession.pendingCount}
                          </div>
                          <div style={{ fontSize: 12, color: 'rgba(255,255,255,0.68)' }}>{t('library.pending_count_short')}</div>
                        </div>
                      )}
                    </div>
                  </div>

                  {/* Bottom-Right Hero Actions */}
                  <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
                    <button
                      type="button"
                      className="mac-btn mac-btn-secondary mac-btn-large"
                      onClick={() => {
                        void store.reanalyzeSession(heroSession.id, true);
                        store.pushToast(t('library.reanalyze_goals'));
                      }}
                    >
                      <RefreshCw size={14} />
                      {t('library.reanalyze_goals')}
                    </button>
                    <button
                      type="button"
                      className="mac-btn mac-btn-secondary mac-btn-large"
                      onClick={() => {
                        setEditingSessionId(heroSession.id);
                        setEditingSessionName(heroSession.name);
                      }}
                    >
                      <Edit3 size={14} />
                      {t('library.rename')}
                    </button>
                    <button
                      type="button"
                      className="mac-btn mac-btn-primary mac-btn-large"
                      data-testid="mac-enter-review-btn"
                      onClick={() => void enterSessionReview(heroSession.id)}
                    >
                      {t('library.hero_enter')}
                      <ChevronRight size={15} />
                    </button>
                  </div>
                </div>

                {/* Other Sessions 4-Column Poster Grid */}
                {otherSessions.length > 0 && (
                  <div style={{ display: 'grid', gap: 12 }}>
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                      <strong style={{ fontSize: 15 }}>{t('library.other_sessions')}</strong>
                      {otherSessions.length > 4 && (
                        <button
                          type="button"
                          style={{ fontSize: 12, color: 'var(--mac-accent)', fontWeight: 600 }}
                          onClick={() => setExpandAllSessions((v) => !v)}
                        >
                          {expandAllSessions
                            ? t('library.collapse')
                            : t('library.view_all_sessions', otherSessions.length)}
                        </button>
                      )}
                    </div>

                    <div className="mac-poster-grid">
                      {(expandAllSessions ? otherSessions : otherSessions.slice(0, 4)).map((sess) => (
                        <button
                          key={sess.id}
                          type="button"
                          className="mac-poster-card"
                          onClick={() => void enterSessionReview(sess.id)}
                        >
                          <div
                            style={{
                              position: 'relative',
                              height: 140,
                              background:
                                'radial-gradient(circle at 60% 35%, color-mix(in srgb, var(--mac-accent) 22%, transparent), rgba(10,12,16,0.95))',
                              display: 'flex',
                              justifyContent: 'space-between',
                              alignItems: 'flex-start',
                              padding: 10,
                            }}
                          >
                            <span
                              className="badge"
                              style={{ background: 'rgba(0,0,0,0.55)', borderRadius: 5, fontSize: 10 }}
                            >
                              <span style={{ width: 6, height: 6, borderRadius: 99, background: '#30D159' }} />
                              {t('library.grouping_done', sess.playerCount)}
                            </span>
                            <span
                              style={{
                                position: 'absolute',
                                right: 10,
                                bottom: 10,
                                width: 30,
                                height: 30,
                                borderRadius: 999,
                                background: 'rgba(255,255,255,0.16)',
                                border: '1px solid rgba(255,255,255,0.22)',
                                display: 'grid',
                                placeItems: 'center',
                              }}
                            >
                              <Play size={13} fill="#FFFFFF" />
                            </span>
                          </div>
                          <div
                            style={{
                              padding: '12px 13px',
                              display: 'flex',
                              justifyContent: 'space-between',
                              alignItems: 'center',
                              gap: 10,
                            }}
                          >
                            <div style={{ minWidth: 0 }}>
                              <div
                                style={{
                                  fontSize: 14.5,
                                  fontWeight: 600,
                                  whiteSpace: 'nowrap',
                                  overflow: 'hidden',
                                  textOverflow: 'ellipsis',
                                }}
                              >
                                {sess.name}
                              </div>
                              <div style={{ fontSize: 11, color: 'var(--text-muted)', marginTop: 3 }}>
                                {t(
                                  'library.source_videos_duration',
                                  sess.sourceVideoCount,
                                  formatMMSS(sess.totalDurationSec)
                                )}
                              </div>
                            </div>
                            <div style={{ textAlign: 'right', flexShrink: 0 }}>
                              <div className="mono" style={{ fontSize: 22, fontWeight: 700, color: 'var(--mac-accent)' }}>
                                {sess.goalCount}
                              </div>
                              <div style={{ fontSize: 10.5, color: 'var(--text-muted)' }}>
                                {t('library.poster_score_subtitle', sess.playerCount)}
                              </div>
                            </div>
                          </div>
                        </button>
                      ))}
                    </div>
                  </div>
                )}
              </>
            ) : (
              <div className="mac-glass-card" style={{ padding: 48, textAlign: 'center', display: 'grid', gap: 14, justifyItems: 'center' }}>
                <Film size={28} color="rgba(255,255,255,0.45)" />
                <div style={{ color: 'var(--text-secondary)' }}>{t('library.empty_title')}</div>
                <button
                  type="button"
                  className="mac-btn mac-btn-primary mac-btn-regular"
                  onClick={() => setSidebarTab('dashboard')}
                >
                  {t('library.empty_action')}
                </button>
              </div>
            )}
          </div>
        )}

        {/* Level 2: Immersive Session Review Desk (ModernResultsView.swift) */}
        {sidebarTab === 'results' && inSessionReview && (
          <div
            data-testid="mac-review-workbench"
            style={{ flex: 1, display: 'flex', flexDirection: 'column', overflow: 'hidden' }}
          >
            {/* Top Narrow Workbench Bar */}
            <header
              style={{
                padding: '10px 16px',
                background: 'rgba(0,0,0,0.22)',
                borderBottom: '1px solid rgba(255,255,255,0.08)',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: 10,
                flexWrap: 'wrap',
              }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}>
                <button
                  type="button"
                  data-testid="mac-back-to-library-btn"
                  className="mac-btn mac-btn-secondary mac-btn-compact"
                  onClick={() => {
                    if (clipFilter !== 'all') setClipFilter('all');
                    else setInSessionReview(false);
                  }}
                >
                  <ChevronLeft size={14} />
                  {t('library.back_to_library')}
                  <span className="keycap">Ctrl+[</span>
                </button>

                <strong style={{ fontSize: 15 }}>
                  {store.activeSession?.summary.name}
                </strong>
                <span className="mono" style={{ fontSize: 11.5, color: 'var(--text-muted)' }}>
                  {t('library.goal_count', store.activeSession?.summary.goalCount ?? 0)} ·{' '}
                  {t('library.player_count', store.activeSession?.summary.playerCount ?? 0)}
                </span>
                {(store.activeSession?.summary.pendingCount ?? 0) > 0 && (
                  <button
                    type="button"
                    className="badge badge-amber"
                    onClick={() => setClipFilter('pending')}
                  >
                    {t('library.pending_count', store.activeSession?.summary.pendingCount ?? 0)}
                  </button>
                )}
              </div>

              <div style={{ display: 'flex', alignItems: 'center', gap: 7 }}>
                <button
                  type="button"
                  className="mac-btn mac-btn-secondary mac-btn-compact"
                  data-testid="review-undo-btn"
                  disabled={!store.canUndo}
                  onClick={() => void store.undoReviewAction()}
                >
                  <Undo2 size={13} />
                  {t('library.undo')}
                </button>
                <button
                  type="button"
                  className="mac-btn mac-btn-secondary mac-btn-compact"
                  data-testid="review-redo-btn"
                  disabled={!store.canRedo}
                  onClick={() => void store.redoReviewAction()}
                >
                  <Redo2 size={13} />
                </button>
                <button
                  type="button"
                  className="mac-btn mac-btn-secondary mac-btn-compact"
                  onClick={() => setShowShortcutTips(true)}
                >
                  <Keyboard size={13} />
                  {t('library.tips_title')}
                  <span className="keycap keycap-accent">0–9</span>
                  <span className="keycap">?</span>
                </button>
                <button
                  type="button"
                  className="mac-btn mac-btn-primary mac-btn-compact"
                  data-testid="mac-export-session-btn"
                  onClick={() => setShowExportModal(true)}
                >
                  <Download size={13} />
                  {t(
                    'library.export_button',
                    clips.filter((c) => c.verdict !== 'excluded').length
                  )}
                </button>
              </div>
            </header>

            {/* Upper Theater Pane + Right Collapsible Inspector Drawer */}
            <div
              style={{
                flex: 1,
                minHeight: 0,
                display: 'grid',
                gridTemplateColumns: showInspector
                  ? 'minmax(0, 1fr) 320px'
                  : 'minmax(0, 1fr) 32px',
                background: 'rgba(0,0,0,0.18)',
                borderBottom: '1px solid rgba(255,255,255,0.08)',
                overflow: 'hidden',
              }}
            >
              {/* Left Player Theater */}
              <div style={{ padding: '10px 18px', overflowY: 'auto', display: 'grid', gap: 10, alignContent: 'start' }}>
                {activeClip ? (
                  <>
                    {/* playerHeaderBar */}
                    <div
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                        gap: 8,
                        flexWrap: 'wrap',
                      }}
                    >
                      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                        <strong style={{ fontSize: 13.5 }}>{activeClip.title}</strong>
                        <span className="badge">
                          {players.find((p) => p.id === activeClip.playerId)?.name ??
                            t('library.unassigned_player')}
                        </span>
                        {activeClip.manualOverride && (
                          <span className="badge badge-emerald">
                            <Lock size={10} /> manualOverride
                          </span>
                        )}
                      </div>

                      <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                        <button
                          type="button"
                          data-testid="verdict-keep-btn"
                          className="mac-btn mac-btn-compact"
                          style={{
                            background: 'rgba(48,209,89,0.16)',
                            border: '1px solid rgba(48,209,89,0.4)',
                            color: '#86efac',
                          }}
                          onClick={() => void store.updateClipVerdict(activeClip.id, 'keep')}
                        >
                          <Check size={12} />
                          {t('library.clip_keep')}
                          <span className="keycap">↵</span>
                        </button>
                        <button
                          type="button"
                          data-testid="verdict-pending-btn"
                          className="mac-btn mac-btn-secondary mac-btn-compact"
                          onClick={() => void store.updateClipVerdict(activeClip.id, 'pending')}
                        >
                          <Clock size={12} />
                          {t('library.clip_pending')}
                        </button>
                        <button
                          type="button"
                          data-testid="verdict-exclude-btn"
                          className={
                            activeClip.verdict === 'excluded'
                              ? 'mac-btn mac-btn-tinted mac-btn-compact'
                              : 'mac-btn mac-btn-secondary mac-btn-compact'
                          }
                          onClick={() =>
                            void store.updateClipVerdict(
                              activeClip.id,
                              activeClip.verdict === 'excluded' ? 'keep' : 'excluded'
                            )
                          }
                        >
                          {activeClip.verdict === 'excluded'
                            ? t('library.restore_short')
                            : t('library.exclude_short')}
                          <span className="keycap">X</span>
                        </button>
                      </div>
                    </div>

                    {/* VideoCanvasPlayer — ONLY Rim+score & Player+score micro-labels */}
                    <VideoCanvasPlayer
                      client={store.client}
                      sourcePath={activeClip.sourceFileName}
                      title={activeClip.sourceFileName}
                      durationSec={activeClip.durationSec}
                      rotate180={store.activeSession?.summary.rotated180}
                      rimAnchorX={activeClip.rimAnchorX}
                      detectionBoxes={[
                        {
                          id: 'det_rim',
                          kind: 'rim',
                          label: isCN ? '篮筐' : 'Rim',
                          confidence: activeClip.confidence,
                          x: Math.max(0.05, activeClip.rimAnchorX - 0.06),
                          y: 0.25,
                          width: 0.12,
                          height: 0.12,
                        },
                        {
                          id: 'det_shooter',
                          kind: 'player',
                          label:
                            players.find((p) => p.id === activeClip.playerId)?.name ??
                            (isCN ? '球员' : 'Player'),
                          confidence: 0.92,
                          x: 0.22,
                          y: 0.44,
                          width: 0.14,
                          height: 0.36,
                        },
                      ]}
                    />
                  </>
                ) : (
                  <div style={{ padding: 40, textAlign: 'center', color: 'var(--text-muted)' }}>
                    {t('library.empty_filter')}
                  </div>
                )}
              </div>

              {/* Right Collapsible Inspector Drawer (Groups | Trim) */}
              {showInspector ? (
                <aside
                  style={{
                    borderLeft: '1px solid rgba(255,255,255,0.08)',
                    background: 'rgba(255,255,255,0.03)',
                    display: 'flex',
                    flexDirection: 'column',
                    overflow: 'hidden',
                  }}
                >
                  <div
                    style={{
                      padding: '8px 10px',
                      borderBottom: '1px solid rgba(255,255,255,0.07)',
                      display: 'flex',
                      alignItems: 'center',
                      gap: 4,
                    }}
                  >
                    <button
                      type="button"
                      style={{
                        flex: 1,
                        padding: '5px 8px',
                        borderRadius: 6,
                        fontSize: 11.5,
                        fontWeight: 600,
                        background:
                          inspectorTab === 'groups'
                            ? 'rgba(255,255,255,0.14)'
                            : 'transparent',
                      }}
                      onClick={() => setInspectorTab('groups')}
                    >
                      {t('results.inspector_groups')}
                    </button>
                    <button
                      type="button"
                      style={{
                        flex: 1,
                        padding: '5px 8px',
                        borderRadius: 6,
                        fontSize: 11.5,
                        fontWeight: 600,
                        background:
                          inspectorTab === 'trim'
                            ? 'rgba(255,255,255,0.14)'
                            : 'transparent',
                      }}
                      onClick={() => setInspectorTab('trim')}
                    >
                      {t('results.inspector_retrim')}
                    </button>
                    <button
                      type="button"
                      style={{ padding: 5, color: 'var(--text-muted)' }}
                      aria-label="Collapse Inspector"
                      onClick={() => setShowInspector(false)}
                    >
                      <ChevronRight size={14} />
                    </button>
                  </div>

                  <div style={{ flex: 1, overflowY: 'auto', padding: 10, display: 'grid', gap: 10, alignContent: 'start' }}>
                    {inspectorTab === 'groups' ? (
                      <>
                        {/* Filter & Group Shooters Action Row */}
                        <div style={{ display: 'flex', gap: 5, flexWrap: 'wrap', alignItems: 'center' }}>
                          <button
                            type="button"
                            className={`badge ${clipFilter === 'all' ? 'badge-amber' : ''}`}
                            onClick={() => setClipFilter('all')}
                          >
                            {t('results.group_all')}
                          </button>
                          {(store.activeSession?.summary.needsReviewCount ?? 0) > 0 && (
                            <button
                              type="button"
                              className="badge"
                              style={{
                                background:
                                  clipFilter === 'needsReview'
                                    ? '#FAC738'
                                    : 'rgba(250,199,56,0.14)',
                                color: clipFilter === 'needsReview' ? '#000' : '#FAC738',
                                borderColor: 'rgba(250,199,56,0.4)',
                              }}
                              onClick={() => setClipFilter('needsReview')}
                            >
                              {t(
                                'results.group_review',
                                store.activeSession?.summary.needsReviewCount ?? 0
                              )}
                            </button>
                          )}
                          <button
                            type="button"
                            className="mac-btn mac-btn-tinted mac-btn-compact"
                            data-testid="run-shooter-grouping-btn"
                            style={{ marginLeft: 'auto', minHeight: 24, fontSize: 11 }}
                            disabled={store.groupingProgress !== null}
                            onClick={() => void store.runShooterGrouping()}
                          >
                            <Sparkles size={11} />
                            {store.groupingProgress !== null
                              ? `${store.groupingProgress}%`
                              : t('results.ai_group_shooters')}
                          </button>
                        </div>

                        {/* ReviewPlayerSidebar with BilliardBallBadge 0-9 */}
                        <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 11, color: 'var(--text-muted)' }}>
                          <span>{t('library.players_hint')}</span>
                          <span>{t('library.players_count_sidebar', players.length)}</span>
                        </div>

                        <div style={{ display: 'grid', gap: 6 }}>
                          {players.map((player) => {
                            const isFiltered = clipFilter === player.id;
                            const isAssigned = activeClip?.playerId === player.id;
                            const isRenaming = editingPlayerId === player.id;
                            return (
                              <div
                                key={player.id}
                                style={{
                                  padding: '6px 8px',
                                  borderRadius: 7,
                                  background: isFiltered
                                    ? 'color-mix(in srgb, var(--mac-accent) 16%, transparent)'
                                    : 'rgba(255,255,255,0.035)',
                                  border: isFiltered
                                    ? '1px solid color-mix(in srgb, var(--mac-accent) 62%, transparent)'
                                    : '1px solid rgba(255,255,255,0.07)',
                                  display: 'grid',
                                  gap: 6,
                                }}
                              >
                                {isRenaming ? (
                                  <form
                                    onSubmit={(e) => {
                                      e.preventDefault();
                                      void handleRenamePlayer(player.id);
                                    }}
                                    style={{ display: 'flex', gap: 4 }}
                                  >
                                    <input
                                      className="input-glass"
                                      style={{ padding: '4px 7px', fontSize: 12 }}
                                      value={editingPlayerName}
                                      onChange={(e) => setEditingPlayerName(e.target.value)}
                                      autoFocus
                                    />
                                    <button type="submit" className="mac-btn mac-btn-primary mac-btn-compact">
                                      <Check size={11} />
                                    </button>
                                  </form>
                                ) : (
                                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                                    <BilliardBallBadge
                                      number={player.slotNumber}
                                      diameter={21}
                                      selected={isFiltered}
                                    />
                                    <span
                                      style={{
                                        width: 34,
                                        height: 34,
                                        borderRadius: 999,
                                        background: 'rgba(255,255,255,0.08)',
                                        border: isFiltered
                                          ? '2px solid var(--mac-accent)'
                                          : '1.5px solid rgba(255,255,255,0.12)',
                                        display: 'grid',
                                        placeItems: 'center',
                                        fontSize: 11,
                                        fontWeight: 700,
                                        color: player.accentColor,
                                        flexShrink: 0,
                                      }}
                                    >
                                      {getInitials(player.name)}
                                    </span>
                                    <button
                                      type="button"
                                      style={{
                                        flex: 1,
                                        textAlign: 'left',
                                        fontSize: 12.5,
                                        fontWeight: isFiltered ? 650 : 500,
                                      }}
                                      onClick={() =>
                                        setClipFilter(isFiltered ? 'all' : player.id)
                                      }
                                    >
                                      <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                                        {player.name}
                                        {player.manualOverride && <Lock size={10} color="#30D159" />}
                                      </span>
                                    </button>
                                    <span
                                      className="mono"
                                      style={{
                                        fontSize: 12,
                                        fontWeight: 700,
                                        color: isFiltered ? 'var(--mac-accent)' : 'var(--text-secondary)',
                                      }}
                                    >
                                      {player.clipCount}
                                    </span>
                                  </div>
                                )}

                                <div style={{ display: 'flex', gap: 4, flexWrap: 'wrap' }}>
                                  {activeClip && (
                                    <button
                                      type="button"
                                      className="mac-btn mac-btn-secondary mac-btn-compact"
                                      style={{ minHeight: 22, fontSize: 10.5, paddingInline: 7 }}
                                      onClick={() =>
                                        void store.assignClipPlayer(
                                          activeClip.id,
                                          isAssigned ? null : player.id
                                        )
                                      }
                                    >
                                      {isAssigned
                                        ? t('library.clear_player_assignment')
                                        : t('library.assign_to_player')}
                                    </button>
                                  )}
                                  <button
                                    type="button"
                                    className="mac-btn mac-btn-secondary mac-btn-compact"
                                    style={{ minHeight: 22, paddingInline: 6 }}
                                    onClick={() => {
                                      setEditingPlayerId(player.id);
                                      setEditingPlayerName(player.name);
                                    }}
                                  >
                                    <Edit3 size={10} />
                                  </button>
                                  {mergeSourceId && mergeSourceId !== player.id ? (
                                    <button
                                      type="button"
                                      className="mac-btn mac-btn-primary mac-btn-compact"
                                      style={{ minHeight: 22, fontSize: 10.5, paddingInline: 7 }}
                                      onClick={() => {
                                        void store.mergePlayers(mergeSourceId, player.id);
                                        setMergeSourceId(null);
                                      }}
                                    >
                                      {t('results.people_merge_batch')}
                                    </button>
                                  ) : (
                                    players.length > 1 && (
                                      <button
                                        type="button"
                                        className="mac-btn mac-btn-secondary mac-btn-compact"
                                        style={{ minHeight: 22, fontSize: 10.5, paddingInline: 7 }}
                                        onClick={() =>
                                          setMergeSourceId(
                                            mergeSourceId === player.id ? null : player.id
                                          )
                                        }
                                      >
                                        {mergeSourceId === player.id
                                          ? t('common.cancel')
                                          : t('library.merge_player_into')}
                                      </button>
                                    )
                                  )}
                                </div>
                              </div>
                            );
                          })}
                        </div>

                        <form onSubmit={(e) => void handleAddPlayer(e)} style={{ display: 'flex', gap: 6 }}>
                          <input
                            className="input-glass"
                            style={{ padding: '6px 10px', fontSize: 12 }}
                            value={newPlayerName}
                            onChange={(e) => setNewPlayerName(e.target.value)}
                            placeholder={t('library.add_player')}
                          />
                          <button type="submit" className="mac-btn mac-btn-secondary mac-btn-compact">
                            <UserPlus size={13} />
                          </button>
                        </form>
                      </>
                    ) : (
                      /* Tab 2: Lossless Retrim Panel */
                      activeClip && (
                        <div className="glass-card" style={{ padding: 12, display: 'grid', gap: 12 }}>
                          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                            <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 12, fontWeight: 650 }}>
                              <Scissors size={13} color="var(--mac-accent)" />
                              {t('retrim.title')}
                            </span>
                            <span className="badge mono">
                              {t('retrim.source_time', formatMMSS(activeClip.sourceTimestampSec))}
                            </span>
                          </div>

                          <label style={{ fontSize: 12, display: 'grid', gap: 5 }}>
                            <span className="mono">{t('retrim.lead', activeClip.leadSec)}</span>
                            <input
                              type="range"
                              min={1}
                              max={12}
                              step={0.5}
                              value={activeClip.leadSec}
                              onChange={(e) =>
                                void store.retrimClip(
                                  activeClip.id,
                                  Number(e.target.value),
                                  activeClip.trailSec
                                )
                              }
                            />
                          </label>
                          <label style={{ fontSize: 12, display: 'grid', gap: 5 }}>
                            <span className="mono">{t('retrim.trail', activeClip.trailSec)}</span>
                            <input
                              type="range"
                              min={0.5}
                              max={10}
                              step={0.5}
                              value={activeClip.trailSec}
                              onChange={(e) =>
                                void store.retrimClip(
                                  activeClip.id,
                                  activeClip.leadSec,
                                  Number(e.target.value)
                                )
                              }
                            />
                          </label>
                        </div>
                      )
                    )}
                  </div>
                </aside>
              ) : (
                <div style={{ display: 'grid', placeItems: 'center', borderLeft: '1px solid rgba(255,255,255,0.08)' }}>
                  <button
                    type="button"
                    style={{
                      width: 24,
                      height: 52,
                      borderRadius: '8px 0 0 8px',
                      background: 'rgba(255,255,255,0.08)',
                      display: 'grid',
                      placeItems: 'center',
                    }}
                    aria-label="Expand Inspector"
                    onClick={() => setShowInspector(true)}
                  >
                    <PanelRight size={14} />
                  </button>
                </div>
              )}
            </div>

            {/* Bottom Clip Filmstrip Grid (max 5 latest cards by default + Expand All) */}
            <div
              style={{
                height: 220,
                background: 'rgba(0,0,0,0.14)',
                display: 'flex',
                flexDirection: 'column',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  padding: '8px 18px',
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  gap: 8,
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <strong style={{ fontSize: 12.5 }}>
                    {t('desktop.latest_clips_strip')} ({visibleClips.length}/{filteredClips.length})
                  </strong>
                  {filteredClips.length > MAX_DEFAULT_LATEST_CLIPS && (
                    <button
                      type="button"
                      className="badge badge-amber"
                      data-testid="toggle-expand-clips"
                      onClick={() => setShowAllClips((v) => !v)}
                    >
                      {showAllClips
                        ? t('library.collapse')
                        : `${t('library.filter_all')} (${filteredClips.length})`}
                    </button>
                  )}
                  {(['all', 'pending', 'excluded'] as const).map((flt) => (
                    <button
                      key={flt}
                      type="button"
                      className={`badge ${clipFilter === flt ? 'badge-amber' : ''}`}
                      onClick={() => setClipFilter(flt)}
                    >
                      {flt === 'all'
                        ? t('library.filter_all')
                        : flt === 'pending'
                          ? t('library.clip_pending')
                          : t('library.filter_excluded')}
                    </button>
                  ))}
                </div>

                <button
                  type="button"
                  className="mac-btn mac-btn-primary mac-btn-compact"
                  style={{
                    background: 'linear-gradient(90deg, var(--mac-accent), var(--mac-red))',
                  }}
                  onClick={() => setShowExportModal(true)}
                >
                  {t('results.merge_all', clips.filter((c) => c.verdict !== 'excluded').length)}
                  <span className="keycap" style={{ background: 'rgba(0,0,0,0.22)', color: '#FFF' }}>
                    Ctrl+E
                  </span>
                </button>
              </div>

              <div
                className="mac-clip-grid"
                data-testid="latest-clips-strip"
                style={{ padding: '4px 18px 14px', overflowY: 'auto' }}
              >
                {visibleClips.map((clip) => {
                  const active = activeClip?.id === clip.id;
                  const owner = players.find((p) => p.id === clip.playerId);
                  return (
                    <button
                      key={clip.id}
                      type="button"
                      data-testid={`clip-card-${clip.id}`}
                      className={`clip-card ${active ? 'active' : ''} ${clip.verdict === 'excluded' ? 'excluded' : ''}`}
                      onClick={() => setSelectedClipId(clip.id)}
                    >
                      <div
                        style={{
                          position: 'relative',
                          height: 76,
                          padding: 7,
                          background:
                            'linear-gradient(155deg, color-mix(in srgb, var(--mac-accent) 18%, transparent), rgba(10,12,16,0.92))',
                          display: 'flex',
                          flexDirection: 'column',
                          justifyContent: 'space-between',
                        }}
                      >
                        <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                          <span className="mono" style={{ fontSize: 10.5, fontWeight: 700, color: 'var(--mac-accent)' }}>
                            #{String(clip.index).padStart(2, '0')}
                          </span>
                          {clip.verdict === 'pending' && (
                            <span className="badge badge-amber" style={{ fontSize: 9.5, padding: '1px 6px' }}>
                              {t('library.clip_pending')}
                            </span>
                          )}
                          {clip.verdict === 'excluded' && (
                            <span className="badge badge-crimson" style={{ fontSize: 9.5, padding: '1px 6px' }}>
                              {t('library.clip_excluded')}
                            </span>
                          )}
                        </div>
                        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                          <span
                            style={{
                              fontSize: 9.5,
                              padding: '1px 6px',
                              borderRadius: 99,
                              background: 'rgba(0,0,0,0.58)',
                            }}
                          >
                            {owner?.name ?? t('library.unassigned_player')}
                          </span>
                          <span className="mono" style={{ fontSize: 10, color: 'rgba(255,255,255,0.72)' }}>
                            {clip.durationSec.toFixed(1)}s
                          </span>
                        </div>
                      </div>
                      <div style={{ padding: '6px 8px' }}>
                        <div
                          style={{
                            fontSize: 11,
                            fontWeight: 600,
                            whiteSpace: 'nowrap',
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                          }}
                        >
                          {clip.title}
                        </div>
                      </div>
                    </button>
                  );
                })}
              </div>
            </div>
          </div>
        )}

        {/* ====================================================
            TAB 3: SETTINGS / 设置 (SettingsView.swift — No BYOK)
            ==================================================== */}
        {sidebarTab === 'settings' && (
          <div
            data-testid="mac-settings-view"
            style={{ flex: 1, overflowY: 'auto', padding: 24, display: 'grid', gap: 18, alignContent: 'start', maxWidth: 860 }}
          >
            {/* Card 1: General (Language + 4 Dark Themes + Matrix BG) */}
            <div className="mac-glass-card" style={{ padding: 20, display: 'grid', gap: 16 }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                <SlidersHorizontal size={15} color="var(--mac-accent)" />
                <strong style={{ fontSize: 15 }}>{t('settings.section_general')}</strong>
              </div>

              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <div>
                  <div style={{ fontSize: 14, fontWeight: 550 }}>{t('settings.language')}</div>
                  <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{t('settings.language_desc')}</div>
                </div>
                <div style={{ display: 'inline-flex', background: 'rgba(255,255,255,0.06)', padding: 3, borderRadius: 8, gap: 3 }}>
                  <button
                    type="button"
                    style={{
                      padding: '5px 12px',
                      borderRadius: 6,
                      fontSize: 12,
                      fontWeight: 600,
                      background: locale === 'zh-CN' ? 'rgba(255,255,255,0.16)' : 'transparent',
                    }}
                    onClick={() => setLocale('zh-CN')}
                  >
                    简体中文
                  </button>
                  <button
                    type="button"
                    style={{
                      padding: '5px 12px',
                      borderRadius: 6,
                      fontSize: 12,
                      fontWeight: 600,
                      background: locale === 'en' ? 'rgba(255,255,255,0.16)' : 'transparent',
                    }}
                    onClick={() => setLocale('en')}
                  >
                    English
                  </button>
                </div>
              </div>

              {/* 4 Dark Theme Swatch Cards */}
              <div style={{ display: 'grid', gap: 10, paddingTop: 10, borderTop: '1px solid rgba(255,255,255,0.08)' }}>
                <div>
                  <div style={{ fontSize: 14, fontWeight: 550 }}>{t('settings.theme_title')}</div>
                  <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{t('settings.theme_desc')}</div>
                </div>
                <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 10 }}>
                  {MAC_THEMES.map((item) => {
                    const selected = macTheme === item.id;
                    return (
                      <button
                        key={item.id}
                        type="button"
                        data-testid={`mac-theme-${item.id}`}
                        style={{
                          padding: 10,
                          borderRadius: 10,
                          textAlign: 'left',
                          background: item.bg,
                          border: selected
                            ? `1.5px solid ${item.accent}`
                            : '1px solid rgba(255,255,255,0.1)',
                          display: 'grid',
                          gap: 6,
                        }}
                        onClick={() => setMacTheme(item.id)}
                      >
                        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                          <span style={{ width: 14, height: 14, borderRadius: 99, background: item.accent }} />
                          {selected && <Check size={12} color={item.accent} />}
                        </div>
                        <div style={{ fontSize: 12.5, fontWeight: 650 }}>{t(item.titleKey)}</div>
                        <div style={{ fontSize: 10.5, color: 'var(--text-muted)' }}>{t(item.descKey)}</div>
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Home Matrix Background Switch */}
              <label
                style={{
                  paddingTop: 10,
                  borderTop: '1px solid rgba(255,255,255,0.08)',
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  cursor: 'pointer',
                }}
              >
                <div>
                  <div style={{ fontSize: 14, fontWeight: 550 }}>{t('settings.matrix_bg_title')}</div>
                  <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{t('settings.matrix_bg_desc')}</div>
                </div>
                <input
                  type="checkbox"
                  checked={matrixBgEnabled}
                  onChange={(e) => setMatrixBgEnabled(e.target.checked)}
                />
              </label>
            </div>

            {/* Card 2: Detection & Clipping */}
            <div className="mac-glass-card" style={{ padding: 20, display: 'grid', gap: 16 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <Scissors size={15} color="var(--mac-accent)" />
                  <strong style={{ fontSize: 15 }}>{t('settings.section_detection_clipping')}</strong>
                </div>
                <span className="badge badge-amber mono">
                  {t('settings.clip_duration_summary', clipTotalDuration)}
                </span>
              </div>

              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 8 }}>
                {(['strict', 'balanced', 'loose'] as const).map((dm) => (
                  <button
                    key={dm}
                    type="button"
                    className="glass-card"
                    style={{
                      padding: 12,
                      textAlign: 'left',
                      borderColor:
                        store.settings.detectionMode === dm
                          ? 'var(--mac-accent)'
                          : undefined,
                    }}
                    onClick={() =>
                      store.setSettings((prev) => ({ ...prev, detectionMode: dm }))
                    }
                  >
                    <div style={{ fontWeight: 650, fontSize: 13 }}>{t(`settings.mode_${dm}`)}</div>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)', marginTop: 4 }}>
                      {t(`settings.mode_${dm}_desc`)}
                    </div>
                  </button>
                ))}
              </div>

              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 14 }}>
                <label className="glass-card" style={{ padding: 12, display: 'grid', gap: 6 }}>
                  <span style={{ fontSize: 12 }}>
                    {t('settings.lead_time')}:{' '}
                    <strong className="mono">{store.settings.leadSec.toFixed(1)}s</strong>
                  </span>
                  <input
                    type="range"
                    min={0.5}
                    max={10}
                    step={0.5}
                    value={store.settings.leadSec}
                    onChange={(e) =>
                      store.setSettings((prev) => ({ ...prev, leadSec: Number(e.target.value) }))
                    }
                  />
                </label>
                <label className="glass-card" style={{ padding: 12, display: 'grid', gap: 6 }}>
                  <span style={{ fontSize: 12 }}>
                    {t('settings.trail_time')}:{' '}
                    <strong className="mono">{store.settings.trailSec.toFixed(1)}s</strong>
                  </span>
                  <input
                    type="range"
                    min={0.5}
                    max={10}
                    step={0.5}
                    value={store.settings.trailSec}
                    onChange={(e) =>
                      store.setSettings((prev) => ({ ...prev, trailSec: Number(e.target.value) }))
                    }
                  />
                </label>
              </div>
            </div>

            {/* Card 3: About & V1 Free Public Beta (NO BYOK) */}
            <div className="mac-glass-card" style={{ padding: 20, display: 'grid', gap: 8 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <strong style={{ fontSize: 15 }}>ClipHoop · {t('beta.banner_title')}</strong>
                <span className="badge badge-emerald">{t('beta.badge')}</span>
              </div>
              <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                {t('beta.banner_desc')}
              </div>
              <div style={{ fontSize: 11.5, color: 'var(--text-muted)' }}>
                {t('beta.updater_desc')}
              </div>
            </div>
          </div>
        )}
      </main>

      {/* Camera Guide Sheet (macOS 3-Tab Modal) */}
      {showCameraGuide && (
        <CameraGuideModal variant="macos" onClose={() => setShowCameraGuide(false)} />
      )}

      {/* Export Studio Modal (PR-3.3 Multi-Mode Export) */}
      {showExportModal && (
        <div className="modal-backdrop" onClick={() => setShowExportModal(false)}>
          <div
            onClick={(e) => e.stopPropagation()}
            style={{
              width: 'min(880px, 94vw)',
              maxHeight: '90vh',
              overflowY: 'auto',
              padding: 20,
              borderRadius: 18,
              background: 'var(--mac-dark-bg)',
              border: '1px solid rgba(255,255,255,0.14)',
              position: 'relative',
            }}
          >
            <button
              type="button"
              className="mac-btn mac-btn-secondary mac-btn-compact"
              style={{ position: 'absolute', top: 16, right: 16 }}
              onClick={() => setShowExportModal(false)}
            >
              <X size={14} />
            </button>
            <ExportStudioPanel store={store} />
          </div>
        </div>
      )}

      {/* Shortcut Tips Modal (ShortcutTipsSheet.swift) */}
      {showShortcutTips && (
        <div className="modal-backdrop" onClick={() => setShowShortcutTips(false)}>
          <div
            onClick={(e) => e.stopPropagation()}
            style={{
              width: 'min(560px, 92vw)',
              padding: 22,
              borderRadius: 16,
              background: 'var(--mac-dark-bg)',
              border: '1px solid rgba(255,255,255,0.14)',
              display: 'grid',
              gap: 14,
            }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <strong style={{ fontSize: 16 }}>{t('library.tips_title')}</strong>
              <button type="button" className="mac-btn mac-btn-secondary mac-btn-compact" onClick={() => setShowShortcutTips(false)}>
                <X size={14} />
              </button>
            </div>
            <div style={{ fontSize: 12, color: 'var(--text-secondary)' }}>{t('library.tips_intro')}</div>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10, fontSize: 12 }}>
              <div className="glass-card" style={{ padding: 12, display: 'grid', gap: 6 }}>
                <strong>{t('library.tips_playback')}</strong>
                <div>↑ / ↓ · {t('library.tips_navigate')}</div>
                <div>← / → · {t('library.tips_seek')}</div>
              </div>
              <div className="glass-card" style={{ padding: 12, display: 'grid', gap: 6 }}>
                <strong>{t('library.tips_verdict')}</strong>
                <div>Enter · {t('library.tips_confirm')}</div>
                <div>X · {t('library.tips_exclude')}</div>
              </div>
              <div className="glass-card" style={{ padding: 12, display: 'grid', gap: 6 }}>
                <strong>{t('library.tips_players')}</strong>
                <div>1–9 · {t('library.tips_assign')}</div>
                <div>Ctrl+[ · {t('library.back_to_library')}</div>
              </div>
              <div className="glass-card" style={{ padding: 12, display: 'grid', gap: 6 }}>
                <strong>{t('library.tips_edit')}</strong>
                <div>Ctrl+Z / Shift+Z · {t('library.tips_undo')}</div>
                <div>Ctrl+E · {t('library.tips_merge_export')}</div>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
