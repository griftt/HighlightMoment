import React, { useRef, useState } from 'react';
import { Crosshair, RotateCcw, Trash2 } from 'lucide-react';
import type { RimBox } from '../../bridge/types';
import { useI18n } from '../../i18n/I18nContext';

interface ManualRimCanvasProps {
  boxes: RimBox[];
  rotate180: boolean;
  onChange: (nextBoxes: RimBox[]) => void;
}

const SAMPLE_FRAMES = [
  { index: 0, label: '00:18' },
  { index: 1, label: '04:12' },
  { index: 2, label: '09:45' },
];

export const ManualRimCanvas: React.FC<ManualRimCanvasProps> = ({
  boxes,
  rotate180,
  onChange,
}) => {
  const { t } = useI18n();
  const [frameIndex, setFrameIndex] = useState(0);
  const [dragOrigin, setDragOrigin] = useState<{ x: number; y: number } | null>(
    null
  );
  const [previewBox, setPreviewBox] = useState<RimBox | null>(null);
  const stageRef = useRef<HTMLDivElement | null>(null);

  const currentBox =
    previewBox ?? boxes.find((b) => b.frameIndex === frameIndex) ?? null;

  const getRelativePoint = (e: React.PointerEvent<HTMLDivElement>) => {
    const rect = stageRef.current?.getBoundingClientRect();
    if (!rect || rect.width === 0 || rect.height === 0) {
      return { x: 0.45, y: 0.25 };
    }
    const x = Math.min(1, Math.max(0, (e.clientX - rect.left) / rect.width));
    const y = Math.min(1, Math.max(0, (e.clientY - rect.top) / rect.height));
    return { x, y };
  };

  const commitBox = (box: RimBox) => {
    const filtered = boxes.filter((b) => b.frameIndex !== box.frameIndex);
    onChange([...filtered, box]);
  };

  const handlePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    const pt = getRelativePoint(e);
    setDragOrigin(pt);
    setPreviewBox({
      x: pt.x,
      y: pt.y,
      width: 0.01,
      height: 0.01,
      frameIndex,
    });
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragOrigin) return;
    const pt = getRelativePoint(e);
    setPreviewBox({
      x: Math.min(dragOrigin.x, pt.x),
      y: Math.min(dragOrigin.y, pt.y),
      width: Math.max(0.05, Math.abs(pt.x - dragOrigin.x)),
      height: Math.max(0.05, Math.abs(pt.y - dragOrigin.y)),
      frameIndex,
    });
  };

  const handlePointerUp = () => {
    if (previewBox && previewBox.width >= 0.04 && previewBox.height >= 0.04) {
      commitBox(previewBox);
    }
    setDragOrigin(null);
    setPreviewBox(null);
  };

  const quickMarkCurrentFrame = () => {
    commitBox({
      x: 0.44 + frameIndex * 0.01,
      y: 0.22,
      width: 0.14,
      height: 0.13,
      frameIndex,
    });
  };

  const clearCurrent = () => {
    onChange(boxes.filter((b) => b.frameIndex !== frameIndex));
  };

  const tierLabel =
    boxes.length === 0
      ? t('import.rim_tier_none')
      : boxes.length === 1
        ? t('import.rim_tier_usable')
        : boxes.length === 2
          ? t('import.rim_tier_standard')
          : t('import.rim_tier_perfect');

  return (
    <div className="glass-card" style={{ padding: 14, display: 'grid', gap: 12 }}>
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: 8,
          flexWrap: 'wrap',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <Crosshair size={16} color="#FF8A2B" />
          <strong style={{ fontSize: 13 }}>
            {t('desktop.manual_rim_canvas_title')}
          </strong>
          <span
            className={`badge ${boxes.length >= 3 ? 'badge-emerald' : boxes.length > 0 ? 'badge-amber' : ''}`}
          >
            {boxes.length}/3 · {tierLabel}
          </span>
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
          {SAMPLE_FRAMES.map((frame) => {
            const marked = boxes.some((b) => b.frameIndex === frame.index);
            return (
              <button
                key={frame.index}
                type="button"
                className="pill-secondary"
                style={{
                  padding: '5px 10px',
                  fontSize: 12,
                  borderColor:
                    frameIndex === frame.index
                      ? 'rgba(255,255,255,0.45)'
                      : marked
                        ? 'rgba(52,211,153,0.45)'
                        : undefined,
                }}
                onClick={() => setFrameIndex(frame.index)}
              >
                <span className="mono">{frame.label}</span>
                {marked ? ' ✓' : ''}
              </button>
            );
          })}
        </div>
      </div>

      <div
        ref={stageRef}
        data-testid="manual-rim-stage"
        className="court-stage"
        style={{ cursor: 'crosshair' }}
        onPointerDown={handlePointerDown}
        onPointerMove={handlePointerMove}
        onPointerUp={handlePointerUp}
      >
        <svg
          viewBox="0 0 640 360"
          style={{
            width: '100%',
            height: '100%',
            transform: rotate180 ? 'rotate(180deg)' : 'none',
            transition: 'transform 220ms ease',
          }}
        >
          {/* Subtle court floor + backboard geometry */}
          <rect
            x="248"
            y="42"
            width="144"
            height="86"
            rx="6"
            fill="rgba(255,255,255,0.04)"
            stroke="rgba(255,255,255,0.28)"
            strokeWidth="2"
          />
          <rect
            x="294"
            y="84"
            width="52"
            height="34"
            rx="3"
            fill="none"
            stroke="rgba(255,255,255,0.34)"
            strokeWidth="1.5"
          />
          <ellipse
            cx="320"
            cy="118"
            rx="24"
            ry="6"
            fill="none"
            stroke="#FF8A2B"
            strokeWidth="3.5"
          />
          <path
            d="M300 120 L308 152 M310 122 L314 154 M320 123 L320 155 M330 122 L326 154 M340 120 L332 152"
            stroke="rgba(255,255,255,0.32)"
            strokeWidth="1.3"
          />
          <path
            d="M90 358 Q320 220 550 358"
            fill="none"
            stroke="rgba(255,255,255,0.1)"
            strokeWidth="2"
          />
        </svg>

        {currentBox && (
          <div
            className="rim-box-overlay"
            style={{
              left: `${currentBox.x * 100}%`,
              top: `${currentBox.y * 100}%`,
              width: `${currentBox.width * 100}%`,
              height: `${currentBox.height * 100}%`,
            }}
          />
        )}

        <div
          style={{
            position: 'absolute',
            left: 12,
            bottom: 10,
            fontSize: 12,
            color: 'var(--text-secondary)',
            background: 'rgba(6,7,10,0.72)',
            padding: '4px 10px',
            borderRadius: 999,
          }}
        >
          {t('desktop.manual_rim_drag_hint')}
        </div>
      </div>

      <div style={{ display: 'flex', justifyContent: 'space-between', gap: 8 }}>
        <button
          type="button"
          className="pill-secondary"
          onClick={quickMarkCurrentFrame}
        >
          <Crosshair size={14} />
          {t('import.rim_confirm')}
        </button>
        <div style={{ display: 'flex', gap: 8 }}>
          <button
            type="button"
            className="pill-secondary"
            onClick={clearCurrent}
            disabled={!currentBox}
          >
            <RotateCcw size={14} />
            {t('import.rim_discard')}
          </button>
          <button
            type="button"
            className="pill-secondary"
            onClick={() => onChange([])}
            disabled={boxes.length === 0}
          >
            <Trash2 size={14} />
            {t('import.rim_mark_clear')}
          </button>
        </div>
      </div>
    </div>
  );
};
