import type { CameraMode, RimBox, VideoSourceMeta } from '../bridge/types';

export type ImportWizardStep = 'videos' | 'orientation' | 'rim' | 'analyze';

export const IMPORT_WIZARD_STEPS: readonly ImportWizardStep[] = [
  'videos',
  'orientation',
  'rim',
  'analyze',
] as const;

export interface ImportWizardDraft {
  sessionName: string;
  sources: VideoSourceMeta[];
  mergeAsSameGame: boolean;
  rotate180: boolean;
  cameraMode: CameraMode;
  manualRimEnabled: boolean;
  manualRimBoxes: RimBox[];
}

export function reorderSources(
  sources: VideoSourceMeta[],
  fromIndex: number,
  toIndex: number
): VideoSourceMeta[] {
  if (
    fromIndex === toIndex ||
    fromIndex < 0 ||
    toIndex < 0 ||
    fromIndex >= sources.length ||
    toIndex >= sources.length
  ) {
    return sources;
  }
  const next = [...sources];
  const [moved] = next.splice(fromIndex, 1);
  next.splice(toIndex, 0, moved);
  return next;
}

export function updateSourceRange(
  sources: VideoSourceMeta[],
  sourceId: string,
  rangeStartSec: number,
  rangeEndSec: number
): VideoSourceMeta[] {
  return sources.map((src) => {
    if (src.id !== sourceId) return src;
    const maxDur = Math.max(1, src.durationSec);
    const clampedStart = Math.max(0, Math.min(rangeStartSec, maxDur - 1));
    const clampedEnd = Math.max(clampedStart + 1, Math.min(rangeEndSec, maxDur));
    return {
      ...src,
      rangeStartSec: Number(clampedStart.toFixed(1)),
      rangeEndSec: Number(clampedEnd.toFixed(1)),
    };
  });
}

export function getStepIndex(step: ImportWizardStep): number {
  return IMPORT_WIZARD_STEPS.indexOf(step);
}

export function nextWizardStep(step: ImportWizardStep): ImportWizardStep {
  const idx = getStepIndex(step);
  return IMPORT_WIZARD_STEPS[Math.min(IMPORT_WIZARD_STEPS.length - 1, idx + 1)];
}

export function prevWizardStep(step: ImportWizardStep): ImportWizardStep {
  const idx = getStepIndex(step);
  return IMPORT_WIZARD_STEPS[Math.max(0, idx - 1)];
}

export function canAdvanceWizardStep(
  step: ImportWizardStep,
  draft: ImportWizardDraft
): { ok: boolean; reason?: 'no_sources' | 'min_rim_marks' } {
  if (step === 'videos' && draft.sources.length === 0) {
    return { ok: false, reason: 'no_sources' };
  }
  if (
    step === 'rim' &&
    draft.cameraMode === 'fixed' &&
    draft.manualRimEnabled &&
    draft.manualRimBoxes.length > 0 &&
    draft.manualRimBoxes.length < 3
  ) {
    return { ok: false, reason: 'min_rim_marks' };
  }
  return { ok: true };
}
