import React, { useState } from 'react';
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { createMockIpcAdapter } from '../bridge/mockAdapter';
import type { RimBox } from '../bridge/types';
import {
  computeRimMarkQuality,
  VideoCanvasPlayer,
} from '../components/VideoCanvasPlayer';
import { I18nProvider } from '../i18n/I18nContext';

describe('VideoCanvasPlayer & FFmpeg Media IPC Contract', () => {
  it('computes 3 / 8 / 12 rim marking quality milestones accurately', () => {
    expect(computeRimMarkQuality(0).tier).toBe('none');
    expect(computeRimMarkQuality(2).nextMilestone).toBe(3);
    expect(computeRimMarkQuality(3).tier).toBe('usable');
    expect(computeRimMarkQuality(7).nextMilestone).toBe(8);
    expect(computeRimMarkQuality(8).tier).toBe('excellent');
    expect(computeRimMarkQuality(11).nextMilestone).toBe(12);
    expect(computeRimMarkQuality(12).tier).toBe('perfect');
    expect(computeRimMarkQuality(16).progressPct).toBe(100);
  });

  it('renders canvas player with 9:16 safe frame, detection overlays, 180 flip, and cancels stream on unmount', () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 30 });
    const cancelSpy = vi.spyOn(client, 'cancelVideoStream');
    const onToggleRotate = vi.fn();

    const { unmount } = render(
      <I18nProvider initialLocale="en">
        <VideoCanvasPlayer
          client={client}
          sourcePath="mock://court.mp4"
          durationSec={8}
          rotate180={false}
          onToggleRotate180={onToggleRotate}
          defaultShowVerticalSafeFrame
          rimAnchorX={0.54}
          detectionBoxes={[
            {
              id: 'rim_1',
              kind: 'rim',
              label: 'RIM',
              confidence: 0.96,
              x: 0.45,
              y: 0.24,
              width: 0.12,
              height: 0.11,
            },
            {
              id: 'pl_1',
              kind: 'player',
              label: '#7 Kai',
              confidence: 0.91,
              x: 0.2,
              y: 0.45,
              width: 0.15,
              height: 0.35,
            },
            {
              id: 'ball_1',
              kind: 'ball',
              label: 'BALL',
              confidence: 0.89,
              x: 0.48,
              y: 0.2,
              width: 0.04,
              height: 0.06,
            },
          ]}
        />
      </I18nProvider>
    );

    expect(screen.getByTestId('video-canvas')).toBeInTheDocument();
    expect(screen.getByTestId('safe-frame-9x16')).toBeInTheDocument();
    expect(screen.getByTestId('detection-overlay')).toHaveTextContent('RIM 96%');
    expect(screen.getByTestId('detection-overlay')).toHaveTextContent('#7 Kai 91%');
    // macOS LiveDetectionCanvas rule: ball renders geometry only, NO text micro-label
    expect(screen.getByTestId('detection-overlay')).not.toHaveTextContent('BALL');

    // Toggle 9:16 safe frame off and back on
    fireEvent.click(screen.getByTestId('canvas-safe-frame-btn'));
    expect(screen.queryByTestId('safe-frame-9x16')).not.toBeInTheDocument();

    // Toggle 180° flip callback
    fireEvent.click(screen.getByTestId('canvas-rotate-btn'));
    expect(onToggleRotate).toHaveBeenCalledTimes(1);

    // Cycle playback speed
    const rateBtn = screen.getByTestId('canvas-rate-btn');
    expect(rateBtn).toHaveTextContent('1×');
    fireEvent.click(rateBtn);
    expect(rateBtn).toHaveTextContent('1.5×');

    unmount();
    expect(cancelSpy).toHaveBeenCalled();
  });

  it('supports manual RimMarkBox marking across 16 frames with 3/8/12 quality bar progression', () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 30 });

    const RimMarkHarness: React.FC = () => {
      const [boxes, setBoxes] = useState<RimBox[]>([]);
      return (
        <I18nProvider initialLocale="en">
          <VideoCanvasPlayer
            client={client}
            sourcePath="mock://court.mp4"
            durationSec={120}
            rimMarkMode
            candidateFrameCount={16}
            rimBoxes={boxes}
            onRimBoxesChange={setBoxes}
          />
        </I18nProvider>
      );
    };

    render(<RimMarkHarness />);

    expect(screen.getByTestId('rim-quality-bar')).toBeInTheDocument();
    expect(screen.getByTestId('rim-quality-badge')).toHaveTextContent('0/12');

    // Mark 3 candidate frames -> unlocks Usable tier (3/12)
    fireEvent.click(screen.getByTestId('rim-quick-mark-btn'));
    fireEvent.click(screen.getByTestId('rim-quick-mark-btn'));
    fireEvent.click(screen.getByTestId('rim-quick-mark-btn'));

    expect(screen.getByTestId('rim-quality-badge')).toHaveTextContent(
      '3/12 · Usable'
    );
  });

  it('supports mock desktop media capabilities, 16-frame extraction, and export copy/9:16/cancel', async () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    const caps = await client.detectMediaCapabilities();
    expect(caps.available).toBe(true);
    expect(caps.defaultThreads).toBe(4);

    const frames = await client.extractCandidateFrames('mock://game.mp4', 16);
    expect(frames).toHaveLength(16);

    const copyOutcome = await client.exportDesktopVideo({
      jobId: 'mock_copy',
      sessionId: 'sess_1',
      segments: [
        {
          sourcePath: 'mock://game.mp4',
          startSec: 1,
          endSec: 6,
          rimAnchorX: 0.5,
          rotate180: true,
        },
      ],
      outputPath: '/tmp/out.mp4',
      aspectRatio: 'original',
      preferStreamCopy: true,
    });
    expect(copyOutcome.streamCopyUsed).toBe(true);
    expect(copyOutcome.rotationMetadataDeg).toBe(180);

    await client.cancelDesktopExport('mock_cancel');
    const cancelledOutcome = await client.exportDesktopVideo({
      jobId: 'mock_cancel',
      sessionId: 'sess_1',
      segments: [
        {
          sourcePath: 'mock://game.mp4',
          startSec: 1,
          endSec: 6,
          rimAnchorX: 0.5,
          rotate180: false,
        },
      ],
      outputPath: '/tmp/cancelled.mp4',
      aspectRatio: 'vertical9x16',
      preferStreamCopy: false,
    });
    expect(cancelledOutcome.cancelled).toBe(true);
  });
});
