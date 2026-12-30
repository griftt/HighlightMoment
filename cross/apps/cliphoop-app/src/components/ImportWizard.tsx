import React, { useEffect, useMemo, useState } from 'react';
import {
  Activity,
  AlertTriangle,
  ArrowDown,
  ArrowUp,
  Check,
  ChevronLeft,
  ChevronRight,
  Cpu,
  Crosshair,
  Film,
  FolderPlus,
  GripVertical,
  Layers,
  Link2,
  Pause,
  Play,
  RotateCw,
  SlidersHorizontal,
  Sparkles,
  Square,
  Video,
  X,
  ZoomIn,
  ZoomOut,
} from 'lucide-react';
import type { useClipHoopStore } from '../hooks/useClipHoopStore';
import { useI18n } from '../i18n/I18nContext';
import {
  canAdvanceWizardStep,
  type ImportWizardStep,
} from '../state/importWizardMachine';
import { DualThumbTimeRangeSlider } from './shared/DualThumbTimeRangeSlider';
import { VideoCanvasPlayer } from './VideoCanvasPlayer';

interface ImportWizardProps {
  store: ReturnType<typeof useClipHoopStore>;
  variant: 'desktop' | 'mobile';
  onFinishToReview: () => void;
  onStartAnalysis?: () => void;
}

function formatDuration(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds < 0) return '--:--';
  const total = Math.floor(seconds);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  return h > 0
    ? `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`
    : `${m}:${String(s).padStart(2, '0')}`;
}

export const ImportWizard: React.FC<ImportWizardProps> = ({
  store,
  variant,
  onFinishToReview,
  onStartAnalysis,
}) => {
  const { locale, t } = useI18n();
  const isCN = locale === 'zh-CN';
  const isMobile = variant === 'mobile';

  const [step, setStep] = useState<ImportWizardStep>('videos');
  const [furthestIndex, setFurthestIndex] = useState<number>(0);
  const [dragIndex, setDragIndex] = useState<number | null>(null);
  const [touchZoom, setTouchZoom] = useState<1 | 2 | 3>(1);
  const [thumbsByPath, setThumbsByPath] = useState<Record<string, string>>({});
  const [analysisStartedInsideWizard, setAnalysisStartedInsideWizard] =
    useState(false);

  // 1:1 macOS ImportWizardView.swift: default 3 steps (video -> orientation -> output);
  // dynamically inserts 'rim' step ONLY when manualRimEnabled is toggled ON.
  const activeSteps: ImportWizardStep[] = useMemo(
    () =>
      store.importDraft.manualRimEnabled
        ? ['videos', 'orientation', 'rim', 'analyze']
        : ['videos', 'orientation', 'analyze'],
    [store.importDraft.manualRimEnabled]
  );

  // If manualRimEnabled gets turned off while sitting on 'rim', jump cleanly to 'analyze' (output)
  useEffect(() => {
    if (!store.importDraft.manualRimEnabled && step === 'rim') {
      setStep('analyze');
    }
  }, [step, store.importDraft.manualRimEnabled]);

  // Fetch real first-frame thumbnails via Tauri FFmpeg (extractVideoFrame) for newly added videos
  useEffect(() => {
    let cancelled = false;
    const sources = store.importDraft.sources;
    const missing = sources.filter(
      (s) => s.path && !thumbsByPath[s.path] && !s.path.startsWith('mock://')
    );
    if (missing.length === 0) return;

    void (async () => {
      for (const src of missing) {
        if (cancelled) break;
        try {
          const seekSec = Math.min(1.0, Math.max(0.1, src.durationSec * 0.08));
          const frame = await store.client.extractFrame(
            src.path,
            seekSec,
            320,
            'jpeg'
          );
          if (!cancelled && frame?.dataBase64) {
            const mime =
              frame.format === 'webp' ? 'image/webp' : 'image/jpeg';
            setThumbsByPath((prev) => ({
              ...prev,
              [src.path]: `data:${mime};base64,${frame.dataBase64}`,
            }));
          }
        } catch {
          // Keep sleek court placeholder if extraction unavailable
        }
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [store.client, store.importDraft.sources, thumbsByPath]);

  const currentIndex = Math.max(0, activeSteps.indexOf(step));
  const advanceCheck = canAdvanceWizardStep(step, store.importDraft);
  const firstSource = store.importDraft.sources[0];
  const isDynamicCamera = store.importDraft.cameraMode === 'dynamic';
  const isBatch = store.importDraft.sources.length > 1;

  const stepMeta: Record<
    ImportWizardStep,
    { label: string; icon: React.ReactNode }
  > = {
    videos: { label: t('import.step_video'), icon: <Film size={12} /> },
    orientation: {
      label: t('import.step_orientation'),
      icon: <RotateCw size={12} />,
    },
    rim: { label: t('import.step_rim'), icon: <Crosshair size={12} /> },
    analyze: { label: t('import.step_output'), icon: <Play size={12} /> },
  };

  const goNext = () => {
    if (!advanceCheck.ok) return;
    const nextIdx = Math.min(activeSteps.length - 1, currentIndex + 1);
    setStep(activeSteps[nextIdx]);
    setFurthestIndex((prev) => Math.max(prev, nextIdx));
  };

  const goPrev = () => {
    if (analysisStartedInsideWizard) {
      void store.stopAnalysis();
      setAnalysisStartedInsideWizard(false);
    }
    const prevIdx = Math.max(0, currentIndex - 1);
    setStep(activeSteps[prevIdx]);
  };

  const handleConfirmStart = async () => {
    if (store.importDraft.sources.length === 0) return;
    setAnalysisStartedInsideWizard(true);
    onStartAnalysis?.();
    await store.startAnalysis();
  };

  // Summary helpers matching ImportStepOutputView.swift
  const rangeSummary = useMemo(() => {
    const trimmed = store.importDraft.sources.filter(
      (s) => s.rangeStartSec > 0.5 || s.rangeEndSec < s.durationSec - 0.5
    );
    if (trimmed.length === 0) {
      return isCN ? '完整视频' : 'Full video';
    }
    if (trimmed.length === 1) {
      const s = trimmed[0];
      return `${formatDuration(s.rangeStartSec)} – ${formatDuration(s.rangeEndSec)}`;
    }
    return isCN
      ? `已自定义 ${trimmed.length} 段范围`
      : `Custom (${trimmed.length} clips)`;
  }, [isCN, store.importDraft.sources]);

  const rimSummary = useMemo(() => {
    const count = store.importDraft.manualRimBoxes.length;
    if (!store.importDraft.manualRimEnabled || count === 0) {
      return isCN ? '自动识别篮筐' : 'Auto Rim Detection';
    }
    const tier =
      count >= 12
        ? isCN
          ? '完美'
          : 'Perfect'
        : count >= 8
          ? isCN
            ? '优秀'
            : 'Excellent'
          : count >= 3
            ? isCN
              ? '可用'
              : 'Usable'
            : isCN
              ? '不足'
              : 'Insufficient';
    return isCN ? `手动标注 ${count} 帧（${tier}）` : `Manual ${count} frames (${tier})`;
  }, [isCN, store.importDraft.manualRimBoxes.length, store.importDraft.manualRimEnabled]);

  const canGoNext = useMemo(() => {
    if (store.importDraft.sources.length === 0) return false;
    if (step === 'rim' && store.importDraft.manualRimEnabled) {
      return store.importDraft.manualRimBoxes.length >= 3;
    }
    return advanceCheck.ok;
  }, [
    advanceCheck.ok,
    step,
    store.importDraft.manualRimBoxes.length,
    store.importDraft.manualRimEnabled,
    store.importDraft.sources.length,
  ]);

  return (
    <section
      data-testid="import-wizard"
      style={{
        flex: 1,
        minHeight: 0,
        width: '100%',
        display: 'flex',
        flexDirection: 'column',
        background:
          'linear-gradient(155deg, var(--mac-dark-bg, #0C0D10) 0%, #0D1017 100%)',
      }}
    >
      {/* 1:1 macOS Step Bar (Circular icon nodes + connecting progress lines) */}
      <div
        data-testid="mac-wizard-stepbar"
        style={{
          padding: isMobile ? '12px 16px' : '16px 30px',
          borderBottom: '1px solid rgba(255, 255, 255, 0.08)',
          display: 'flex',
          alignItems: 'center',
          flexShrink: 0,
        }}
      >
        {activeSteps.map((stepKey, idx) => {
          const isActive = stepKey === step;
          const isDone = idx < currentIndex;
          const isReachable = idx <= Math.max(furthestIndex, currentIndex);
          const tint = isDone
            ? '#30D159'
            : isActive
              ? 'var(--mac-accent, #FA8C17)'
              : 'rgba(255,255,255,0.38)';

          return (
            <React.Fragment key={stepKey}>
              <button
                type="button"
                data-testid={`wizard-step-${stepKey}`}
                disabled={!isReachable}
                onClick={() => {
                  if (isReachable && stepKey !== step) {
                    setStep(stepKey);
                  }
                }}
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: 8,
                  padding: '2px 4px',
                  opacity: isReachable ? 1 : 0.65,
                  cursor: isReachable ? 'pointer' : 'default',
                  flexShrink: 0,
                }}
              >
                <span
                  style={{
                    width: 28,
                    height: 28,
                    borderRadius: 999,
                    display: 'grid',
                    placeItems: 'center',
                    background: isDone
                      ? '#30D159'
                      : isActive
                        ? 'var(--mac-accent, #FA8C17)'
                        : 'rgba(255,255,255,0.06)',
                    border: `1px solid ${isActive || isDone ? tint : 'rgba(255,255,255,0.12)'}`,
                    color: isActive || isDone ? '#0C0D10' : tint,
                  }}
                >
                  {isDone ? <Check size={12} strokeWidth={2.8} /> : stepMeta[stepKey].icon}
                </span>
                <span
                  style={{
                    fontSize: 12.5,
                    fontWeight: isActive ? 700 : 500,
                    color: isActive ? '#FFFFFF' : tint,
                    whiteSpace: 'nowrap',
                  }}
                >
                  {stepMeta[stepKey].label}
                </span>
              </button>

              {idx < activeSteps.length - 1 && (
                <div
                  style={{
                    flex: 1,
                    height: 2,
                    marginInline: 10,
                    borderRadius: 999,
                    background:
                      idx < currentIndex
                        ? 'var(--mac-accent, #FA8C17)'
                        : 'rgba(255, 255, 255, 0.12)',
                    transition: 'background 200ms ease',
                  }}
                />
              )}
            </React.Fragment>
          );
        })}
      </div>

      {/* Main Content Area — flex: 1 fills viewport height cleanly, zero lower black void */}
      <div
        style={{
          flex: 1,
          minHeight: 0,
          overflowY: 'auto',
          display: 'flex',
          flexDirection: 'column',
        }}
      >
        {/* ============================================================
            STEP 1: ImportStepVideoView.swift (Thumbnails + DualThumbTimeRangeSlider)
            ============================================================ */}
        {step === 'videos' && (
          <div
            style={{
              flex: 1,
              padding: isMobile ? 16 : 26,
              display: 'flex',
              flexDirection: 'column',
              gap: 14,
              maxWidth: 960,
              width: '100%',
              margin: '0 auto',
            }}
          >
            {/* Header Row */}
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                gap: 12,
                flexWrap: 'wrap',
              }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}>
                <strong style={{ fontSize: 16, fontWeight: 700, color: '#FFFFFF' }}>
                  {t('import.video_list_title', store.importDraft.sources.length)}
                </strong>
                {isBatch && (
                  <span
                    style={{
                      padding: '2px 8px',
                      borderRadius: 999,
                      fontSize: 10.5,
                      fontWeight: 700,
                      color: '#30D159',
                      background: 'rgba(48, 209, 89, 0.16)',
                    }}
                  >
                    {isCN ? '多段连续录像' : 'Chaptered Series'}
                  </span>
                )}
              </div>

              <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                <input
                  className="input-glass"
                  style={{ width: isMobile ? 160 : 230, padding: '6px 10px', fontSize: 12.5 }}
                  value={store.importDraft.sessionName}
                  onChange={(e) =>
                    store.setImportDraft((prev) => ({
                      ...prev,
                      sessionName: e.target.value,
                    }))
                  }
                  placeholder={t('library.session_name_placeholder')}
                />
                <button
                  type="button"
                  className="mac-btn mac-btn-secondary mac-btn-compact"
                  data-testid="wizard-pick-videos-btn"
                  onClick={() => void store.pickSources()}
                >
                  <FolderPlus size={13} />
                  {t('dashboard.select_panel_title')}
                </button>
              </div>
            </div>

            {store.importDraft.sources.length === 0 ? (
              <div
                style={{
                  flex: 1,
                  minHeight: 260,
                  borderRadius: 14,
                  border: '1px dashed rgba(255,255,255,0.14)',
                  background: 'rgba(255,255,255,0.025)',
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'center',
                  justifyContent: 'center',
                  gap: 12,
                  color: 'var(--text-secondary)',
                }}
              >
                <Film size={34} color="rgba(255,255,255,0.35)" />
                <div style={{ fontSize: 13 }}>{t('dashboard.import_subtitle')}</div>
                <button
                  type="button"
                  className="mac-btn mac-btn-primary mac-btn-compact"
                  onClick={() => void store.pickSources()}
                >
                  <FolderPlus size={14} />
                  {t('dashboard.select_panel_title')}
                </button>
              </div>
            ) : (
              <>
                <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                  {t('import.video_range_hint')}
                </div>

                {/* Video Cards List */}
                <div style={{ display: 'grid', gap: 10 }}>
                  {store.importDraft.sources.map((src, idx) => {
                    const thumbUrl = thumbsByPath[src.path];
                    return (
                      <div
                        key={src.id}
                        data-testid={`wizard-source-row-${idx}`}
                        draggable
                        onDragStart={() => setDragIndex(idx)}
                        onDragOver={(e) => e.preventDefault()}
                        onDrop={() => {
                          if (dragIndex !== null && dragIndex !== idx) {
                            store.moveSource(dragIndex, idx);
                          }
                          setDragIndex(null);
                        }}
                        style={{
                          padding: 12,
                          borderRadius: 12,
                          background: 'rgba(255, 255, 255, 0.04)',
                          border: '1px solid rgba(255, 255, 255, 0.08)',
                          display: 'grid',
                          gap: 12,
                        }}
                      >
                        {/* Top Info Row: 128x72 Thumbnail + Filename & Meta + Actions */}
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 12,
                          }}
                        >
                          {/* 128x72 Video First-Frame Thumbnail (matches ImportStepVideoView.swift) */}
                          <div
                            data-testid={`wizard-source-thumb-${idx}`}
                            style={{
                              position: 'relative',
                              width: 128,
                              height: 72,
                              borderRadius: 8,
                              overflow: 'hidden',
                              flexShrink: 0,
                              background:
                                'radial-gradient(circle at 68% 30%, rgba(250,140,23,0.22), #090A0D 76%)',
                              border: '1px solid rgba(255, 255, 255, 0.1)',
                              display: 'grid',
                              placeItems: 'center',
                            }}
                          >
                            {thumbUrl ? (
                              <img
                                src={thumbUrl}
                                alt={src.fileName}
                                style={{
                                  width: '100%',
                                  height: '100%',
                                  objectFit: 'cover',
                                  transform: store.importDraft.rotate180
                                    ? 'rotate(180deg)'
                                    : undefined,
                                }}
                              />
                            ) : (
                              <div
                                style={{
                                  display: 'grid',
                                  placeItems: 'center',
                                  gap: 3,
                                  color: 'rgba(255,255,255,0.55)',
                                }}
                              >
                                <Film size={18} color="var(--mac-accent, #FA8C17)" />
                                <span
                                  className="mono"
                                  style={{ fontSize: 9.5, letterSpacing: '0.4px' }}
                                >
                                  {src.width}×{src.height}
                                </span>
                              </div>
                            )}
                            <span
                              className="mono"
                              style={{
                                position: 'absolute',
                                right: 5,
                                bottom: 4,
                                padding: '1px 5px',
                                borderRadius: 4,
                                fontSize: 9.5,
                                fontWeight: 600,
                                background: 'rgba(0,0,0,0.72)',
                                color: '#FFFFFF',
                              }}
                            >
                              {formatDuration(src.durationSec)}
                            </span>
                          </div>

                          <div style={{ flex: 1, minWidth: 0, display: 'grid', gap: 4 }}>
                            <div
                              style={{
                                display: 'flex',
                                alignItems: 'center',
                                gap: 6,
                                minWidth: 0,
                              }}
                            >
                              <GripVertical
                                size={13}
                                color="rgba(255,255,255,0.34)"
                                style={{ flexShrink: 0 }}
                              />
                              <span
                                style={{
                                  fontSize: 13.5,
                                  fontWeight: 600,
                                  color: '#FFFFFF',
                                  overflow: 'hidden',
                                  textOverflow: 'ellipsis',
                                  whiteSpace: 'nowrap',
                                }}
                              >
                                {idx + 1}. {src.fileName}
                              </span>
                            </div>
                            <div
                              className="mono"
                              style={{
                                fontSize: 11,
                                color: 'var(--text-muted)',
                                display: 'flex',
                                alignItems: 'center',
                                gap: 8,
                                flexWrap: 'wrap',
                              }}
                            >
                              <span>{formatDuration(src.durationSec)}</span>
                              <span>·</span>
                              <span>
                                {src.width}×{src.height}
                              </span>
                              <span>·</span>
                              <span>{Math.round(src.fps)}fps</span>
                            </div>
                          </div>

                          <div style={{ display: 'flex', alignItems: 'center', gap: 4 }}>
                            {store.importDraft.sources.length > 1 && (
                              <>
                                <button
                                  type="button"
                                  className="mac-btn mac-btn-subtle mac-btn-compact"
                                  style={{ padding: 6 }}
                                  aria-label={`Move ${src.fileName} up`}
                                  disabled={idx === 0}
                                  onClick={() => store.moveSource(idx, idx - 1)}
                                >
                                  <ArrowUp size={12} />
                                </button>
                                <button
                                  type="button"
                                  className="mac-btn mac-btn-subtle mac-btn-compact"
                                  style={{ padding: 6 }}
                                  aria-label={`Move ${src.fileName} down`}
                                  disabled={idx === store.importDraft.sources.length - 1}
                                  onClick={() => store.moveSource(idx, idx + 1)}
                                >
                                  <ArrowDown size={12} />
                                </button>
                              </>
                            )}
                            <button
                              type="button"
                              aria-label={`Remove ${src.fileName}`}
                              onClick={() => store.removeSource(src.id)}
                              style={{
                                width: 26,
                                height: 26,
                                borderRadius: 999,
                                display: 'grid',
                                placeItems: 'center',
                                color: 'rgba(255,255,255,0.42)',
                                background: 'rgba(255,255,255,0.05)',
                              }}
                            >
                              <X size={13} />
                            </button>
                          </div>
                        </div>

                        {/* Bottom Range Row: exact macOS DualThumbTimeRangeSlider */}
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 10,
                          }}
                        >
                          <span
                            className="mono"
                            style={{
                              width: 52,
                              fontSize: 11.5,
                              fontWeight: 650,
                              color: '#30D159',
                              flexShrink: 0,
                            }}
                          >
                            {formatDuration(src.rangeStartSec)}
                          </span>

                          <DualThumbTimeRangeSlider
                            startValue={src.rangeStartSec}
                            endValue={src.rangeEndSec}
                            totalDuration={Math.max(1, src.durationSec)}
                            minSpan={Math.min(5, Math.max(1, src.durationSec))}
                            onChange={(nextStart, nextEnd) =>
                              store.setSourceTimeRange(src.id, nextStart, nextEnd)
                            }
                          />

                          <span
                            className="mono"
                            style={{
                              width: 52,
                              textAlign: 'right',
                              fontSize: 11.5,
                              fontWeight: 650,
                              color: 'var(--mac-accent, #FA8C17)',
                              flexShrink: 0,
                            }}
                          >
                            {formatDuration(src.rangeEndSec)}
                          </span>
                        </div>
                      </div>
                    );
                  })}
                </div>

                {/* Same-Game Merge Card (matches ImportStepOutputView mergeToggle styling) */}
                <label
                  style={{
                    marginTop: 'auto',
                    padding: '12px 14px',
                    borderRadius: 12,
                    background: store.importDraft.mergeAsSameGame
                      ? 'color-mix(in srgb, var(--mac-accent) 8%, transparent)'
                      : 'rgba(255,255,255,0.025)',
                    border: store.importDraft.mergeAsSameGame
                      ? '1px solid color-mix(in srgb, var(--mac-accent) 32%, transparent)'
                      : '1px solid rgba(255,255,255,0.07)',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: 12,
                    cursor: 'pointer',
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <Link2 size={15} color="var(--mac-accent, #FA8C17)" />
                    <div>
                      <div style={{ fontSize: 13, fontWeight: 600, color: '#FFFFFF' }}>
                        {t('import.same_game_toggle')}
                      </div>
                      <div style={{ fontSize: 11.5, color: 'var(--text-muted)', marginTop: 2 }}>
                        {t('import.same_game_desc')}
                      </div>
                    </div>
                  </div>
                  <input
                    type="checkbox"
                    checked={store.importDraft.mergeAsSameGame}
                    onChange={(e) =>
                      store.setImportDraft((prev) => ({
                        ...prev,
                        mergeAsSameGame: e.target.checked,
                      }))
                    }
                  />
                </label>
              </>
            )}
          </div>
        )}

        {/* ============================================================
            STEP 2: ImportStepOrientationView.swift (Preview + CameraMode + ManualRim)
            ============================================================ */}
        {step === 'orientation' && (
          <div
            style={{
              flex: 1,
              padding: isMobile ? 16 : 26,
              display: 'flex',
              flexDirection: 'column',
              gap: 14,
              maxWidth: 960,
              width: '100%',
              margin: '0 auto',
            }}
          >
            {/* Header + 180° Rotate Button */}
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                gap: 12,
              }}
            >
              <strong style={{ fontSize: 16, fontWeight: 700, color: '#FFFFFF' }}>
                {t('import.orientation_title')}
              </strong>
              <button
                type="button"
                data-testid="wizard-rotate-180-btn"
                onClick={() =>
                  store.setImportDraft((prev) => ({
                    ...prev,
                    rotate180: !prev.rotate180,
                  }))
                }
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: 6,
                  padding: '7px 12px',
                  borderRadius: 8,
                  fontSize: 12,
                  fontWeight: 600,
                  background: store.importDraft.rotate180
                    ? 'color-mix(in srgb, var(--mac-accent) 26%, transparent)'
                    : 'rgba(255,255,255,0.08)',
                  color: store.importDraft.rotate180
                    ? 'var(--mac-accent, #FA8C17)'
                    : 'rgba(255,255,255,0.9)',
                  border: store.importDraft.rotate180
                    ? '1px solid var(--mac-accent, #FA8C17)'
                    : '1px solid rgba(255,255,255,0.15)',
                }}
              >
                <RotateCw size={13} />
                {store.importDraft.rotate180
                  ? t('import.rotate_on')
                  : t('import.rotate_180')}
              </button>
            </div>

            {/* Flexible Preview Canvas with 180° orange corner badge */}
            <div style={{ position: 'relative', flex: '1 1 auto' }}>
              <VideoCanvasPlayer
                client={store.client}
                sourcePath={firstSource?.path ?? 'mock://court_game.mp4'}
                title={firstSource?.fileName ?? 'Preview'}
                durationSec={firstSource?.durationSec ?? 120}
                rotate180={store.importDraft.rotate180}
                onToggleRotate180={() =>
                  store.setImportDraft((prev) => ({
                    ...prev,
                    rotate180: !prev.rotate180,
                  }))
                }
              />
              {store.importDraft.rotate180 && (
                <span
                  className="mono"
                  style={{
                    position: 'absolute',
                    top: 12,
                    right: 12,
                    padding: '4px 8px',
                    borderRadius: 6,
                    fontSize: 11,
                    fontWeight: 700,
                    background: 'var(--mac-accent, #FA8C17)',
                    color: '#FFFFFF',
                    pointerEvents: 'none',
                  }}
                >
                  180°
                </span>
              )}
            </div>

            <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
              {t('import.rotate_hint')}
            </div>

            {/* Camera Mode Segmented Card (matches ImportStepOrientationView cameraModeCard) */}
            <div
              style={{
                padding: 14,
                borderRadius: 12,
                background: 'rgba(255,255,255,0.04)',
                border: '1px solid rgba(255,255,255,0.07)',
                display: 'grid',
                gap: 8,
              }}
            >
              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  gap: 12,
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <Video size={14} color="var(--mac-accent, #FA8C17)" />
                  <strong style={{ fontSize: 13 }}>
                    {t('settings.camera_mode')}
                  </strong>
                </div>
                <div
                  style={{
                    display: 'grid',
                    gridTemplateColumns: '1fr 1fr',
                    padding: 3,
                    borderRadius: 8,
                    background: 'rgba(255,255,255,0.06)',
                    border: '1px solid rgba(255,255,255,0.08)',
                    minWidth: 196,
                  }}
                >
                  {(['fixed', 'dynamic'] as const).map((cm) => {
                    const active = store.importDraft.cameraMode === cm;
                    return (
                      <button
                        key={cm}
                        type="button"
                        data-testid={`wizard-camera-${cm}`}
                        onClick={() =>
                          store.setImportDraft((prev) => ({
                            ...prev,
                            cameraMode: cm,
                            manualRimEnabled:
                              cm === 'dynamic' ? false : prev.manualRimEnabled,
                          }))
                        }
                        style={{
                          padding: '5px 10px',
                          borderRadius: 6,
                          fontSize: 12,
                          fontWeight: active ? 650 : 500,
                          background: active
                            ? 'var(--mac-accent, #FA8C17)'
                            : 'transparent',
                          color: active ? '#0C0D10' : 'rgba(255,255,255,0.72)',
                        }}
                      >
                        {cm === 'fixed'
                          ? t('settings.camera_mode_fixed')
                          : t('settings.camera_mode_dynamic')}
                      </button>
                    );
                  })}
                </div>
              </div>
              <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                {isDynamicCamera
                  ? t('import.camera_mode_dynamic_desc')
                  : t('import.camera_mode_fixed_desc')}
              </div>
            </div>

            {/* Manual Rim Marking Toggle Card (inserts Step 3 'rim' when ON) */}
            <label
              style={{
                padding: 14,
                borderRadius: 12,
                background: store.importDraft.manualRimEnabled
                  ? 'color-mix(in srgb, var(--mac-accent) 8%, transparent)'
                  : 'rgba(255,255,255,0.02)',
                border: store.importDraft.manualRimEnabled
                  ? '1px solid color-mix(in srgb, var(--mac-accent) 32%, transparent)'
                  : '1px solid rgba(255,255,255,0.06)',
                opacity: isDynamicCamera ? 0.6 : 1,
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                gap: 12,
                cursor: isDynamicCamera ? 'not-allowed' : 'pointer',
              }}
            >
              <div style={{ display: 'grid', gap: 3 }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <Crosshair
                    size={14}
                    color={
                      isDynamicCamera
                        ? 'var(--text-muted)'
                        : 'var(--mac-accent, #FA8C17)'
                    }
                  />
                  <strong style={{ fontSize: 13 }}>
                    {t('import.manual_rim_toggle')}
                  </strong>
                </div>
                <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                  {isDynamicCamera
                    ? isCN
                      ? '动态机位每帧自动追踪篮筐，无需手动标注。'
                      : 'Dynamic camera tracks the rim every frame automatically.'
                    : isCN
                      ? '开启后将在下一步插入「手动标筐」页面，适合远景或复杂背景精准锁筐。'
                      : 'Inserts the manual hoop calibration step for distant or cluttered backgrounds.'}
                </div>
              </div>
              <input
                type="checkbox"
                data-testid="wizard-manual-rim-toggle"
                checked={store.importDraft.manualRimEnabled}
                disabled={isDynamicCamera}
                onChange={(e) =>
                  store.setImportDraft((prev) => ({
                    ...prev,
                    manualRimEnabled: e.target.checked,
                  }))
                }
              />
            </label>
          </div>
        )}

        {/* ============================================================
            STEP 3 (Conditional): ImportStepRimMarkView — 16 Frames + 3/8/12 Quality Bar
            ============================================================ */}
        {step === 'rim' && (
          <div
            style={{
              flex: 1,
              padding: isMobile ? 16 : 26,
              display: 'flex',
              flexDirection: 'column',
              gap: 12,
              maxWidth: 960,
              width: '100%',
              margin: '0 auto',
            }}
          >
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                gap: 10,
              }}
            >
              <div>
                <strong style={{ fontSize: 16 }}>
                  {t('import.step_rim')}
                </strong>
                <div style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>
                  {isCN
                    ? '拖拽框选篮筐位置，标满 3 帧即可解锁开始，8/12 帧更精准。'
                    : 'Drag around the rim on candidate frames. 3 marks unlock analysis; 8/12 for peak precision.'}
                </div>
              </div>

              <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                <button
                  type="button"
                  className="mac-btn mac-btn-secondary mac-btn-compact"
                  disabled={touchZoom === 1}
                  onClick={() => setTouchZoom((z) => (z === 3 ? 2 : 1))}
                >
                  <ZoomOut size={13} />
                </button>
                <span className="badge mono" data-testid="rim-zoom-level">
                  {touchZoom}×
                </span>
                <button
                  type="button"
                  className="mac-btn mac-btn-secondary mac-btn-compact"
                  disabled={touchZoom === 3}
                  onClick={() => setTouchZoom((z) => (z === 1 ? 2 : 3))}
                >
                  <ZoomIn size={13} />
                </button>
              </div>
            </div>

            <div style={{ overflow: 'hidden', borderRadius: 14 }}>
              <div
                style={{
                  transform: `scale(${touchZoom})`,
                  transformOrigin: '50% 30%',
                  transition: 'transform 160ms ease',
                }}
              >
                <VideoCanvasPlayer
                  client={store.client}
                  sourcePath={firstSource?.path ?? 'mock://court_game.mp4'}
                  durationSec={firstSource?.durationSec ?? 120}
                  rotate180={store.importDraft.rotate180}
                  rimMarkMode
                  candidateFrameCount={16}
                  rimBoxes={store.importDraft.manualRimBoxes}
                  onRimBoxesChange={(boxes) =>
                    store.setImportDraft((prev) => ({
                      ...prev,
                      manualRimBoxes: boxes,
                    }))
                  }
                />
              </div>
            </div>

            {store.importDraft.manualRimBoxes.length < 3 && (
              <div className="badge badge-amber">
                {t(
                  'import.rim_min_hint',
                  3,
                  Math.max(0, 3 - store.importDraft.manualRimBoxes.length)
                )}
              </div>
            )}
          </div>
        )}

        {/* ============================================================
            STEP 4: ImportStepOutputView.swift (Confirmation Summary -> Start)
            ============================================================ */}
        {step === 'analyze' && !analysisStartedInsideWizard && (
          <div
            data-testid="mac-wizard-output-step"
            style={{
              flex: 1,
              padding: isMobile ? 16 : 26,
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              justifyContent: 'center',
              gap: 18,
              maxWidth: 640,
              width: '100%',
              margin: '0 auto',
            }}
          >
            {/* 72x72 Glowing Sparkles Hero */}
            <div style={{ textAlign: 'center', display: 'grid', justifyItems: 'center', gap: 10 }}>
              <div
                style={{
                  width: 72,
                  height: 72,
                  borderRadius: 999,
                  background:
                    'linear-gradient(135deg, color-mix(in srgb, var(--mac-accent) 24%, transparent), rgba(56,156,255,0.12))',
                  border:
                    '1px solid color-mix(in srgb, var(--mac-accent) 30%, transparent)',
                  display: 'grid',
                  placeItems: 'center',
                }}
              >
                <Sparkles size={28} color="var(--mac-accent, #FA8C17)" />
              </div>
              <div style={{ fontSize: 20, fontWeight: 700, color: '#FFFFFF' }}>
                {isCN ? '准备就绪，即将开始识别' : 'Ready to Detect Highlights'}
              </div>
              <div style={{ fontSize: 12.5, color: 'var(--text-muted)' }}>
                {isBatch && store.importDraft.mergeAsSameGame
                  ? isCN
                    ? `共 ${store.importDraft.sources.length} 段录像将合并为同一场比赛进行本地离线识别`
                    : `${store.importDraft.sources.length} segments will be merged into one game session offline`
                  : isCN
                    ? `共 ${store.importDraft.sources.length} 个视频将按本地离线模型自动识别进球`
                    : `${store.importDraft.sources.length} video(s) ready for 100% on-device goal detection`}
              </div>
            </div>

            {/* 2-Column 6-Stat Summary Grid (1:1 ImportStepOutputView.swift, zero BYOK) */}
            <div
              style={{
                width: '100%',
                display: 'grid',
                gridTemplateColumns: '1fr 1fr',
                gap: 12,
              }}
            >
              {[
                {
                  icon: <Film size={14} />,
                  color: 'var(--mac-accent, #FA8C17)',
                  label: isCN ? '视频数量' : 'Videos',
                  value: `${store.importDraft.sources.length}`,
                },
                {
                  icon: <SlidersHorizontal size={14} />,
                  color: '#30D159',
                  label: isCN ? '识别范围' : 'Time Range',
                  value: rangeSummary,
                },
                {
                  icon: <RotateCw size={14} />,
                  color: '#389CFF',
                  label: isCN ? '画面方向' : 'Orientation',
                  value: store.importDraft.rotate180
                    ? isCN
                      ? '已旋转 180°'
                      : 'Rotated 180°'
                    : isCN
                      ? '保持原方向'
                      : 'Original',
                },
                {
                  icon: <Crosshair size={14} />,
                  color: store.importDraft.manualRimEnabled ? '#30D159' : 'rgba(255,255,255,0.6)',
                  label: isCN ? '篮筐定位' : 'Rim Tracking',
                  value: rimSummary,
                },
                {
                  icon: <Video size={14} />,
                  color: 'var(--mac-accent, #FA8C17)',
                  label: t('settings.camera_mode'),
                  value: isDynamicCamera
                    ? t('settings.camera_mode_dynamic')
                    : t('settings.camera_mode_fixed'),
                },
                {
                  icon: <Cpu size={14} />,
                  color: '#389CFF',
                  label: isCN ? '检测灵敏度' : 'Detection Mode',
                  value: t(`settings.mode_${store.settings.detectionMode}`),
                },
              ].map((item) => (
                <div
                  key={item.label}
                  style={{
                    padding: '10px 12px',
                    borderRadius: 12,
                    background: 'rgba(255,255,255,0.04)',
                    border: '1px solid rgba(255,255,255,0.07)',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 12,
                  }}
                >
                  <span
                    style={{
                      width: 34,
                      height: 34,
                      borderRadius: 9,
                      background: 'rgba(255,255,255,0.06)',
                      color: item.color,
                      display: 'grid',
                      placeItems: 'center',
                      flexShrink: 0,
                    }}
                  >
                    {item.icon}
                  </span>
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                      {item.label}
                    </div>
                    <div
                      style={{
                        fontSize: 13,
                        fontWeight: 600,
                        color: 'rgba(255,255,255,0.92)',
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                        whiteSpace: 'nowrap',
                      }}
                    >
                      {item.value}
                    </div>
                  </div>
                </div>
              ))}
            </div>

            {isBatch && (
              <div
                style={{
                  width: '100%',
                  padding: '10px 12px',
                  borderRadius: 12,
                  background: 'rgba(255,255,255,0.04)',
                  border: '1px solid rgba(255,255,255,0.07)',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                  <Layers size={14} color="var(--mac-accent, #FA8C17)" />
                  <span style={{ fontSize: 12.5, fontWeight: 600 }}>
                    {t('import.same_game_toggle')}
                  </span>
                </div>
                <input
                  type="checkbox"
                  checked={store.importDraft.mergeAsSameGame}
                  onChange={(e) =>
                    store.setImportDraft((prev) => ({
                      ...prev,
                      mergeAsSameGame: e.target.checked,
                    }))
                  }
                />
              </div>
            )}

            {store.importDraft.manualRimEnabled &&
              store.importDraft.manualRimBoxes.length === 0 && (
                <div
                  style={{
                    width: '100%',
                    padding: 12,
                    borderRadius: 10,
                    background: 'rgba(250, 204, 21, 0.1)',
                    border: '1px solid rgba(250, 204, 21, 0.28)',
                    display: 'flex',
                    alignItems: 'center',
                    gap: 8,
                    fontSize: 12,
                    color: 'rgba(255,255,255,0.88)',
                  }}
                >
                  <AlertTriangle size={14} color="#FACC15" />
                  <span>
                    {isCN
                      ? '未标注任何篮筐帧，将自动回退为 AI 自动识筐。'
                      : 'No rim frames marked; will automatically fall back to AI rim detection.'}
                  </span>
                </div>
              )}
          </div>
        )}

        {/* Inline Live Analysis Progress fallback (when hosted outside DesktopApp LiveVisionMonitor) */}
        {step === 'analyze' && analysisStartedInsideWizard && (
          <div
            style={{
              flex: 1,
              padding: 26,
              display: 'grid',
              alignContent: 'center',
              gap: 16,
              maxWidth: 720,
              width: '100%',
              margin: '0 auto',
            }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                <Activity size={18} color="var(--mac-accent, #FA8C17)" />
                <strong style={{ fontSize: 18 }}>
                  {store.analysisProgress?.stage === 'done'
                    ? t('summary.done_title')
                    : store.analysisProgress?.stage === 'stopped'
                      ? t('summary.stopped_title')
                      : t('island.analyzing')}
                </strong>
              </div>
              <div style={{ display: 'flex', gap: 8 }}>
                {store.analysisProgress?.stage === 'done' ? (
                  <button
                    type="button"
                    className="mac-btn mac-btn-primary mac-btn-regular"
                    onClick={onFinishToReview}
                  >
                    {t('summary.btn_review')}
                  </button>
                ) : (
                  <>
                    <button
                      type="button"
                      className="mac-btn mac-btn-secondary mac-btn-compact"
                      onClick={() => void store.togglePauseAnalysis()}
                    >
                      {store.analysisPaused ? <Play size={13} /> : <Pause size={13} />}
                      {store.analysisPaused ? t('dashboard.resume') : t('dashboard.pause')}
                    </button>
                    <button
                      type="button"
                      className="mac-btn mac-btn-destructive mac-btn-compact"
                      data-testid="wizard-cancel-analysis-btn"
                      onClick={() => void store.stopAnalysis()}
                    >
                      <Square size={13} />
                      {t('dashboard.terminate')}
                    </button>
                  </>
                )}
              </div>
            </div>
            <div
              style={{
                height: 8,
                borderRadius: 999,
                background: 'rgba(255,255,255,0.08)',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  width: `${store.analysisProgress?.progressPct ?? 0}%`,
                  height: '100%',
                  background:
                    'linear-gradient(90deg, var(--mac-accent, #FA8C17) 0%, #FFFFFF 100%)',
                  transition: 'width 200ms ease',
                }}
              />
            </div>
          </div>
        )}
      </div>

      {/* 1:1 macOS Pinned Footer Bar — always visible at bottom of wizard */}
      {!analysisStartedInsideWizard && (
        <div
          style={{
            padding: '14px 26px',
            background: 'var(--mac-dark-bg, #0C0D10)',
            borderTop: '1px solid rgba(255, 255, 255, 0.08)',
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: 12,
            flexShrink: 0,
          }}
        >
          <div>
            {currentIndex > 0 && (
              <button
                type="button"
                className="mac-btn mac-btn-secondary mac-btn-regular"
                onClick={goPrev}
              >
                <ChevronLeft size={14} />
                {t('import.prev')}
              </button>
            )}
          </div>

          {step !== 'analyze' ? (
            <button
              type="button"
              className="mac-btn mac-btn-primary mac-btn-regular"
              data-testid="wizard-next-btn"
              disabled={!canGoNext}
              onClick={goNext}
            >
              {t('import.next')}
              <ChevronRight size={14} />
            </button>
          ) : (
            <button
              type="button"
              className="mac-btn mac-btn-primary mac-btn-regular"
              data-testid="wizard-start-btn"
              disabled={store.importDraft.sources.length === 0}
              onClick={() => void handleConfirmStart()}
            >
              <Sparkles size={14} />
              {t('import.start')}
            </button>
          )}
        </div>
      )}
    </section>
  );
};
