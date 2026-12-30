import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { App } from '../App';
import { createMockIpcAdapter } from '../bridge/mockAdapter';
import type { VideoSourceMeta } from '../bridge/types';
import { MAX_DEFAULT_LATEST_CLIPS } from '../components/desktop/DesktopApp';
import { buildExportPlan } from '../state/exportPlanner';
import {
  canAdvanceWizardStep,
  nextWizardStep,
  prevWizardStep,
  reorderSources,
  updateSourceRange,
} from '../state/importWizardMachine';
import { ReviewUndoStack } from '../state/reviewUndoStack';

describe('Import Wizard State Machine', () => {
  const sampleSources: VideoSourceMeta[] = [
    {
      id: 's1',
      path: '/videos/part1.mp4',
      fileName: 'part1.mp4',
      durationSec: 600,
      width: 1920,
      height: 1080,
      fps: 60,
      rangeStartSec: 0,
      rangeEndSec: 600,
      isChapterSeries: true,
    },
    {
      id: 's2',
      path: '/videos/part2.mp4',
      fileName: 'part2.mp4',
      durationSec: 500,
      width: 1920,
      height: 1080,
      fps: 60,
      rangeStartSec: 0,
      rangeEndSec: 500,
      isChapterSeries: true,
    },
  ];

  it('reorders segments, clamps per-segment trim ranges, and validates step transitions', () => {
    const reordered = reorderSources(sampleSources, 0, 1);
    expect(reordered.map((s) => s.id)).toEqual(['s2', 's1']);

    const trimmed = updateSourceRange(sampleSources, 's1', 45, 900);
    expect(trimmed[0].rangeStartSec).toBe(45);
    expect(trimmed[0].rangeEndSec).toBe(600);

    expect(
      canAdvanceWizardStep('videos', {
        sessionName: '',
        sources: [],
        mergeAsSameGame: true,
        rotate180: false,
        cameraMode: 'fixed',
        manualRimEnabled: false,
        manualRimBoxes: [],
      })
    ).toEqual({ ok: false, reason: 'no_sources' });

    // Partial manual rim marking (1-2 boxes) blocks until 3+ usable marks
    expect(
      canAdvanceWizardStep('rim', {
        sessionName: '',
        sources: sampleSources,
        mergeAsSameGame: true,
        rotate180: false,
        cameraMode: 'fixed',
        manualRimEnabled: true,
        manualRimBoxes: [
          { x: 0.45, y: 0.2, width: 0.12, height: 0.11, frameIndex: 0 },
        ],
      })
    ).toEqual({ ok: false, reason: 'min_rim_marks' });

    expect(nextWizardStep('videos')).toBe('orientation');
    expect(nextWizardStep('orientation')).toBe('rim');
    expect(nextWizardStep('rim')).toBe('analyze');
    expect(prevWizardStep('rim')).toBe('orientation');
  });
});

describe('ReviewUndoStack', () => {
  it('supports push, undo, redo, and resets redo history on new action', () => {
    const stack = new ReviewUndoStack(3);
    expect(stack.canUndo).toBe(false);
    expect(stack.canRedo).toBe(false);

    stack.push({ kind: 'verdict', clipId: 'c1', before: 'pending', after: 'keep' });
    stack.push({
      kind: 'player',
      clipId: 'c1',
      beforePlayerId: null,
      afterPlayerId: 'pl_1',
    });

    expect(stack.undoCount).toBe(2);
    const undone1 = stack.undo();
    expect(undone1?.kind).toBe('player');
    expect(stack.canRedo).toBe(true);

    const redone1 = stack.redo();
    expect(redone1?.kind).toBe('player');
    expect(stack.canRedo).toBe(false);

    stack.undo();
    stack.push({
      kind: 'retrim',
      clipId: 'c1',
      beforeLeadSec: 4,
      beforeTrailSec: 2.5,
      afterLeadSec: 5,
      afterTrailSec: 3,
    });
    expect(stack.canRedo).toBe(false);
  });
});

describe('Export Planner & Shooter Grouping Protection', () => {
  it('plans lossless single copy, merged 9:16, and per-player jobs excluding dropped clips', async () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    const session = await client.getSessionDetail('sess_night_run_01');
    const updated = await client.updateClipVerdict(
      session.summary.id,
      'clip_06',
      'excluded'
    );

    const singleOrig = buildExportPlan(updated, 'single', 'original');
    expect(singleOrig.totalFiles).toBe(5);
    expect(singleOrig.skippedExcludedCount).toBe(1);
    expect(singleOrig.usesLosslessCopy).toBe(true);

    const mergedVertical = buildExportPlan(updated, 'merged', 'vertical9x16');
    expect(mergedVertical.totalFiles).toBe(1);
    expect(mergedVertical.totalClips).toBe(5);
    expect(mergedVertical.usesLosslessCopy).toBe(false);
    expect(mergedVertical.jobs[0].aspectRatio).toBe('vertical9x16');

    const perPlayer = buildExportPlan(updated, 'perPlayer', 'vertical9x16');
    expect(perPlayer.totalFiles).toBe(3);

    const singlePlayer = buildExportPlan(updated, 'perPlayer', 'original', {
      playerId: 'pl_3',
    });
    expect(singlePlayer.totalFiles).toBe(1);
    expect(singlePlayer.usesLosslessCopy).toBe(true);
  });

  it('preserves manualOverride clip assignments when re-running AI shooter grouping', async () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    const assigned = await client.assignClipPlayer(
      'sess_night_run_01',
      'clip_03',
      'pl_3'
    );
    const clipBefore = assigned.clips.find((c) => c.id === 'clip_03');
    expect(clipBefore?.manualOverride).toBe(true);
    expect(clipBefore?.playerId).toBe('pl_3');

    const regrouped = await client.runShooterGrouping('sess_night_run_01');
    const clipAfter = regrouped.clips.find((c) => c.id === 'clip_03');
    expect(clipAfter?.playerId).toBe('pl_3');
    expect(clipAfter?.manualOverride).toBe(true);
  });
});

describe('Desktop Business Closed-Loop UI', () => {
  it('enforces max 5 latest clip cards with expand toggle, Undo/Redo, and Export Modal run inside macOS Review Workbench', async () => {
    const client = createMockIpcAdapter({ tickIntervalMs: 10 });
    render(
      <App
        client={client}
        initialLocale="en"
        initialViewportOverride="desktop"
      />
    );

    // Enter Library -> Session Review Workbench
    fireEvent.click(await screen.findByTestId('mac-nav-results'));
    fireEvent.click(await screen.findByTestId('mac-enter-review-btn'));

    const strip = await screen.findByTestId('latest-clips-strip');
    await waitFor(() => {
      expect(strip.querySelectorAll('.clip-card').length).toBe(
        MAX_DEFAULT_LATEST_CLIPS
      );
    });

    // Expand all 6 clips
    fireEvent.click(screen.getByTestId('toggle-expand-clips'));
    await waitFor(() => {
      expect(strip.querySelectorAll('.clip-card').length).toBe(6);
    });

    // Exclude active clip, then Undo via button
    fireEvent.click(screen.getByTestId('verdict-exclude-btn'));
    await waitFor(() => {
      expect(screen.getByTestId('review-undo-btn')).not.toBeDisabled();
    });
    fireEvent.click(screen.getByTestId('review-undo-btn'));
    await waitFor(() => {
      expect(screen.getByTestId('review-redo-btn')).not.toBeDisabled();
    });

    // Run Export Studio modal end-to-end
    fireEvent.click(screen.getByTestId('mac-export-session-btn'));
    fireEvent.click(screen.getByTestId('export-mode-perPlayer'));
    fireEvent.click(screen.getByTestId('export-start-btn'));
    expect(await screen.findByTestId('export-done-banner')).toBeInTheDocument();
  });
});
