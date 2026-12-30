import React from 'react';
import { useI18n } from '../../i18n/I18nContext';

interface LiveDetectionStageProps {
  progressPct: number;
  paused: boolean;
  rimLocked: boolean;
  stageLabel: string;
  elapsedSec: number;
  liveVisionEnabled: boolean;
}

/**
 * 1:1 Replica of macOS LiveVisionMonitor.swift + LiveDetectionCanvas.swift:
 * - Corner brackets ONLY for person (neonBlue), hoop (teal), rim (neonGreen), ball (brandOrange + crosshair)
 * - Ball trail + rubber-band prediction arc to rim center
 * - STRICT MICRO-LABEL RULE: ONLY `rim` + confidence and `person` + confidence show text pill labels;
 *   `ball` and `hoop` NEVER render text labels.
 */
export const LiveDetectionStage: React.FC<LiveDetectionStageProps> = ({
  progressPct,
  paused,
  rimLocked,
  stageLabel,
  elapsedSec,
  liveVisionEnabled,
}) => {
  const { locale } = useI18n();
  const isCN = locale === 'zh-CN';
  const t = (progressPct % 100) / 100;
  const ballX = 175 + t * 145;
  const ballY =
    255 - Math.sin(Math.min(1, t * 1.15) * Math.PI) * 165 + (t > 0.75 ? (t - 0.75) * 190 : 0);

  const mm = String(Math.floor(elapsedSec / 60)).padStart(2, '0');
  const ss = (elapsedSec % 60).toFixed(1).padStart(4, '0');

  return (
    <div
      data-testid="mac-live-vision-monitor"
      style={{
        position: 'relative',
        width: '100%',
        aspectRatio: '16 / 9',
        borderRadius: 14,
        overflow: 'hidden',
        background:
          'radial-gradient(circle at 50% 30%, rgba(250,140,23,0.14), rgba(5,6,8,0.96) 64%)',
        border: rimLocked
          ? '1.2px solid rgba(48, 209, 89, 0.55)'
          : '1.2px solid rgba(250, 140, 23, 0.45)',
        boxShadow: '0 8px 18px rgba(0,0,0,0.45)',
      }}
    >
      <svg viewBox="0 0 640 360" style={{ width: '100%', height: '100%', display: 'block' }}>
        {/* Backboard & Court Geometry */}
        <rect
          x="252"
          y="40"
          width="136"
          height="82"
          rx="5"
          fill="rgba(255,255,255,0.035)"
          stroke="rgba(255,255,255,0.22)"
          strokeWidth="1.8"
        />
        <ellipse cx="320" cy="116" rx="24" ry="6" fill="none" stroke="#FA8C17" strokeWidth="3.2" />
        <path
          d="M300 119 L308 152 M320 121 L320 155 M340 119 L332 152"
          stroke="rgba(255,255,255,0.32)"
          strokeWidth="1.2"
        />

        {liveVisionEnabled && (
          <>
            {/* Trigger Zones (Zero text labels per LiveDetectionCanvas.swift) */}
            {rimLocked && (
              <>
                <rect
                  x="290"
                  y="92"
                  width="60"
                  height="26"
                  rx="4"
                  fill="rgba(48,209,89,0.09)"
                  stroke="rgba(48,209,89,0.62)"
                  strokeWidth="1.2"
                  strokeDasharray="5 4"
                />
                <rect
                  x="294"
                  y="119"
                  width="52"
                  height="38"
                  rx="4"
                  fill="rgba(51,209,184,0.09)"
                  stroke="rgba(51,209,184,0.65)"
                  strokeWidth="1.2"
                  strokeDasharray="5 4"
                />
              </>
            )}

            {/* Locked Rim Box (neonGreen + ruler ticks, NO 'LOCK' text) */}
            <rect
              x="288"
              y="104"
              width="64"
              height="26"
              rx="3"
              fill="none"
              stroke="rgba(48,209,89,0.88)"
              strokeWidth="2.2"
            />
            <path
              d="M320 104 V96 M304 104 V100 M336 104 V100 M320 130 V138"
              stroke="rgba(48,209,89,0.9)"
              strokeWidth="1.4"
            />

            {/* Hoop corner brackets (#33D1B8, NO text label) */}
            <path
              d="M284 100 H296 M284 100 V112 M356 100 H344 M356 100 V112 M284 160 H296 M284 160 V148 M356 160 H344 M356 160 V148"
              stroke="#33D1B8"
              strokeWidth="2.2"
            />

            {/* Person corner brackets (neonBlue #389CFF) */}
            <path
              d="M148 188 H159 M148 188 V199 M222 188 H211 M222 188 V199 M148 318 H159 M148 318 V307 M222 318 H211 M222 318 V307"
              stroke="#389CFF"
              strokeOpacity="0.82"
              strokeWidth="1.6"
            />

            {/* Rubber-band prediction arc + Ball trail */}
            <path
              d={`M ${ballX} ${ballY} Q ${(ballX + 320) / 2} ${Math.min(ballY, 116) - 44} 320 116`}
              fill="none"
              stroke="#FA8C17"
              strokeWidth="2"
              strokeDasharray="7 5"
            />
            <circle cx={ballX} cy={ballY} r="9" fill="#FA8C17" stroke="#FFFFFF" strokeWidth="1.4" />
            {/* Ball corner brackets + white center crosshair (NO text label) */}
            <path
              d={`M ${ballX - 15} ${ballY - 15} H ${ballX - 6} M ${ballX - 15} ${ballY - 15} V ${ballY - 6}
                  M ${ballX + 15} ${ballY - 15} H ${ballX + 6} M ${ballX + 15} ${ballY - 15} V ${ballY - 6}
                  M ${ballX - 15} ${ballY + 15} H ${ballX - 6} M ${ballX - 15} ${ballY + 15} V ${ballY + 6}
                  M ${ballX + 15} ${ballY + 15} H ${ballX + 6} M ${ballX + 15} ${ballY + 15} V ${ballY + 6}`}
              stroke="#FA8C17"
              strokeWidth="2.4"
            />
            <path
              d={`M ${ballX - 5} ${ballY} H ${ballX + 5} M ${ballX} ${ballY - 5} V ${ballY + 5}`}
              stroke="#FFFFFF"
              strokeWidth="1.4"
            />
          </>
        )}
      </svg>

      {/* STRICT MICRO-LABELS: ONLY Rim + confidence & Person + confidence */}
      {liveVisionEnabled && (
        <div data-testid="mac-micro-labels" style={{ position: 'absolute', inset: 0, pointerEvents: 'none' }}>
          <div
            className="mono"
            style={{
              position: 'absolute',
              left: '50%',
              top: '21%',
              transform: 'translateX(-50%)',
              display: 'inline-flex',
              alignItems: 'center',
              gap: 5,
              padding: '2px 7px',
              borderRadius: 4.5,
              background: 'rgba(0,0,0,0.66)',
              border: '0.8px solid rgba(48,209,89,0.62)',
              fontSize: 9.5,
              fontWeight: 600,
              color: 'rgba(255,255,255,0.95)',
            }}
          >
            <span style={{ width: 4, height: 4, borderRadius: 99, background: '#30D159' }} />
            {isCN ? '篮筐 0.96' : 'Rim 0.96'}
          </div>
          <div
            className="mono"
            style={{
              position: 'absolute',
              left: '23%',
              top: '46%',
              display: 'inline-flex',
              alignItems: 'center',
              gap: 5,
              padding: '2px 7px',
              borderRadius: 4.5,
              background: 'rgba(0,0,0,0.66)',
              border: '0.8px solid rgba(56,156,255,0.62)',
              fontSize: 9,
              fontWeight: 500,
              color: 'rgba(255,255,255,0.95)',
            }}
          >
            <span style={{ width: 4, height: 4, borderRadius: 99, background: '#389CFF' }} />
            {isCN ? '球员 0.92' : 'Player 0.92'}
          </div>
        </div>
      )}

      {/* Top-Left LIVE badge */}
      <div
        className="mono"
        style={{
          position: 'absolute',
          top: 10,
          left: 10,
          padding: '4px 8px',
          borderRadius: 999,
          background: 'rgba(0,0,0,0.62)',
          border: '0.8px solid rgba(255,255,255,0.22)',
          display: 'inline-flex',
          alignItems: 'center',
          gap: 6,
          fontSize: 9.5,
          fontWeight: 700,
        }}
      >
        <span
          style={{
            width: 6,
            height: 6,
            borderRadius: 99,
            background: paused ? '#8E8E93' : '#FF453B',
            boxShadow: paused ? 'none' : '0 0 6px #FF453B',
          }}
        />
        <span>{paused ? 'PAUSED' : 'LIVE'}</span>
        <span style={{ color: 'rgba(255,255,255,0.86)' }}>
          {mm}:{ss}
        </span>
      </div>

      {/* Top-Right 4-Dot Legend */}
      <div
        style={{
          position: 'absolute',
          top: 10,
          right: 10,
          padding: '4px 8px',
          borderRadius: 999,
          background: 'rgba(0,0,0,0.55)',
          border: '0.8px solid rgba(255,255,255,0.14)',
          display: 'inline-flex',
          alignItems: 'center',
          gap: 8,
          fontSize: 9,
          fontWeight: 700,
        }}
      >
        {[
          ['#FA8C17', isCN ? '球' : 'Ball'],
          ['#30D159', isCN ? '篮筐' : 'Rim'],
          ['#33D1B8', isCN ? '篮网' : 'Hoop'],
          ['#389CFF', isCN ? '球员' : 'Person'],
        ].map(([col, lbl]) => (
          <span key={lbl} style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
            <span style={{ width: 5.5, height: 5.5, borderRadius: 99, background: col }} />
            <span>{lbl}</span>
          </span>
        ))}
      </div>

      {/* Bottom-Left Stage Chip */}
      <div
        style={{
          position: 'absolute',
          bottom: 10,
          left: 10,
          padding: '4.5px 9px',
          borderRadius: 999,
          background: 'rgba(0,0,0,0.66)',
          border: '1px solid rgba(250,140,23,0.55)',
          display: 'inline-flex',
          alignItems: 'center',
          gap: 6,
          fontSize: 10,
          fontWeight: 700,
        }}
      >
        <span style={{ width: 6, height: 6, borderRadius: 99, background: '#FA8C17' }} />
        <span>{stageLabel}</span>
      </div>
    </div>
  );
};
