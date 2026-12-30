import { useEffect, useState } from 'react';

export const DESKTOP_BREAKPOINT_PX = 900;

export type ViewportMode = 'desktop' | 'mobile';
export type ViewportOverride = 'auto' | ViewportMode;

export function resolveViewportMode(
  width: number,
  override: ViewportOverride = 'auto'
): ViewportMode {
  if (override === 'desktop' || override === 'mobile') {
    return override;
  }
  return width >= DESKTOP_BREAKPOINT_PX ? 'desktop' : 'mobile';
}

export function useViewportMode(initialOverride: ViewportOverride = 'auto') {
  const [windowWidth, setWindowWidth] = useState<number>(() =>
    typeof window !== 'undefined' ? window.innerWidth : 1280
  );
  const [override, setOverride] = useState<ViewportOverride>(initialOverride);

  useEffect(() => {
    const handleResize = () => setWindowWidth(window.innerWidth);
    window.addEventListener('resize', handleResize);
    return () => window.removeEventListener('resize', handleResize);
  }, []);

  const mode = resolveViewportMode(windowWidth, override);

  return {
    mode,
    windowWidth,
    override,
    setOverride,
  };
}
