import React from 'react';

/**
 * 1:1 SVG replica of iOS V3 IOSHoopBrandMark (64x64 viewBox)
 */
export const HoopBrandMark: React.FC<{ size?: number }> = ({ size = 54 }) => (
  <svg width={size} height={size} viewBox="0 0 64 64" fill="none" aria-hidden="true">
    <rect
      x="10"
      y="10"
      width="44"
      height="28"
      rx="4"
      fill="rgba(255,255,255,0.06)"
      stroke="rgba(255,255,255,0.9)"
      strokeWidth="2.3"
    />
    <rect
      x="23"
      y="21"
      width="18"
      height="12"
      rx="1.5"
      stroke="#FFB878"
      strokeWidth="1.9"
    />
    <line
      x1="22"
      y1="35"
      x2="42"
      y2="35"
      stroke="#FF6B1A"
      strokeWidth="3.4"
      strokeLinecap="round"
    />
    <path
      d="M25 36.5L27 49M32 36.5L32 50M39 36.5L37 49M26 43H38"
      stroke="rgba(255,255,255,0.65)"
      strokeWidth="1.4"
      strokeLinecap="round"
    />
    <circle
      cx="38"
      cy="24"
      r="7.5"
      fill="#FF6B1A"
      stroke="#FFFFFF"
      strokeWidth="1.2"
    />
  </svg>
);

/**
 * 1:1 replica of iOS V3 IOSBrandWordmark (7px glowing orange dot + tracked uppercase text)
 */
export const IOSBrandWordmark: React.FC<{ text: string }> = ({ text }) => (
  <div style={{ display: 'inline-flex', alignItems: 'center', gap: 7 }}>
    <span
      style={{
        width: 7,
        height: 7,
        borderRadius: 999,
        background: '#FF6B1A',
        boxShadow: '0 0 6px rgba(255, 107, 26, 0.85)',
        flexShrink: 0,
      }}
    />
    <span
      style={{
        fontSize: 12,
        fontWeight: 700,
        letterSpacing: '2.8px',
        color: 'rgba(255,255,255,0.94)',
        textTransform: 'uppercase',
      }}
    >
      {text}
    </span>
  </div>
);

/**
 * 1:1 replica of macOS BilliardBallBadge (authentic 0-15 pool ball badges for ReviewPlayerSidebar)
 */
const BILLIARD_COLORS: Record<number, string> = {
  0: '#0FB8D6',
  1: '#F5C40D',
  2: '#1F73EB',
  3: '#E63836',
  4: '#7D40E3',
  5: '#FA8514',
  6: '#21A366',
  7: '#A32930',
  8: '#1C1F24',
  9: '#F5C40D',
  10: '#1F73EB',
  11: '#E63836',
  12: '#7D40E3',
  13: '#FA8514',
  14: '#21A366',
  15: '#A32930',
};

export const BilliardBallBadge: React.FC<{
  number: number;
  diameter?: number;
  selected?: boolean;
}> = ({ number, diameter = 21, selected = false }) => {
  const safeNum = Math.max(0, number % 16);
  const color = BILLIARD_COLORS[safeNum] ?? '#FA8514';
  const striped = safeNum >= 9;
  const discPct = safeNum >= 10 ? 62 : 54;

  return (
    <span
      className="mono"
      style={{
        position: 'relative',
        width: diameter,
        height: diameter,
        borderRadius: 999,
        display: 'inline-grid',
        placeItems: 'center',
        flexShrink: 0,
        overflow: 'hidden',
        background: striped
          ? `linear-gradient(180deg, #F0F0F5 21%, ${color} 21%, ${color} 79%, #F0F0F5 79%)`
          : color,
        border: selected
          ? '1.4px solid rgba(255,255,255,0.88)'
          : '0.8px solid rgba(255,255,255,0.22)',
        boxShadow: 'inset 0 2px 4px rgba(255,255,255,0.34), inset 0 -2px 4px rgba(0,0,0,0.4)',
      }}
    >
      <span
        style={{
          width: `${discPct}%`,
          height: `${discPct}%`,
          borderRadius: 999,
          background: '#FFFFFF',
          color: '#14171C',
          fontSize: Math.max(8, Math.round(diameter * 0.42)),
          fontWeight: 800,
          display: 'grid',
          placeItems: 'center',
          lineHeight: 1,
        }}
      >
        {safeNum}
      </span>
    </span>
  );
};

/**
 * 1:1 replica of macOS CourtBlueprintWatermark inside the Idle Dropzone card
 */
export const CourtBlueprintWatermark: React.FC<{ active?: boolean }> = ({
  active = false,
}) => (
  <svg
    viewBox="0 0 620 236"
    preserveAspectRatio="xMidYMid slice"
    style={{
      position: 'absolute',
      inset: 0,
      width: '100%',
      height: '100%',
      pointerEvents: 'none',
    }}
    aria-hidden="true"
  >
    <g
      fill="none"
      stroke={active ? 'var(--mac-accent)' : '#FFFFFF'}
      strokeOpacity={active ? 0.14 : 0.05}
      strokeWidth="1.2"
      strokeLinecap="round"
    >
      {/* Top half-court paint/key */}
      <rect x="224" y="0" width="172" height="104" />
      <path d="M252 104 A58 58 0 0 0 368 104" />
      {/* 3-point arc */}
      <path d="M96 18 A214 185 0 0 0 524 18" />
      {/* Bottom center circle arc */}
      <path d="M266 236 A44 44 0 0 1 354 236" />
    </g>
  </svg>
);
