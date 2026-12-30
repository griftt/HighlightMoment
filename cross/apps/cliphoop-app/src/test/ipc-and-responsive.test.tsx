import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { App } from '../App';
import {
  createMockIpcAdapter,
  detectRuntimePlatform,
  isAndroidRuntime,
  isTauriRuntime,
} from '../bridge/ipc';
import type { AnalysisProgressEvent } from '../bridge/types';
import {
  DESKTOP_BREAKPOINT_PX,
  resolveViewportMode,
} from '../hooks/useViewportMode';

describe('IPC Mock Contract & Responsive Breakpoints', () => {
  it('uses mock mode outside Tauri runtime and exposes bundled offline V1 beta info', async () => {
    expect(isTauriRuntime()).toBe(false);
    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    expect(client.mode).toBe('mock');

    const info = await client.getRuntimeInfo();
    expect(info.appName).toBe('ClipHoop');
    expect(info.freeBetaV1).toBe(true);
    expect(info.resources.modelsBundled).toBe(true);
    expect(info.resources.offlineOnly).toBe(true);
  });

  it('streams analysis progress with FPS and updates session verdicts, players, retrim, and export', async () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 5 });
    const events: AnalysisProgressEvent[] = [];
    const unlisten = await client.onAnalysisProgress((evt) => events.push(evt));

    const sources = await client.pickVideoFiles();
    expect(sources.length).toBeGreaterThanOrEqual(2);

    const handle = await client.startAnalysis({
      sessionName: 'Test Scrimmage',
      sources,
      mergeAsSameGame: true,
      rotate180: true,
      cameraMode: 'fixed',
      detectionMode: 'balanced',
      manualRimBoxes: [{ x: 0.45, y: 0.22, width: 0.12, height: 0.11, frameIndex: 0 }],
      leadSec: 4.0,
      trailSec: 2.5,
    });

    await waitFor(
      () => {
        expect(events.some((e) => e.stage === 'done')).toBe(true);
      },
      { timeout: 1500 }
    );
    unlisten();

    expect(events.some((e) => e.currentFps > 0)).toBe(true);

    const detail = await client.getSessionDetail(handle.sessionId);
    expect(detail.summary.name).toBe('Test Scrimmage');
    expect(detail.summary.rotated180).toBe(true);
    expect(detail.clips.length).toBe(2);

    const afterExclude = await client.updateClipVerdict(
      handle.sessionId,
      detail.clips[0].id,
      'excluded'
    );
    expect(afterExclude.summary.excludedCount).toBe(1);

    const afterPlayer = await client.createPlayerGroup(
      handle.sessionId,
      '#99 Clutch',
      detail.clips[1].id
    );
    expect(afterPlayer.players.some((p) => p.name === '#99 Clutch')).toBe(true);

    const afterRetrim = await client.retrimClip(
      handle.sessionId,
      detail.clips[1].id,
      5.0,
      3.0
    );
    const updatedClip = afterRetrim.clips.find((c) => c.id === detail.clips[1].id);
    expect(updatedClip?.durationSec).toBe(8.0);

    const exported = await client.exportHighlights({
      sessionId: handle.sessionId,
      mode: 'merged',
      aspectRatio: 'vertical9x16',
    });
    expect(exported.exportedCount).toBe(1);
    expect(exported.aspectRatio).toBe('vertical9x16');
  });

  it('switches desktop (>=900px) and mobile (<900px) breakpoints accurately', () => {
    expect(DESKTOP_BREAKPOINT_PX).toBe(900);
    expect(resolveViewportMode(1280)).toBe('desktop');
    expect(resolveViewportMode(900)).toBe('desktop');
    expect(resolveViewportMode(899)).toBe('mobile');
    expect(resolveViewportMode(390)).toBe('mobile');
    expect(resolveViewportMode(1280, 'mobile')).toBe('mobile');
    expect(resolveViewportMode(390, 'desktop')).toBe('desktop');
  });

  it('routes runtime platform across Android Tauri, Desktop Tauri, and Web Mock cleanly', async () => {
    expect(isAndroidRuntime('Mozilla/5.0 (Linux; Android 15; Pixel 9)')).toBe(true);
    expect(isAndroidRuntime('Mozilla/5.0 (Windows NT 10.0; Win64; x64)')).toBe(false);

    expect(
      detectRuntimePlatform({
        tauriRuntime: true,
        userAgent: 'Mozilla/5.0 (Linux; Android 15; Pixel 9)',
      })
    ).toBe('android');
    expect(
      detectRuntimePlatform({
        tauriRuntime: true,
        userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
      })
    ).toBe('desktop');
    expect(detectRuntimePlatform({ tauriRuntime: false })).toBe('web-mock');

    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    expect(client.platform).toBe('web-mock');
    const guard = await client.startMobileAnalysisService('Night Run', 25);
    expect(guard.serviceRunning).toBe(true);
    expect(guard.thermalLevel).toBe('normal');

    const frames = await client.extractAndroid720pFrames(
      'content://media/external/video/media/42',
      250,
      8,
      true
    );
    expect(frames.extractedCount).toBe(8);
    expect(frames.width).toBe(1280);
    expect(frames.height).toBe(720);
  });
});

describe('Responsive Dual-End UI Flows', () => {
  it('renders Desktop workspace matching native macOS 3-tab Sidebar, Idle Dropzone, 4-Step Import Wizard, 2-Level Library, Export Modal, and 4 Dark Themes', async () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    render(
      <App
        client={client}
        initialLocale="en"
        initialViewportOverride="desktop"
      />
    );

    expect(await screen.findByTestId('desktop-shell')).toBeInTheDocument();
    expect(screen.getByTestId('mac-sidebar')).toBeInTheDocument();
    expect(screen.getByTestId('mac-idle-dashboard')).toBeInTheDocument();

    // Open Camera Angle Guide from idle dashboard
    fireEvent.click(screen.getByTestId('mac-camera-guide-btn'));
    expect(screen.getByTestId('mac-camera-guide-modal')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: /Got It/i }));

    // Open 4-Step Import Wizard via dropzone and verify macOS 1:1 Step Bar, Thumbnail + DualThumbSlider, Step 2 (180° flip + Camera + Manual Rim toggle), and Output Summary
    fireEvent.click(screen.getByTestId('mac-import-dropzone'));
    expect(
      await screen.findByText(/Merge as Same Game Session/i)
    ).toBeInTheDocument();
    expect(screen.getByTestId('mac-wizard-stepbar')).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.getByTestId('wizard-source-row-0')).toBeInTheDocument();
      expect(screen.getByTestId('wizard-source-thumb-0')).toBeInTheDocument();
    });
    expect(screen.getAllByTestId('dual-thumb-range-slider').length).toBeGreaterThanOrEqual(1);
    fireEvent.click(screen.getByTestId('wizard-next-btn'));
    expect(screen.getByTestId('wizard-rotate-180-btn')).toBeInTheDocument();
    expect(screen.getByTestId('wizard-manual-rim-toggle')).toBeInTheDocument();
    // Next goes directly to Output confirmation when manualRimEnabled is off
    fireEvent.click(screen.getByTestId('wizard-next-btn'));
    expect(screen.getByTestId('mac-wizard-output-step')).toBeInTheDocument();

    // Navigate to Library Level 1 -> Level 2 immersive Review Workbench (auto-collapses sidebar)
    fireEvent.click(screen.getByTestId('mac-nav-results'));
    expect(await screen.findByTestId('mac-library-sessions')).toBeInTheDocument();
    expect(screen.getByTestId('mac-session-hero')).toHaveTextContent(
      'Night Run · East Court 5v5'
    );
    fireEvent.click(screen.getByTestId('mac-enter-review-btn'));
    expect(await screen.findByTestId('mac-review-workbench')).toBeInTheDocument();
    expect(screen.queryByTestId('mac-sidebar')).not.toBeInTheDocument();

    // Open Export Modal from workbench top bar and verify scopes + 9:16 option
    fireEvent.click(screen.getByTestId('mac-export-session-btn'));
    expect(screen.getByText('Per Goal')).toBeInTheDocument();
    expect(screen.getByText('Full Game')).toBeInTheDocument();
    expect(screen.getByText('By Player')).toBeInTheDocument();
    expect(screen.getByText(/9:16 Vertical Center Crop/i)).toBeInTheDocument();

    // Return to Library, verify sidebar restores, and inspect Settings 4 macOS dark themes + strictly 2 detection modes
    fireEvent.click(screen.getByTestId('mac-back-to-library-btn'));
    expect(await screen.findByTestId('mac-sidebar')).toBeInTheDocument();
    fireEvent.click(screen.getByTestId('mac-nav-settings'));
    expect(await screen.findByTestId('mac-settings-view')).toBeInTheDocument();
    expect(screen.getByTestId('mac-theme-courtOrange')).toBeInTheDocument();
    expect(screen.getByTestId('mac-theme-obsidianCyan')).toBeInTheDocument();
    expect(screen.getByTestId('mac-theme-royalGold')).toBeInTheDocument();
    expect(screen.getByTestId('mac-theme-proMono')).toBeInTheDocument();
    expect(screen.getByTestId('mac-detection-mode-balanced')).toBeInTheDocument();
    expect(screen.getByTestId('mac-detection-mode-strict')).toBeInTheDocument();
    expect(screen.queryByTestId('mac-detection-mode-loose')).not.toBeInTheDocument();
    expect(screen.queryByText(/^High Recall$/)).not.toBeInTheDocument();
  });

  it('renders Android Mobile matching native iOS V3 phone frame, 3-tab dock, full IOSSettingsView (2-tier mode), and TikTok vertical swipe review with auto-next on Drop (剔除)', async () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    render(
      <App
        client={client}
        initialLocale="zh-CN"
        initialViewportOverride="mobile"
        skipMobileSplash
      />
    );

    expect(await screen.findByTestId('ios-phone-frame')).toBeInTheDocument();
    expect(await screen.findByTestId('mobile-shell')).toBeInTheDocument();
    expect(screen.getByTestId('ios-floating-tab-dock')).toBeInTheDocument();
    expect(screen.getByTestId('mobile-single-import-cta')).toHaveTextContent(
      '导入比赛'
    );

    // Open iOS V3 Camera & Quality Guide sheet from Home
    fireEvent.click(screen.getByTestId('ios-home-guide-btn'));
    expect(screen.getByTestId('ios-camera-guide-sheet')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: /知道了|Got It/i }));

    // Check Me tab flagship stats hero + full IOSSettingsView (strictly 2 detection modes: 均衡 / 严格)
    fireEvent.click(screen.getByRole('button', { name: '我的' }));
    expect(await screen.findByTestId('ios-me-stats-hero')).toBeInTheDocument();
    fireEvent.click(screen.getByLabelText('设置'));
    expect(await screen.findByTestId('ios-settings-view')).toBeInTheDocument();
    expect(screen.getByTestId('ios-detection-mode-balanced')).toHaveTextContent('均衡');
    expect(screen.getByTestId('ios-detection-mode-strict')).toHaveTextContent('严格');
    expect(screen.queryByText(/宽松/)).not.toBeInTheDocument();
    expect(screen.getByTestId('ios-settings-camera-fixed')).toBeInTheDocument();
    expect(screen.getByTestId('ios-clear-cache-btn')).toBeInTheDocument();
    fireEvent.click(screen.getByTestId('ios-settings-done-btn'));

    fireEvent.click(screen.getByRole('button', { name: '首页' }));

    // Tap latest game hero card to enter TikTok/Douyin-style vertical swipe review
    fireEvent.click(await screen.findByTestId('ios-featured-hero'));
    expect(await screen.findByTestId('mobile-swipe-review')).toBeInTheDocument();

    // Verify circular back button, right-side 2-char buttons (剔除 / 转发 / 保存), and ultra-thin progress bar
    expect(screen.getByLabelText('返回')).toBeInTheDocument();
    expect(screen.getByTestId('swipe-drop-btn')).toHaveTextContent('剔除');
    expect(screen.getByTestId('swipe-share-btn')).toHaveTextContent('转发');
    expect(screen.getByTestId('swipe-save-btn')).toHaveTextContent('保存');
    expect(screen.getByTestId('swipe-hairline-progress')).toBeInTheDocument();

    const firstTitle = screen.getByTestId('swipe-current-title').textContent;
    expect(firstTitle).toContain('Goal #01');

    // Click 剔除 and confirm automatic advance to Goal #02
    fireEvent.click(screen.getByTestId('swipe-drop-btn'));
    await waitFor(() => {
      expect(screen.getByTestId('swipe-current-title').textContent).toContain(
        'Goal #02'
      );
    });
  });

  it('renders 0-session real empty state cleanly inside phone frame with first-run hero, guide tile, and Import CTA', async () => {
    const baseClient = createMockIpcAdapter({ tickIntervalMs: 10 });
    const emptyClient = {
      ...baseClient,
      listSessions: async () => [],
    };
    render(
      <App
        client={emptyClient}
        initialLocale="zh-CN"
        initialViewportOverride="mobile"
        skipMobileSplash
      />
    );

    expect(await screen.findByTestId('ios-phone-frame')).toBeInTheDocument();
    expect(await screen.findByTestId('ios-first-run-hero')).toHaveTextContent(
      '打完球，集锦自动就位'
    );
    expect(screen.getByTestId('ios-empty-guide-tile')).toBeInTheDocument();
    expect(screen.getByTestId('mobile-single-import-cta')).toHaveTextContent(
      '导入比赛'
    );
    expect(screen.getByTestId('cliphoop-brand-icon')).toBeInTheDocument();

    // Highlights tab in 0-session state renders empty library card cleanly
    fireEvent.click(screen.getByRole('button', { name: '高光' }));
    expect(await screen.findByTestId('ios-games-empty-card')).toHaveTextContent(
      '暂无精彩集锦'
    );
  });
});
