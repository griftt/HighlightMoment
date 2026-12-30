import React, { useMemo, useState } from 'react';
import { Download, Layers, Square, Users } from 'lucide-react';
import type { AspectRatio, ExportMode } from '../bridge/types';
import type { useClipHoopStore } from '../hooks/useClipHoopStore';
import { useI18n } from '../i18n/I18nContext';
import { buildExportPlan } from '../state/exportPlanner';

interface ExportStudioPanelProps {
  store: ReturnType<typeof useClipHoopStore>;
}

export const ExportStudioPanel: React.FC<ExportStudioPanelProps> = ({
  store,
}) => {
  const { t } = useI18n();
  const [exportMode, setExportMode] = useState<ExportMode>('merged');
  const [exportAspect, setExportAspect] = useState<AspectRatio>('vertical9x16');
  const [selectedPlayerId, setSelectedPlayerId] = useState<string>('');
  const [exporting, setExporting] = useState(false);

  const players = store.activeSession?.players ?? [];

  const plan = useMemo(() => {
    if (!store.activeSession) return null;
    return buildExportPlan(store.activeSession, exportMode, exportAspect, {
      playerId: exportMode === 'perPlayer' && selectedPlayerId ? selectedPlayerId : null,
    });
  }, [exportAspect, exportMode, selectedPlayerId, store.activeSession]);

  const handleStartExport = async () => {
    setExporting(true);
    try {
      const res = await store.runExport(
        exportMode,
        exportAspect,
        exportMode === 'perPlayer' && selectedPlayerId ? selectedPlayerId : undefined
      );
      if (res) {
        store.pushToast(
          `${t('library.export_done_title')} · ${t('library.export_summary', res.exportedCount)}`
        );
      }
    } finally {
      setExporting(false);
    }
  };

  return (
    <section
      data-testid="export-studio-panel"
      style={{ maxWidth: 880, display: 'grid', gap: 18 }}
    >
      <div>
        <h1 style={{ margin: 0, fontSize: 22 }}>
          {t('desktop.export_panel_title')}
        </h1>
        <p style={{ margin: '4px 0 0', color: 'var(--text-secondary)', fontSize: 13 }}>
          {store.activeSession
            ? `${store.activeSession.summary.name} · ${t('library.goal_count', store.activeSession.summary.goalCount)}`
            : ''}
        </p>
      </div>

      <div className="glass-panel" style={{ padding: 20, display: 'grid', gap: 16 }}>
        <div style={{ fontSize: 13, fontWeight: 650 }}>
          {t('desktop.export_scope_label')}
        </div>
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 10 }}>
          {(
            [
              ['single', t('library.export_single'), t('desktop.export_per_goal_desc')],
              ['merged', t('library.export_merged'), t('desktop.export_full_game_desc')],
              ['perPlayer', t('library.export_per_player'), t('desktop.export_by_player_desc')],
            ] as const
          ).map(([modeKey, title, desc]) => (
            <button
              key={modeKey}
              type="button"
              data-testid={`export-mode-${modeKey}`}
              className="glass-card"
              style={{
                padding: 14,
                textAlign: 'left',
                borderColor:
                  exportMode === modeKey ? 'rgba(255,255,255,0.45)' : undefined,
                background:
                  exportMode === modeKey ? 'rgba(255,255,255,0.1)' : undefined,
              }}
              onClick={() => setExportMode(modeKey)}
            >
              <div style={{ fontWeight: 650, fontSize: 14 }}>{title}</div>
              <div
                style={{
                  fontSize: 12,
                  color: 'var(--text-muted)',
                  marginTop: 6,
                  lineHeight: 1.45,
                }}
              >
                {desc}
              </div>
            </button>
          ))}
        </div>

        {/* Optional specific player selector when By Player is active */}
        {exportMode === 'perPlayer' && players.length > 0 && (
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
            <Users size={14} color="#FF8A2B" />
            <button
              type="button"
              className={`badge ${selectedPlayerId === '' ? 'badge-amber' : ''}`}
              onClick={() => setSelectedPlayerId('')}
            >
              {t('results.group_all')} ({players.length})
            </button>
            {players.map((p) => (
              <button
                key={p.id}
                type="button"
                className={`badge ${selectedPlayerId === p.id ? 'badge-amber' : ''}`}
                onClick={() => setSelectedPlayerId(p.id)}
              >
                {p.name} · {p.clipCount}
              </button>
            ))}
          </div>
        )}

        <div style={{ fontSize: 13, fontWeight: 650 }}>
          {t('merge.aspect_label')}
        </div>
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
          {(
            [
              ['original', t('merge.aspect_original'), t('merge.aspect_original_desc')],
              ['vertical9x16', t('merge.aspect_vertical'), t('merge.aspect_vertical_desc')],
            ] as const
          ).map(([ratioKey, title, desc]) => (
            <button
              key={ratioKey}
              type="button"
              data-testid={`export-aspect-${ratioKey}`}
              className="glass-card"
              style={{
                padding: 14,
                textAlign: 'left',
                borderColor:
                  exportAspect === ratioKey ? 'rgba(255,255,255,0.45)' : undefined,
                background:
                  exportAspect === ratioKey ? 'rgba(255,255,255,0.1)' : undefined,
              }}
              onClick={() => setExportAspect(ratioKey)}
            >
              <div style={{ fontWeight: 650, fontSize: 14 }}>{title}</div>
              <div
                style={{
                  fontSize: 12,
                  color: 'var(--text-muted)',
                  marginTop: 6,
                  lineHeight: 1.45,
                }}
              >
                {desc}
              </div>
            </button>
          ))}
        </div>

        {/* Plan Summary & Pipeline Badge */}
        {plan && (
          <div
            className="glass-card"
            data-testid="export-plan-summary"
            style={{
              padding: 12,
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: 8,
            }}
          >
            <div className="mono" style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
              {plan.totalFiles} file(s) · {plan.totalClips} clip(s) · ~
              {plan.estimatedDurationSec}s
            </div>
            <div style={{ display: 'flex', gap: 6 }}>
              {plan.usesLosslessCopy && (
                <span className="badge badge-emerald">-c copy lossless</span>
              )}
              {exportAspect === 'vertical9x16' && (
                <span className="badge badge-amber">
                  <Layers size={12} /> 1080×1920 Rim Anchor
                </span>
              )}
              <span className="badge mono">{store.client.platform}</span>
            </div>
          </div>
        )}

        {/* Active Export Progress Bar */}
        {exporting && store.exportProgress && (
          <div className="glass-card" style={{ padding: 12, display: 'grid', gap: 8 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 12 }}>
              <span>{store.exportProgress.currentFileName}</span>
              <span className="mono">{Math.round(store.exportProgress.progressPct)}%</span>
            </div>
            <div
              style={{
                height: 6,
                borderRadius: 999,
                background: 'rgba(255,255,255,0.08)',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  width: `${store.exportProgress.progressPct}%`,
                  height: '100%',
                  background: '#FFFFFF',
                }}
              />
            </div>
          </div>
        )}

        <div
          style={{
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: 10,
          }}
        >
          <span style={{ fontSize: 12, color: 'var(--text-muted)' }}>
            {t('merge.overlap_dedup_hint')}
          </span>
          <div style={{ display: 'flex', gap: 8 }}>
            {exporting && (
              <button
                type="button"
                className="pill-danger"
                onClick={() => void store.cancelExport()}
              >
                <Square size={14} />
                {t('common.cancel')}
              </button>
            )}
            <button
              type="button"
              className="pill-primary"
              data-testid="export-start-btn"
              disabled={exporting || !plan || plan.totalFiles === 0}
              onClick={() => void handleStartExport()}
            >
              <Download size={15} />
              {t('merge.start_btn')}
            </button>
          </div>
        </div>

        {store.lastExportOutcomes.length > 0 && (
          <div
            className="glass-card"
            data-testid="export-done-banner"
            style={{ padding: 14, display: 'grid', gap: 8 }}
          >
            <strong style={{ color: 'var(--emerald)' }}>
              {t('merge.done_title')} ({store.lastExportOutcomes.length})
            </strong>
            {store.lastExportOutcomes.map((item) => (
              <div
                key={item.jobId}
                className="mono"
                style={{
                  fontSize: 11,
                  color: 'var(--text-secondary)',
                  display: 'flex',
                  justifyContent: 'space-between',
                  gap: 8,
                }}
              >
                <span>{item.outputPath}</span>
                <span className="badge badge-emerald">{item.encoderUsed}</span>
              </div>
            ))}
          </div>
        )}
      </div>
    </section>
  );
};
