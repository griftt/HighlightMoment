import React, { useState } from 'react';
import {
  Activity,
  ArrowDown,
  ArrowUp,
  Check,
  ChevronLeft,
  ChevronRight,
  FolderPlus,
  GripVertical,
  Pause,
  Play,
  RotateCw,
  Square,
  X,
  ZoomIn,
  ZoomOut,
} from 'lucide-react';
import type { useClipHoopStore } from '../hooks/useClipHoopStore';
import { useI18n } from '../i18n/I18nContext';
import {
  canAdvanceWizardStep,
  getStepIndex,
  IMPORT_WIZARD_STEPS,
  type ImportWizardStep,
  nextWizardStep,
  prevWizardStep,
} from '../state/importWizardMachine';
import { VideoCanvasPlayer } from './VideoCanvasPlayer';

interface ImportWizardProps {
  store: ReturnType<typeof useClipHoopStore>;
  variant: 'desktop' | 'mobile';
  onFinishToReview: () => void;
}

export const ImportWizard: React.FC<ImportWizardProps> = ({
  store,
  variant,
  onFinishToReview,
}) => {
  const { t } = useI18n();
  const [step, setStep] = useState<ImportWizardStep>('videos');
  const [dragIndex, setDragIndex] = useState<number | null>(null);
  const [touchZoom, setTouchZoom] = useState<1 | 2 | 3>(1);

  const isMobile = variant === 'mobile';
  const stepIdx = getStepIndex(step);
  const advanceCheck = canAdvanceWizardStep(step, store.importDraft);

  const stepLabels: Record<ImportWizardStep, string> = {
    videos: t('import.step_video'),
    orientation: t('import.step_orientation'),
    rim: t('import.step_rim'),
    analyze: t('import.step_output'),
  };

  const handleNext = async () => {
    if (step === 'rim') {
      setStep('analyze');
      await store.startAnalysis();
      return;
    }
    if (advanceCheck.ok) {
      setStep(nextWizardStep(step));
    }
  };

  const handlePrev = () => {
    if (step === 'analyze') {
      void store.stopAnalysis();
    }
    setStep(prevWizardStep(step));
  };

  const firstSource = store.importDraft.sources[0];

  return (
    <section
      data-testid="import-wizard"
      style={{ maxWidth: 980, display: 'grid', gap: 16 }}
    >
      {/* 4-Step Progress Stepper */}
      <div
        className="glass-panel"
        style={{
          padding: isMobile ? 10 : 14,
          display: 'grid',
          gridTemplateColumns: 'repeat(4, minmax(0, 1fr))',
          gap: 6,
        }}
      >
        {IMPORT_WIZARD_STEPS.map((stepKey, idx) => {
          const active = idx === stepIdx;
          const completed = idx < stepIdx;
          return (
            <button
              key={stepKey}
              type="button"
              data-testid={`wizard-step-${stepKey}`}
              className="glass-card"
              style={{
                padding: isMobile ? '8px 6px' : '9px 12px',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                gap: 6,
                fontSize: isMobile ? 11 : 13,
                fontWeight: active ? 700 : 550,
                borderColor: active
                  ? 'rgba(255,255,255,0.48)'
                  : completed
                    ? 'rgba(52,211,153,0.38)'
                    : undefined,
                background: active ? 'rgba(255,255,255,0.12)' : undefined,
              }}
              onClick={() => {
                if (idx <= stepIdx && stepKey !== 'analyze') {
                  setStep(stepKey);
                }
              }}
            >
              <span
                className="mono"
                style={{
                  width: 18,
                  height: 18,
                  borderRadius: 999,
                  display: 'grid',
                  placeItems: 'center',
                  fontSize: 10,
                  background: completed
                    ? '#34D399'
                    : active
                      ? '#FFFFFF'
                      : 'rgba(255,255,255,0.12)',
                  color: completed || active ? '#06070a' : 'var(--text-secondary)',
                  fontWeight: 700,
                }}
              >
                {completed ? <Check size={11} /> : idx + 1}
              </span>
              <span>{stepLabels[stepKey]}</span>
            </button>
          );
        })}
      </div>

      {/* STEP 1: Select Single / Multi-Segment Videos + Reorder + Per-Segment Range Trim */}
      {step === 'videos' && (
        <div className="glass-panel" style={{ padding: 18, display: 'grid', gap: 14 }}>
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              gap: 10,
              flexWrap: 'wrap',
            }}
          >
            <div>
              <strong style={{ fontSize: 15 }}>
                {t('import.video_list_title', store.importDraft.sources.length)}
              </strong>
              <div style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>
                {t('import.video_range_hint')}
              </div>
            </div>
            <button
              type="button"
              className="pill-secondary"
              data-testid="wizard-pick-videos-btn"
              onClick={() => void store.pickSources()}
            >
              <FolderPlus size={14} />
              {t('dashboard.select_panel_title')}
            </button>
          </div>

          <input
            className="input-glass"
            value={store.importDraft.sessionName}
            onChange={(e) =>
              store.setImportDraft((prev) => ({
                ...prev,
                sessionName: e.target.value,
              }))
            }
            placeholder={t('library.session_name_placeholder')}
          />

          {store.importDraft.sources.length === 0 ? (
            <div
              className="glass-card"
              style={{
                padding: 24,
                textAlign: 'center',
                color: 'var(--text-secondary)',
                fontSize: 13,
              }}
            >
              {t('dashboard.import_subtitle')}
            </div>
          ) : (
            <div style={{ display: 'grid', gap: 10 }}>
              {store.importDraft.sources.map((src, idx) => (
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
                  className="glass-card"
                  style={{ padding: 12, display: 'grid', gap: 10 }}
                >
                  <div
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      gap: 8,
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
                      <GripVertical size={14} color="rgba(255,255,255,0.4)" />
                      <span className="badge mono">#{idx + 1}</span>
                      <div style={{ minWidth: 0 }}>
                        <div
                          style={{
                            fontSize: 13,
                            fontWeight: 600,
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                            whiteSpace: 'nowrap',
                          }}
                        >
                          {src.fileName}
                        </div>
                        <div className="mono" style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                          {src.width}×{src.height} · {src.fps}fps ·{' '}
                          {src.rangeStartSec.toFixed(0)}s–{src.rangeEndSec.toFixed(0)}s /{' '}
                          {src.durationSec.toFixed(0)}s
                        </div>
                      </div>
                    </div>

                    <div style={{ display: 'flex', gap: 4 }}>
                      <button
                        type="button"
                        className="pill-secondary"
                        style={{ padding: 5 }}
                        aria-label={`Move ${src.fileName} up`}
                        disabled={idx === 0}
                        onClick={() => store.moveSource(idx, idx - 1)}
                      >
                        <ArrowUp size={12} />
                      </button>
                      <button
                        type="button"
                        className="pill-secondary"
                        style={{ padding: 5 }}
                        aria-label={`Move ${src.fileName} down`}
                        disabled={idx === store.importDraft.sources.length - 1}
                        onClick={() => store.moveSource(idx, idx + 1)}
                      >
                        <ArrowDown size={12} />
                      </button>
                      <button
                        type="button"
                        className="pill-secondary"
                        style={{ padding: 5 }}
                        aria-label={`Remove ${src.fileName}`}
                        onClick={() => store.removeSource(src.id)}
                      >
                        <X size={12} />
                      </button>
                    </div>
                  </div>

                  {/* Per-segment start/end trim range */}
                  <div
                    style={{
                      display: 'grid',
                      gridTemplateColumns: '1fr 1fr',
                      gap: 10,
                    }}
                  >
                    <label style={{ fontSize: 11, display: 'grid', gap: 3 }}>
                      <span className="mono" style={{ color: 'var(--text-muted)' }}>
                        {t('timerange.start')}: {src.rangeStartSec.toFixed(0)}s
                      </span>
                      <input
                        type="range"
                        min={0}
                        max={Math.max(1, src.durationSec - 1)}
                        step={1}
                        value={src.rangeStartSec}
                        onChange={(e) =>
                          store.setSourceTimeRange(
                            src.id,
                            Number(e.target.value),
                            src.rangeEndSec
                          )
                        }
                      />
                    </label>
                    <label style={{ fontSize: 11, display: 'grid', gap: 3 }}>
                      <span className="mono" style={{ color: 'var(--text-muted)' }}>
                        {t('timerange.end')}: {src.rangeEndSec.toFixed(0)}s
                      </span>
                      <input
                        type="range"
                        min={1}
                        max={Math.max(1, src.durationSec)}
                        step={1}
                        value={src.rangeEndSec}
                        onChange={(e) =>
                          store.setSourceTimeRange(
                            src.id,
                            src.rangeStartSec,
                            Number(e.target.value)
                          )
                        }
                      />
                    </label>
                  </div>
                </div>
              ))}
            </div>
          )}

          {/* Same-Game Multi-Segment Merge Toggle */}
          <label
            className="glass-card"
            style={{
              padding: 12,
              display: 'flex',
              alignItems: 'flex-start',
              gap: 10,
              cursor: 'pointer',
            }}
          >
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
            <div>
              <div style={{ fontSize: 13, fontWeight: 600 }}>
                {t('import.same_game_toggle')}
              </div>
              <div style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>
                {t('import.same_game_desc')}
              </div>
            </div>
          </label>
        </div>
      )}

      {/* STEP 2: 180° Orientation Live Preview Confirmation */}
      {step === 'orientation' && (
        <div className="glass-panel" style={{ padding: 18, display: 'grid', gap: 14 }}>
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: 10,
            }}
          >
            <div>
              <strong style={{ fontSize: 15 }}>
                {t('import.orientation_title')}
              </strong>
              <div style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>
                {t('import.rotate_hint')}
              </div>
            </div>
            <button
              type="button"
              data-testid="wizard-rotate-180-btn"
              className={
                store.importDraft.rotate180 ? 'pill-emerald' : 'pill-secondary'
              }
              onClick={() =>
                store.setImportDraft((prev) => ({
                  ...prev,
                  rotate180: !prev.rotate180,
                }))
              }
            >
              <RotateCw size={15} />
              {store.importDraft.rotate180
                ? t('import.rotate_on')
                : t('import.rotate_180')}
            </button>
          </div>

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
        </div>
      )}

      {/* STEP 3: Fixed / Dynamic Camera Mode + 16 Candidate Frames Manual Hoop Marking (3/8/12) */}
      {step === 'rim' && (
        <div className="glass-panel" style={{ padding: 18, display: 'grid', gap: 14 }}>
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
            {(['fixed', 'dynamic'] as const).map((cm) => {
              const active = store.importDraft.cameraMode === cm;
              return (
                <button
                  key={cm}
                  type="button"
                  data-testid={`wizard-camera-${cm}`}
                  className="glass-card"
                  style={{
                    padding: 12,
                    textAlign: 'left',
                    borderColor: active ? 'rgba(255,255,255,0.45)' : undefined,
                    background: active ? 'rgba(255,255,255,0.1)' : undefined,
                  }}
                  onClick={() =>
                    store.setImportDraft((prev) => ({
                      ...prev,
                      cameraMode: cm,
                      manualRimEnabled: cm === 'dynamic' ? false : prev.manualRimEnabled,
                    }))
                  }
                >
                  <div style={{ fontSize: 13, fontWeight: 650 }}>
                    {cm === 'fixed'
                      ? t('settings.camera_mode_fixed')
                      : t('settings.camera_mode_dynamic')}
                  </div>
                  <div style={{ fontSize: 11, color: 'var(--text-muted)', marginTop: 4 }}>
                    {cm === 'fixed'
                      ? t('import.camera_mode_fixed_desc')
                      : t('import.camera_mode_dynamic_desc')}
                  </div>
                </button>
              );
            })}
          </div>

          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              gap: 10,
              flexWrap: 'wrap',
            }}
          >
            <label style={{ display: 'flex', alignItems: 'center', gap: 8, cursor: 'pointer' }}>
              <input
                type="checkbox"
                data-testid="wizard-manual-rim-toggle"
                checked={store.importDraft.manualRimEnabled}
                disabled={store.importDraft.cameraMode === 'dynamic'}
                onChange={(e) =>
                  store.setImportDraft((prev) => ({
                    ...prev,
                    manualRimEnabled: e.target.checked,
                  }))
                }
              />
              <span style={{ fontSize: 13, fontWeight: 600 }}>
                {t('import.manual_rim_toggle')}
              </span>
            </label>

            {store.importDraft.manualRimEnabled && (
              <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                <button
                  type="button"
                  className="pill-secondary"
                  style={{ padding: '5px 9px', fontSize: 11 }}
                  disabled={touchZoom === 1}
                  onClick={() =>
                    setTouchZoom((z) => (z === 3 ? 2 : 1))
                  }
                >
                  <ZoomOut size={13} />
                </button>
                <span className="badge mono" data-testid="rim-zoom-level">
                  {touchZoom}×
                </span>
                <button
                  type="button"
                  className="pill-secondary"
                  style={{ padding: '5px 9px', fontSize: 11 }}
                  disabled={touchZoom === 3}
                  onClick={() =>
                    setTouchZoom((z) => (z === 1 ? 2 : 3))
                  }
                >
                  <ZoomIn size={13} />
                </button>
              </div>
            )}
          </div>

          {store.importDraft.manualRimEnabled && (
            <div style={{ overflow: 'hidden', borderRadius: 16 }}>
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
          )}

          {!advanceCheck.ok && advanceCheck.reason === 'min_rim_marks' && (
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

      {/* STEP 4: Real-Time Analysis Progress (FPS + Goals + Cancel) */}
      {step === 'analyze' && (
        <div className="glass-panel" style={{ padding: 20, display: 'grid', gap: 16 }}>
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: 10,
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <Activity size={18} color="#FF8A2B" />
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
                  className="pill-primary"
                  onClick={onFinishToReview}
                >
                  {t('summary.btn_review')}
                </button>
              ) : (
                <>
                  <button
                    type="button"
                    className="pill-secondary"
                    onClick={() => void store.togglePauseAnalysis()}
                  >
                    {store.analysisPaused ? <Play size={14} /> : <Pause size={14} />}
                    {store.analysisPaused
                      ? t('dashboard.resume')
                      : t('dashboard.pause')}
                  </button>
                  <button
                    type="button"
                    className="pill-danger"
                    data-testid="wizard-cancel-analysis-btn"
                    onClick={() => void store.stopAnalysis()}
                  >
                    <Square size={14} />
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
                background: 'linear-gradient(90deg, #ff8a2b 0%, #ffffff 100%)',
                transition: 'width 200ms ease',
              }}
            />
          </div>

          <div
            style={{
              display: 'grid',
              gridTemplateColumns: isMobile ? '1fr 1fr' : 'repeat(3, 1fr)',
              gap: 10,
            }}
          >
            <div className="glass-card" style={{ padding: 12 }}>
              <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                {t('dashboard.stat_fps')}
              </div>
              <div className="mono" style={{ fontSize: 22, fontWeight: 700, marginTop: 4 }}>
                {(store.analysisProgress?.currentFps ?? 0).toFixed(1)}
              </div>
            </div>
            <div className="glass-card" style={{ padding: 12 }}>
              <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                {t('dashboard.stat_goals')}
              </div>
              <div className="mono" style={{ fontSize: 22, fontWeight: 700, marginTop: 4, color: '#FF8A2B' }}>
                {store.analysisProgress?.goalsDetected ?? 0}
              </div>
            </div>
            <div className="glass-card" style={{ padding: 12 }}>
              <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                {t('dashboard.percent')}
              </div>
              <div className="mono" style={{ fontSize: 22, fontWeight: 700, marginTop: 4 }}>
                {Math.round(store.analysisProgress?.progressPct ?? 0)}%
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Footer Navigation */}
      {step !== 'analyze' && (
        <div
          style={{
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: 10,
          }}
        >
          <button
            type="button"
            className="pill-secondary"
            disabled={step === 'videos'}
            onClick={handlePrev}
          >
            <ChevronLeft size={15} />
            {t('import.prev')}
          </button>

          <button
            type="button"
            className="pill-primary"
            data-testid="wizard-next-btn"
            disabled={!advanceCheck.ok}
            onClick={() => void handleNext()}
          >
            {step === 'rim' ? (
              <>
                <Play size={15} fill="#06070a" />
                {t('import.start')}
              </>
            ) : (
              <>
                {t('import.next')}
                <ChevronRight size={15} />
              </>
            )}
          </button>
        </div>
      )}
    </section>
  );
};
