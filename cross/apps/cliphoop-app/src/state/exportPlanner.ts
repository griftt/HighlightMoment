import type {
  AspectRatio,
  DesktopExportJobSpec,
  ExportMode,
  ExportSegmentSpec,
  HighlightClip,
  SessionDetail,
} from '../bridge/types';

export interface ExportPlan {
  jobs: DesktopExportJobSpec[];
  totalClips: number;
  totalFiles: number;
  estimatedDurationSec: number;
  skippedExcludedCount: number;
  usesLosslessCopy: boolean;
}

function sanitizeFileSlug(raw: string): string {
  return (
    raw
      .toLowerCase()
      .replace(/[^a-z0-9\u4e00-\u9fa5_-]+/gi, '_')
      .replace(/^_+|_+$/g, '') || 'cliphoop'
  );
}

function clipToSegment(
  clip: HighlightClip,
  rotated180: boolean
): ExportSegmentSpec {
  const startSec = Math.max(0, Number((clip.sourceTimestampSec - clip.leadSec).toFixed(2)));
  const endSec = Number((startSec + clip.durationSec).toFixed(2));
  return {
    sourcePath: clip.sourceFileName,
    startSec,
    endSec,
    rimAnchorX: clip.rimAnchorX,
    rotate180: rotated180,
  };
}

export function buildExportPlan(
  session: SessionDetail,
  mode: ExportMode,
  aspectRatio: AspectRatio,
  options?: {
    playerId?: string | null;
    outputDir?: string;
    includePending?: boolean;
  }
): ExportPlan {
  const includePending = options?.includePending ?? true;
  const outputDir =
    options?.outputDir?.trim() || `ClipHoopExports/${sanitizeFileSlug(session.summary.name)}`;
  const skippedExcludedCount = session.clips.filter(
    (c) => c.verdict === 'excluded'
  ).length;

  const eligibleClips = session.clips
    .filter((c) => {
      if (c.verdict === 'excluded') return false;
      if (!includePending && c.verdict === 'pending') return false;
      return true;
    })
    .sort((a, b) => a.index - b.index);

  const jobs: DesktopExportJobSpec[] = [];
  const rotated180 = session.summary.rotated180;
  const aspectTag = aspectRatio === 'vertical9x16' ? '9x16' : 'orig';

  if (mode === 'single') {
    for (const clip of eligibleClips) {
      jobs.push({
        jobId: `exp_${session.summary.id}_${clip.id}_${aspectTag}`,
        sessionId: session.summary.id,
        segments: [clipToSegment(clip, rotated180)],
        outputPath: `${outputDir}/goal_${String(clip.index).padStart(2, '0')}_${aspectTag}.mp4`,
        aspectRatio,
        preferStreamCopy: aspectRatio === 'original',
        threads: 4,
      });
    }
  } else if (mode === 'merged') {
    if (eligibleClips.length > 0) {
      jobs.push({
        jobId: `exp_${session.summary.id}_full_${aspectTag}`,
        sessionId: session.summary.id,
        segments: eligibleClips.map((c) => clipToSegment(c, rotated180)),
        outputPath: `${outputDir}/${sanitizeFileSlug(session.summary.name)}_full_${aspectTag}.mp4`,
        aspectRatio,
        preferStreamCopy: false,
        threads: 4,
      });
    }
  } else {
    const targetPlayers = options?.playerId
      ? session.players.filter((p) => p.id === options.playerId)
      : session.players;

    for (const player of targetPlayers) {
      const playerClips = eligibleClips.filter((c) => c.playerId === player.id);
      if (playerClips.length === 0) continue;
      jobs.push({
        jobId: `exp_${session.summary.id}_${player.id}_${aspectTag}`,
        sessionId: session.summary.id,
        segments: playerClips.map((c) => clipToSegment(c, rotated180)),
        outputPath: `${outputDir}/${sanitizeFileSlug(player.name)}_${aspectTag}.mp4`,
        aspectRatio,
        preferStreamCopy: playerClips.length === 1 && aspectRatio === 'original',
        threads: 4,
      });
    }
  }

  const totalClips = jobs.reduce((sum, job) => sum + job.segments.length, 0);
  const estimatedDurationSec = Number(
    jobs
      .reduce(
        (sum, job) =>
          sum +
          job.segments.reduce(
            (segSum, seg) => segSum + Math.max(0.1, seg.endSec - seg.startSec),
            0
          ),
        0
      )
      .toFixed(1)
  );

  return {
    jobs,
    totalClips,
    totalFiles: jobs.length,
    estimatedDurationSec,
    skippedExcludedCount,
    usesLosslessCopy: jobs.length > 0 && jobs.every((j) => j.preferStreamCopy),
  };
}
