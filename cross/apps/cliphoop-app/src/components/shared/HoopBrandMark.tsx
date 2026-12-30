import React, { useId } from 'react';

/**
 * Official 2B Clean AppIcon (synced 1:1 with commit 349e84d docs/assets/app-icon-2b-clean.svg)
 */
export const HoopBrandMark: React.FC<{ size?: number }> = ({ size = 54 }) => {
  const uid = useId().replace(/:/g, '');
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 512 512"
      fill="none"
      aria-hidden="true"
      data-testid="cliphoop-brand-icon"
      style={{ flexShrink: 0 }}
    >
      <defs>
        <clipPath id={`${uid}-sq`}>
          <rect x="44" y="44" width="424" height="424" rx="96" ry="96" />
        </clipPath>
        <linearGradient id={`${uid}-bg`} x1="0%" y1="0%" x2="100%" y2="100%">
          <stop offset="0%" stopColor="#fbfcfd" />
          <stop offset="55%" stopColor="#f4f6fa" />
          <stop offset="100%" stopColor="#eaedf5" />
        </linearGradient>
        <linearGradient
          id={`${uid}-arc`}
          x1="118"
          y1="368"
          x2="310"
          y2="170"
          gradientUnits="userSpaceOnUse"
        >
          <stop offset="0%" stopColor="#fac8b0" stopOpacity="0.45" />
          <stop offset="35%" stopColor="#ff864a" stopOpacity="0.9" />
          <stop offset="75%" stopColor="#ff5e1a" stopOpacity="1" />
          <stop offset="100%" stopColor="#f0470a" stopOpacity="1" />
        </linearGradient>
        <linearGradient
          id={`${uid}-navy`}
          x1="260"
          y1="140"
          x2="404"
          y2="284"
          gradientUnits="userSpaceOnUse"
        >
          <stop offset="0%" stopColor="#193978" />
          <stop offset="55%" stopColor="#102859" />
          <stop offset="100%" stopColor="#0a1b3d" />
        </linearGradient>
        <radialGradient id={`${uid}-ball`} cx="38%" cy="32%" r="68%">
          <stop offset="0%" stopColor="#ffa34d" />
          <stop offset="46%" stopColor="#ff6b22" />
          <stop offset="88%" stopColor="#e8490c" />
          <stop offset="100%" stopColor="#c93805" />
        </radialGradient>
        <radialGradient id={`${uid}-halo`} cx="50%" cy="50%" r="50%">
          <stop offset="68%" stopColor="#ff6b22" stopOpacity="0.45" />
          <stop offset="100%" stopColor="#ff6b22" stopOpacity="0" />
        </radialGradient>
        <clipPath id={`${uid}-bclip`}>
          <circle cx="332" cy="212" r="49" />
        </clipPath>
      </defs>

      <rect x="44" y="44" width="424" height="424" rx="96" ry="96" fill={`url(#${uid}-bg)`} />

      <g clipPath={`url(#${uid}-sq)`}>
        <circle cx="110" cy="95" r="220" fill="#ff9d66" fillOpacity="0.085" />
        <circle cx="430" cy="430" r="245" fill="#94a3b8" fillOpacity="0.145" />
        <rect
          x="45"
          y="45"
          width="422"
          height="422"
          rx="95"
          ry="95"
          fill="none"
          stroke="#ffffff"
          strokeOpacity="0.85"
          strokeWidth="2"
        />
        <path
          fill={`url(#${uid}-arc)`}
          d="M 120.9 368.7 L 126.1 348.9 L 131.4 330.1 L 136.8 312.2 L 142.3 295.2 L 147.9 279.2 L 153.5 264.1 L 159.2 250.0 L 164.9 236.8 L 170.8 224.6 L 176.6 213.3 L 182.5 203.0 L 188.5 193.7 L 194.5 185.3 L 200.5 177.9 L 206.5 171.5 L 212.4 166.0 L 218.4 161.6 L 224.2 158.0 L 229.9 155.4 L 235.6 153.7 L 241.1 152.8 L 246.7 152.7 L 252.2 153.4 L 257.8 154.8 L 263.6 157.1 L 269.5 160.2 L 275.6 164.2 L 281.9 169.1 L 288.3 174.8 L 294.9 181.6 L 301.5 189.2 L 308.3 197.9 L 325.2 184.4 L 317.4 175.4 L 309.5 167.3 L 301.7 160.1 L 293.9 153.8 L 286.0 148.5 L 278.2 144.1 L 270.3 140.7 L 262.4 138.3 L 254.5 136.9 L 246.7 136.6 L 239.0 137.4 L 231.5 139.2 L 224.2 142.0 L 217.2 145.9 L 210.4 150.6 L 203.8 156.3 L 197.4 162.8 L 191.2 170.2 L 185.1 178.5 L 179.2 187.7 L 173.4 197.7 L 167.7 208.6 L 162.1 220.4 L 156.5 233.1 L 151.1 246.7 L 145.7 261.2 L 140.5 276.6 L 135.3 293.0 L 130.1 310.2 L 125.1 328.3 L 120.0 347.3 L 115.1 367.3 Z"
        />
        <circle cx="118" cy="368" r="6" fill="#f7b699" stroke="#ffffff" strokeWidth="2.2" />
        <circle cx="332" cy="212" r="76" fill="#ffffff" />
        <circle cx="332" cy="212" r="71.5" fill={`url(#${uid}-navy)`} />
        <circle cx="332" cy="212" r="59" fill={`url(#${uid}-halo)`} />
        <g stroke="#ffffff" strokeWidth="4" strokeLinecap="round" strokeOpacity="0.92">
          <line x1="332" y1="142.5" x2="332" y2="154.5" />
          <line x1="332" y1="269.5" x2="332" y2="281.5" />
          <line x1="262.5" y1="212" x2="274.5" y2="212" />
          <line x1="389.5" y1="212" x2="401.5" y2="212" />
        </g>
        <circle cx="332" cy="212" r="49" fill={`url(#${uid}-ball)`} />
        <g
          clipPath={`url(#${uid}-bclip)`}
          fill="none"
          stroke="#0f2557"
          strokeWidth="4.5"
          strokeLinecap="round"
        >
          <path d="M 278 214 Q 332 226 386 208" />
          <path d="M 328 158 Q 344 212 326 266" />
          <path d="M 294 172 Q 312 204 294 242" strokeWidth="4" />
          <path d="M 366 172 Q 352 204 368 242" strokeWidth="4" strokeOpacity="0.85" />
        </g>
        <ellipse
          cx="312"
          cy="190"
          rx="11"
          ry="8"
          transform="rotate(-28 312 190)"
          fill="#fff4e6"
          fillOpacity="0.56"
        />
      </g>

      <rect
        x="44"
        y="44"
        width="424"
        height="424"
        rx="96"
        ry="96"
        fill="none"
        stroke="#0f172a"
        strokeOpacity="0.08"
        strokeWidth="1.5"
      />
    </svg>
  );
};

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
