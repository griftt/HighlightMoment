import React from 'react';

export const BrandMark: React.FC<{ size?: number }> = ({ size = 28 }) => (
  <svg
    width={size}
    height={size}
    viewBox="0 0 36 36"
    fill="none"
    aria-hidden="true"
  >
    <rect
      x="1"
      y="1"
      width="34"
      height="34"
      rx="10"
      fill="#0D1017"
      stroke="rgba(255,255,255,0.16)"
    />
    <circle
      cx="17"
      cy="19"
      r="8.5"
      stroke="#FF8A2B"
      strokeWidth="2.2"
    />
    <path
      d="M11 14.5C15.5 16.5 19.5 16.5 23 14.5M10.5 22.8C14.8 20.6 19.2 20.6 23.5 22.8M17 10.5V27.5"
      stroke="rgba(255,138,43,0.68)"
      strokeWidth="1.4"
      strokeLinecap="round"
    />
    <path
      d="M25.5 7.5L26.6 10.4L29.5 11.5L26.6 12.6L25.5 15.5L24.4 12.6L21.5 11.5L24.4 10.4L25.5 7.5Z"
      fill="#FFFFFF"
    />
  </svg>
);
