import React, { useEffect, useState } from 'react';
import { FastForward, Pause, Play, Rewind } from 'lucide-react';
import type { HighlightClip } from '../../bridge/types';
import { useI18n } from '../../i18n/I18nContext';

interface CourtPreviewStageProps {
  clip: HighlightClip;
  rotated180?: boolean;
  verticalCropGuide?: boolean;
  compact?: boolean;
  onProgressChange?: (pct: number) => void;
}

export const CourtPreviewStage: React.FC<CourtPreviewStageProps> = ({
  clip,
  rotated180 = false,
  verticalCropGuide = false,
  compact = false,
  onProgressChange,
}) => {
  const { t } = useI18n();
  const [playing, setPlaying] = useState(true);
  const [rate, setRate] = useState<1 | 1.5 | 2>(1);
  const [currentTime, setCurrentTime] = useState(0);

  useEffect(() => {
    setCurrentTime(0);
    setPlaying(true);
  }, [clip.id]);

  useEffect(() => {
    if (!playing) return;
    const id = setInterval(() => {
      setCurrentTime((prev) => {
        const next = prev + 0.1 * rate;
        return next >= clip.durationSec ? 0 : next;
      });
    }, 100);
    return () => clearInterval(id);
  }, [clip.durationSec, playing, rate]);

  const progressPct =
    clip.durationSec > 0 ? Math.min(100, (currentTime / clip.durationSec) * 100) : 0;

  useEffect(() => {
    onProgressChange?.(progressPct);
  }, [onProgressChange, progressPct]);

  const cycleRate = () => {
    setRate((prev) => (prev === 1 ? 1.5 : prev === 1.5 ? 2 : 1));
  };

  const seekBy = (delta: number) => {
    setCurrentTime((prev) => Math.min(clip.durationSec, Math.max(0, prev + delta)));
  };

  const ballProgress = progressPct / 100;
  const ballX = 180 + ballProgress * 145;
  const ballY =
    260 - Math.sin(Math.min(1, ballProgress * 1.15) * Math.PI) * 170 + (ballProgress > 0.72 ? (ballProgress - 0.72) * 210 : 0);

  return (
    <div style={{ display: 'grid', gap: compact ? 0 : 12, height: compact ? '100%' : 'auto' }}>
      <div
        className={`court-stage ${compact ? 'vertical-full' : ''}`}
        onClick={() => setPlaying((p) => !p)}
      >
        <svg
          viewBox="0 0 640 360"
          preserveAspectRatio="xMidYMid slice"
          style={{
            width: '100%',
            height: '100%',
            transform: rotated180 ? 'rotate(180deg)' : 'none',
          }}
        >
          {/* Backboard & Rim */}
          <rect
            x="252"
            y="42"
            width="136"
            height="82"
            rx="6"
            fill="rgba(255,255,255,0.035)"
            stroke="rgba(255,255,255,0.22)"
            strokeWidth="2"
          />
          <ellipse
            cx={clip.rimAnchorX * 640}
            cy="118"
            rx="24"
            ry="6"
            fill="none"
            stroke="#FF8A2B"
            strokeWidth="3.5"
          />
          <path
            d="M312 121 L320 156 M326 122 L328 157 M340 121 L336 156"
            stroke="rgba(255,255,255,0.34)"
            strokeWidth="1.4"
          />
          {/* Shot arc */}
          <path
            d="M 180 260 Q 252 62 325 118 T 330 220"
            fill="none"
            stroke="rgba(255,138,43,0.35)"
            strokeDasharray="6 6"
            strokeWidth="2"
          />
          {/* Animated basketball */}
          <circle
            cx={ballX}
            cy={ballY}
            r="12"
            fill="#FF8A2B"
            stroke="#FFF4E5"
            strokeWidth="1.6"
          />
          {/* 9:16 crop frame overlay */}
          {verticalCropGuide && (
            <rect
              x={Math.max(40, Math.min(400, clip.rimAnchorX * 640 - 101))}
              y="0"
              width="202"
              height="360"
              fill="none"
              stroke="rgba(255,255,255,0.6)"
              strokeDasharray="5 5"
              strokeWidth="2"
            />
          )}
        </svg>

        {!compact && (
          <div
            style={{
              position: 'absolute',
              top: 12,
              left: 12,
              right: 12,
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              pointerEvents: 'none',
            }}
          >
            <span className="badge badge-amber">
              {t('dashboard.rim_locked')} · {Math.round(clip.confidence * 100)}%
            </span>
            <span className="badge mono">
              {clip.sourceFileName} · {currentTime.toFixed(1)}s /{' '}
              {clip.durationSec.toFixed(1)}s
            </span>
          </div>
        )}

        {!playing && (
          <div
            style={{
              position: 'absolute',
              inset: 0,
              display: 'grid',
              placeItems: 'center',
              background: 'rgba(5, 6, 8, 0.3)',
              pointerEvents: 'none',
            }}
          >
            <div
              style={{
                width: 56,
                height: 56,
                borderRadius: 999,
                display: 'grid',
                placeItems: 'center',
                background: 'rgba(255,255,255,0.9)',
                color: '#06070a',
              }}
            >
              <Play size={24} fill="#06070a" />
            </div>
          </div>
        )}
      </div>

      {!compact && (
        <div
          className="glass-card"
          style={{
            padding: '10px 14px',
            display: 'flex',
            alignItems: 'center',
            gap: 10,
          }}
        >
          <button
            type="button"
            className="pill-secondary"
            style={{ padding: '6px 10px' }}
            aria-label={t('library.tips_play')}
            onClick={() => setPlaying((p) => !p)}
          >
            {playing ? <Pause size={15} /> : <Play size={15} />}
          </button>
          <button
            type="button"
            className="pill-secondary"
            style={{ padding: '6px 10px' }}
            aria-label={t('library.seek_back')}
            onClick={() => seekBy(-2)}
          >
            <Rewind size={15} />
          </button>
          <input
            type="range"
            min={0}
            max={clip.durationSec}
            step={0.1}
            value={currentTime}
            onChange={(e) => setCurrentTime(Number(e.target.value))}
            aria-label="Timeline"
            style={{ flex: 1, accentColor: '#ffffff' }}
          />
          <button
            type="button"
            className="pill-secondary"
            style={{ padding: '6px 10px' }}
            aria-label={t('library.seek_forward')}
            onClick={() => seekBy(2)}
          >
            <FastForward size={15} />
          </button>
          <button
            type="button"
            className="pill-secondary mono"
            style={{ padding: '6px 10px', minWidth: 46 }}
            onClick={cycleRate}
          >
            {rate}×
          </button>
        </div>
      )}
    </div>
  );
};
