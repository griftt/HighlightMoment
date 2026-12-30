import React, { useRef, useState } from 'react';

interface DualThumbTimeRangeSliderProps {
  startValue: number;
  endValue: number;
  totalDuration: number;
  minSpan?: number;
  onChange: (startSec: number, endSec: number) => void;
}

type DragMode = 'start' | 'end' | 'window';

const HANDLE_WIDTH = 14;

export const DualThumbTimeRangeSlider: React.FC<DualThumbTimeRangeSliderProps> = ({
  startValue,
  endValue,
  totalDuration,
  minSpan = 1,
  onChange,
}) => {
  const trackRef = useRef<HTMLDivElement | null>(null);
  const [activeMode, setActiveMode] = useState<DragMode | null>(null);
  const dragMetaRef = useRef<{
    mode: DragMode;
    startClientX: number;
    grabOffsetPx: number;
    initialStart: number;
    initialEnd: number;
  } | null>(null);

  const safeTotal = Math.max(1, totalDuration);
  const effectiveMin = Math.min(Math.max(1, minSpan), safeTotal);
  const startRatio = Math.min(Math.max(startValue / safeTotal, 0), 1);
  const endRatio = Math.min(Math.max(endValue / safeTotal, 0), 1);

  const handlePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    const el = trackRef.current;
    if (!el) return;
    const rect = el.getBoundingClientRect();
    const usableWidth = Math.max(1, rect.width - HANDLE_WIDTH * 2);
    const x = e.clientX - rect.left;
    const startX = HANDLE_WIDTH + startRatio * usableWidth;
    const endX = HANDLE_WIDTH + endRatio * usableWidth;
    const leftCenter = startX - HANDLE_WIDTH / 2;
    const rightCenter = endX + HANDLE_WIDTH / 2;
    const distLeft = Math.abs(x - leftCenter);
    const distRight = Math.abs(x - rightCenter);

    let mode: DragMode;
    let grabOffsetPx = 0;
    if (x >= startX + 8 && x <= endX - 8) {
      mode = 'window';
    } else if (distLeft <= distRight) {
      mode = 'start';
      grabOffsetPx = distLeft <= HANDLE_WIDTH + 8 ? x - startX : 0;
    } else {
      mode = 'end';
      grabOffsetPx = distRight <= HANDLE_WIDTH + 8 ? x - endX : 0;
    }

    dragMetaRef.current = {
      mode,
      startClientX: e.clientX,
      grabOffsetPx,
      initialStart: startValue,
      initialEnd: endValue,
    };
    setActiveMode(mode);
    e.currentTarget.setPointerCapture?.(e.pointerId);
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const meta = dragMetaRef.current;
    const el = trackRef.current;
    if (!meta || !el) return;
    const rect = el.getBoundingClientRect();
    const usableWidth = Math.max(1, rect.width - HANDLE_WIDTH * 2);
    const x = e.clientX - rect.left;

    if (meta.mode === 'start') {
      const targetX = x - meta.grabOffsetPx;
      const rawTime = ((targetX - HANDLE_WIDTH) / usableWidth) * safeTotal;
      const clamped = Math.min(
        Math.max(0, rawTime),
        Math.max(0, endValue - effectiveMin)
      );
      onChange(Number(clamped.toFixed(1)), endValue);
    } else if (meta.mode === 'end') {
      const targetX = x - meta.grabOffsetPx;
      const rawTime = ((targetX - HANDLE_WIDTH) / usableWidth) * safeTotal;
      const clamped = Math.max(
        Math.min(safeTotal, rawTime),
        Math.min(safeTotal, startValue + effectiveMin)
      );
      onChange(startValue, Number(clamped.toFixed(1)));
    } else {
      const deltaPx = e.clientX - meta.startClientX;
      const deltaTime = (deltaPx / usableWidth) * safeTotal;
      const span = Math.max(effectiveMin, meta.initialEnd - meta.initialStart);
      const newStart = Math.min(
        Math.max(0, meta.initialStart + deltaTime),
        Math.max(0, safeTotal - span)
      );
      const newEnd = Math.min(safeTotal, newStart + span);
      onChange(Number(newStart.toFixed(1)), Number(newEnd.toFixed(1)));
    }
  };

  const handlePointerUp = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragMetaRef.current) return;
    dragMetaRef.current = null;
    setActiveMode(null);
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
  };

  return (
    <div
      ref={trackRef}
      data-testid="dual-thumb-range-slider"
      onPointerDown={handlePointerDown}
      onPointerMove={handlePointerMove}
      onPointerUp={handlePointerUp}
      onPointerCancel={handlePointerUp}
      style={{
        position: 'relative',
        height: 30,
        width: '100%',
        display: 'flex',
        alignItems: 'center',
        cursor: activeMode === 'window' ? 'grabbing' : 'ew-resize',
        userSelect: 'none',
        touchAction: 'none',
      }}
    >
      {/* Background Capsule Track */}
      <div
        style={{
          position: 'absolute',
          left: HANDLE_WIDTH,
          right: HANDLE_WIDTH,
          height: 8,
          borderRadius: 999,
          background: 'rgba(255, 255, 255, 0.1)',
          border: '0.5px solid rgba(255, 255, 255, 0.08)',
        }}
      />

      {/* Selected Range Gradient Bar (neonGreen -> brandOrange) */}
      <div
        style={{
          position: 'absolute',
          left: `calc(${HANDLE_WIDTH}px + (100% - ${HANDLE_WIDTH * 2}px) * ${startRatio})`,
          width: `max(4px, calc((100% - ${HANDLE_WIDTH * 2}px) * ${Math.max(0, endRatio - startRatio)}))`,
          height: 10,
          borderRadius: 4,
          background:
            'linear-gradient(90deg, rgba(48, 209, 89, 0.92), var(--mac-accent, #FA8C17))',
          boxShadow:
            activeMode === 'window'
              ? '0 0 10px rgba(250, 140, 23, 0.48)'
              : '0 0 5px rgba(250, 140, 23, 0.22)',
        }}
      />

      {/* Start Handle (outer-left, zero overlap, neonGreen #30D159) */}
      <div
        role="slider"
        aria-label="Trim start time"
        aria-valuemin={0}
        aria-valuemax={Math.round(safeTotal)}
        aria-valuenow={Math.round(startValue)}
        style={{
          position: 'absolute',
          left: `calc((100% - ${HANDLE_WIDTH * 2}px) * ${startRatio})`,
          width: HANDLE_WIDTH,
          height: 26,
          borderRadius: 6,
          background: '#30D159',
          border:
            activeMode === 'start'
              ? '1.5px solid rgba(255,255,255,0.95)'
              : '1px solid rgba(255,255,255,0.45)',
          boxShadow:
            activeMode === 'start'
              ? '0 0 10px rgba(48, 209, 89, 0.65)'
              : '0 2px 5px rgba(48, 209, 89, 0.28)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          gap: 2,
          transform: activeMode === 'start' ? 'scale(1.08)' : 'scale(1)',
          transition: 'transform 140ms ease',
        }}
      >
        <span style={{ width: 1.5, height: 10, borderRadius: 2, background: 'rgba(0,0,0,0.45)' }} />
        <span style={{ width: 1.5, height: 10, borderRadius: 2, background: 'rgba(0,0,0,0.45)' }} />
      </div>

      {/* End Handle (outer-right, zero overlap, brandOrange) */}
      <div
        role="slider"
        aria-label="Trim end time"
        aria-valuemin={0}
        aria-valuemax={Math.round(safeTotal)}
        aria-valuenow={Math.round(endValue)}
        style={{
          position: 'absolute',
          left: `calc(${HANDLE_WIDTH}px + (100% - ${HANDLE_WIDTH * 2}px) * ${endRatio})`,
          width: HANDLE_WIDTH,
          height: 26,
          borderRadius: 6,
          background: 'var(--mac-accent, #FA8C17)',
          border:
            activeMode === 'end'
              ? '1.5px solid rgba(255,255,255,0.95)'
              : '1px solid rgba(255,255,255,0.45)',
          boxShadow:
            activeMode === 'end'
              ? '0 0 10px rgba(250, 140, 23, 0.65)'
              : '0 2px 5px rgba(250, 140, 23, 0.28)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          gap: 2,
          transform: activeMode === 'end' ? 'scale(1.08)' : 'scale(1)',
          transition: 'transform 140ms ease',
        }}
      >
        <span style={{ width: 1.5, height: 10, borderRadius: 2, background: 'rgba(0,0,0,0.45)' }} />
        <span style={{ width: 1.5, height: 10, borderRadius: 2, background: 'rgba(0,0,0,0.45)' }} />
      </div>
    </div>
  );
};
