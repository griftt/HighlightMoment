import React, { useCallback, useEffect, useId, useMemo, useRef, useState } from 'react';
import {
  Crosshair,
  Eye,
  FastForward,
  Frame,
  Pause,
  Play,
  Rewind,
  RotateCcw,
  RotateCw,
  Trash2,
  Volume2,
  VolumeX,
} from 'lucide-react';
import type {
  DetectionOverlayBox,
  ExtractedFrame,
  IpcClient,
  RimBox,
  StreamFramePayload,
} from '../bridge/types';
import { useI18n } from '../i18n/I18nContext';

export interface RimQualityInfo {
  tier: 'none' | 'usable' | 'excellent' | 'perfect';
  labelKey: string;
  count: number;
  progressPct: number;
  nextMilestone: 3 | 8 | 12 | null;
}

export function computeRimMarkQuality(count: number): RimQualityInfo {
  const safeCount = Math.max(0, count);
  const progressPct = Math.min(100, Math.round((safeCount / 12) * 100));
  if (safeCount >= 12) {
    return {
      tier: 'perfect',
      labelKey: 'import.rim_tier_perfect',
      count: safeCount,
      progressPct: 100,
      nextMilestone: null,
    };
  }
  if (safeCount >= 8) {
    return {
      tier: 'excellent',
      labelKey: 'import.rim_tier_excellent',
      count: safeCount,
      progressPct,
      nextMilestone: 12,
    };
  }
  if (safeCount >= 3) {
    return {
      tier: 'usable',
      labelKey: 'import.rim_tier_usable',
      count: safeCount,
      progressPct,
      nextMilestone: 8,
    };
  }
  return {
    tier: 'none',
    labelKey: 'import.rim_tier_none',
    count: safeCount,
    progressPct,
    nextMilestone: 3,
  };
}

export class AudioSyncClock {
  private ctx: AudioContext | null = null;
  private gainNode: GainNode | null = null;
  private sourceNode: AudioBufferSourceNode | null = null;
  private buffer: AudioBuffer | null = null;
  private muted = false;

  async loadBase64Wav(base64Data: string): Promise<boolean> {
    if (!base64Data || typeof window === 'undefined') return false;
    const AudioCtx =
      window.AudioContext ||
      (window as unknown as { webkitAudioContext?: typeof AudioContext })
        .webkitAudioContext;
    if (!AudioCtx) return false;

    try {
      if (!this.ctx) {
        this.ctx = new AudioCtx();
        this.gainNode = this.ctx.createGain();
        this.gainNode.connect(this.ctx.destination);
      }
      const binary = window.atob(base64Data);
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i += 1) {
        bytes[i] = binary.charCodeAt(i);
      }
      this.buffer = await this.ctx.decodeAudioData(bytes.buffer.slice(0));
      return true;
    } catch {
      this.buffer = null;
      return false;
    }
  }

  play(offsetSec: number, playbackRate: number) {
    if (!this.ctx || !this.gainNode || !this.buffer) return;
    this.stopSource();
    if (this.ctx.state === 'suspended') {
      void this.ctx.resume();
    }
    const src = this.ctx.createBufferSource();
    src.buffer = this.buffer;
    src.playbackRate.value = playbackRate;
    src.connect(this.gainNode);
    const safeOffset = Math.max(0, Math.min(offsetSec, Math.max(0, this.buffer.duration - 0.05)));
    try {
      src.start(0, safeOffset);
      this.sourceNode = src;
    } catch {
      // Ignore WebAudio autoplay restrictions in background tabs
    }
  }

  pause() {
    this.stopSource();
  }

  setRate(rate: number) {
    if (this.sourceNode) {
      this.sourceNode.playbackRate.value = rate;
    }
  }

  setMuted(nextMuted: boolean) {
    this.muted = nextMuted;
    if (this.gainNode) {
      this.gainNode.gain.value = this.muted ? 0 : 1;
    }
  }

  private stopSource() {
    if (this.sourceNode) {
      try {
        this.sourceNode.stop();
      } catch {
        // Already stopped
      }
      this.sourceNode.disconnect();
      this.sourceNode = null;
    }
  }

  dispose() {
    this.stopSource();
    if (this.ctx) {
      void this.ctx.close();
      this.ctx = null;
      this.gainNode = null;
    }
    this.buffer = null;
  }
}

export interface VideoCanvasPlayerProps {
  client: IpcClient;
  sourcePath?: string;
  title?: string;
  durationSec: number;
  initialTimeSec?: number;
  rotate180?: boolean;
  onToggleRotate180?: () => void;
  defaultShowVerticalSafeFrame?: boolean;
  rimAnchorX?: number;
  detectionBoxes?: DetectionOverlayBox[];
  defaultShowDetections?: boolean;
  rimMarkMode?: boolean;
  rimBoxes?: RimBox[];
  onRimBoxesChange?: (boxes: RimBox[]) => void;
  candidateFrameCount?: number;
  compact?: boolean;
  onTimeUpdate?: (timeSec: number, progressPct: number) => void;
}

function drawProceduralCourtFrame(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  progress: number,
  rimAnchorX: number,
  rotate180: boolean
) {
  ctx.save();
  ctx.clearRect(0, 0, width, height);

  if (rotate180) {
    ctx.translate(width, height);
    ctx.rotate(Math.PI);
  }

  // Obsidian studio court backdrop
  const bg = ctx.createLinearGradient(0, 0, width, height);
  bg.addColorStop(0, '#111623');
  bg.addColorStop(0.6, '#07090e');
  bg.addColorStop(1, '#0c101a');
  ctx.fillStyle = bg;
  ctx.fillRect(0, 0, width, height);

  const rimX = width * rimAnchorX;
  const rimY = height * 0.33;

  // Ambient hoop glow
  const glow = ctx.createRadialGradient(rimX, rimY, 8, rimX, rimY, width * 0.28);
  glow.addColorStop(0, 'rgba(255, 138, 43, 0.22)');
  glow.addColorStop(1, 'rgba(255, 138, 43, 0)');
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, width, height);

  // Backboard
  const bbW = width * 0.22;
  const bbH = height * 0.24;
  ctx.strokeStyle = 'rgba(255,255,255,0.28)';
  ctx.fillStyle = 'rgba(255,255,255,0.035)';
  ctx.lineWidth = 2;
  ctx.fillRect(rimX - bbW / 2, rimY - bbH * 0.85, bbW, bbH);
  ctx.strokeRect(rimX - bbW / 2, rimY - bbH * 0.85, bbW, bbH);

  // Inner shooter square
  const sqW = bbW * 0.38;
  const sqH = bbH * 0.42;
  ctx.strokeStyle = 'rgba(255,255,255,0.34)';
  ctx.strokeRect(rimX - sqW / 2, rimY - sqH * 0.9, sqW, sqH);

  // Rim ring
  ctx.beginPath();
  ctx.ellipse(rimX, rimY, width * 0.04, height * 0.018, 0, 0, Math.PI * 2);
  ctx.strokeStyle = '#FF8A2B';
  ctx.lineWidth = 3.5;
  ctx.stroke();

  // Net mesh
  ctx.strokeStyle = 'rgba(255,255,255,0.34)';
  ctx.lineWidth = 1.2;
  for (let i = -2; i <= 2; i += 1) {
    ctx.beginPath();
    ctx.moveTo(rimX + i * (width * 0.015), rimY + 2);
    ctx.lineTo(rimX + i * (width * 0.01), rimY + height * 0.11);
    ctx.stroke();
  }

  // Court 3PT arc
  ctx.beginPath();
  ctx.strokeStyle = 'rgba(255,255,255,0.1)';
  ctx.lineWidth = 2;
  ctx.moveTo(width * 0.12, height);
  ctx.quadraticCurveTo(width * 0.5, height * 0.62, width * 0.88, height);
  ctx.stroke();

  // Shot trajectory arc
  ctx.beginPath();
  ctx.setLineDash([6, 6]);
  ctx.strokeStyle = 'rgba(255,138,43,0.38)';
  ctx.lineWidth = 2;
  ctx.moveTo(width * 0.25, height * 0.74);
  ctx.quadraticCurveTo(width * 0.38, height * 0.14, rimX, rimY);
  ctx.stroke();
  ctx.setLineDash([]);

  // Animated basketball
  const t = Math.min(1, Math.max(0, progress));
  const ballX = width * 0.25 + t * (rimX - width * 0.25 + width * 0.02);
  const ballY =
    height * 0.74 -
    Math.sin(Math.min(1, t * 1.15) * Math.PI) * (height * 0.48) +
    (t > 0.72 ? (t - 0.72) * (height * 0.62) : 0);

  ctx.beginPath();
  ctx.arc(ballX, ballY, Math.max(8, width * 0.019), 0, Math.PI * 2);
  ctx.fillStyle = '#FF8A2B';
  ctx.fill();
  ctx.strokeStyle = '#FFF3E0';
  ctx.lineWidth = 1.6;
  ctx.stroke();

  ctx.restore();
}

export const VideoCanvasPlayer: React.FC<VideoCanvasPlayerProps> = ({
  client,
  sourcePath = 'mock://court_game.mp4',
  title,
  durationSec,
  initialTimeSec = 0,
  rotate180 = false,
  onToggleRotate180,
  defaultShowVerticalSafeFrame = false,
  rimAnchorX = 0.5,
  detectionBoxes = [],
  defaultShowDetections = true,
  rimMarkMode = false,
  rimBoxes = [],
  onRimBoxesChange,
  candidateFrameCount = 16,
  compact = false,
  onTimeUpdate,
}) => {
  const { t } = useI18n();
  const reactId = useId();
  const streamId = useMemo(
    () => `canvas_stream_${reactId.replace(/[^a-zA-Z0-9_-]/g, '')}`,
    [reactId]
  );

  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const stageRef = useRef<HTMLDivElement | null>(null);
  const audioClockRef = useRef<AudioSyncClock | null>(null);

  const [playing, setPlaying] = useState(!rimMarkMode);
  const [rate, setRate] = useState<0.5 | 1 | 1.5 | 2>(1);
  const [muted, setMuted] = useState(false);
  const [currentTime, setCurrentTime] = useState(initialTimeSec);
  const [showSafeFrame, setShowSafeFrame] = useState(defaultShowVerticalSafeFrame);
  const [showDetections, setShowDetections] = useState(defaultShowDetections);
  const [markingEnabled, setMarkingEnabled] = useState(rimMarkMode);
  const [hwAccelActive, setHwAccelActive] = useState(false);

  const [candidates, setCandidates] = useState<ExtractedFrame[]>([]);
  const [candidateIdx, setCandidateIdx] = useState(0);
  const [dragOrigin, setDragOrigin] = useState<{ x: number; y: number } | null>(
    null
  );
  const [draftBox, setDraftBox] = useState<RimBox | null>(null);

  const safeDuration = Math.max(0.5, durationSec);
  const progressPct = Math.min(100, Math.max(0, (currentTime / safeDuration) * 100));
  const rimQuality = computeRimMarkQuality(rimBoxes.length);

  useEffect(() => {
    setShowSafeFrame(defaultShowVerticalSafeFrame);
  }, [defaultShowVerticalSafeFrame]);

  useEffect(() => {
    setMarkingEnabled(rimMarkMode);
    if (rimMarkMode) {
      setPlaying(false);
    }
  }, [rimMarkMode]);

  // Paint a decoded FFmpeg frame (JPEG/WebP/RGBA) or procedural court fallback
  const paintFramePayload = useCallback(
    (payload: {
      width: number;
      height: number;
      format: 'jpeg' | 'webp' | 'rgba';
      dataBase64: string;
      timestampSec: number;
    }) => {
      const canvas = canvasRef.current;
      if (!canvas) return;
      const ctx = canvas.getContext('2d');
      if (!ctx) return;

      if (!payload.dataBase64) {
        drawProceduralCourtFrame(
          ctx,
          canvas.width,
          canvas.height,
          (payload.timestampSec % safeDuration) / safeDuration,
          rimAnchorX,
          rotate180
        );
        return;
      }

      if (payload.format === 'rgba') {
        try {
          const binary = window.atob(payload.dataBase64);
          const bytes = new Uint8ClampedArray(binary.length);
          for (let i = 0; i < binary.length; i += 1) {
            bytes[i] = binary.charCodeAt(i);
          }
          const imgData = new ImageData(bytes, payload.width, payload.height);
          canvas.width = payload.width;
          canvas.height = payload.height;
          ctx.putImageData(imgData, 0, 0);
        } catch {
          drawProceduralCourtFrame(
            ctx,
            canvas.width,
            canvas.height,
            progressPct / 100,
            rimAnchorX,
            rotate180
          );
        }
        return;
      }

      const mime = payload.format === 'webp' ? 'image/webp' : 'image/jpeg';
      const img = new Image();
      img.onload = () => {
        ctx.save();
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        if (rotate180) {
          ctx.translate(canvas.width, canvas.height);
          ctx.rotate(Math.PI);
        }
        ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
        ctx.restore();
      };
      img.src = `data:${mime};base64,${payload.dataBase64}`;
    },
    [progressPct, rimAnchorX, rotate180, safeDuration]
  );

  // Load 16 candidate frames when entering manual rim marking mode
  useEffect(() => {
    if (!markingEnabled) return;
    let active = true;
    void client
      .extractCandidateFrames(sourcePath, candidateFrameCount, 640, 'jpeg')
      .then((frames) => {
        if (!active) return;
        setCandidates(frames);
        setCandidateIdx(0);
        if (frames[0]) {
          paintFramePayload(frames[0]);
        }
      })
      .catch(() => {
        // Fallback silently when source path is synthetic
      });
    return () => {
      active = false;
    };
  }, [candidateFrameCount, client, markingEnabled, paintFramePayload, sourcePath]);

  // Repaint selected candidate frame in rim marking mode
  useEffect(() => {
    if (!markingEnabled) return;
    const frame = candidates[candidateIdx];
    if (frame) {
      setCurrentTime(frame.timestampSec);
      paintFramePayload(frame);
    } else {
      paintFramePayload({
        width: 640,
        height: 360,
        format: 'jpeg',
        dataBase64: '',
        timestampSec: (candidateIdx / Math.max(1, candidateFrameCount)) * safeDuration,
      });
    }
  }, [candidateFrameCount, candidateIdx, candidates, markingEnabled, paintFramePayload, safeDuration]);

  // Manage audio sync clock
  useEffect(() => {
    const clock = new AudioSyncClock();
    audioClockRef.current = clock;

    if (!markingEnabled) {
      void client
        .extractAudioClip(sourcePath, initialTimeSec, Math.min(safeDuration, 30))
        .then((clip) => {
          if (clip.dataBase64) {
            void clock.loadBase64Wav(clip.dataBase64).then((loaded) => {
              if (loaded && playing) {
                clock.play(0, rate);
              }
            });
          }
        })
        .catch(() => {
          // Smooth degrade when source has no audio or in mock mode
        });
    }

    return () => {
      clock.dispose();
      audioClockRef.current = null;
    };
    // Intentionally tied to source / duration lifecycle
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [client, sourcePath, initialTimeSec, safeDuration, markingEnabled]);

  // Start FFmpeg / Mock frame stream and guarantee cancel on unmount or source switch
  useEffect(() => {
    if (markingEnabled) {
      void client.cancelVideoStream(streamId);
      return;
    }

    let cancelled = false;
    void client
      .startVideoStream(
        {
          streamId,
          path: sourcePath,
          startSec: initialTimeSec,
          durationSec: safeDuration,
          fps: 24,
          playbackRate: rate,
          maxWidth: 640,
          format: 'jpeg',
          rotate180,
        },
        (payload: StreamFramePayload) => {
          if (cancelled) return;
          setHwAccelActive(payload.usedHwaccel);
          if (!payload.eof) {
            setCurrentTime(payload.timestampSec);
            paintFramePayload(payload);
            const pct =
              safeDuration > 0
                ? Math.min(100, (payload.timestampSec / safeDuration) * 100)
                : 0;
            onTimeUpdate?.(payload.timestampSec, pct);
          }
        }
      )
      .catch(() => {
        // Fallback procedural paint
        paintFramePayload({
          width: 640,
          height: 360,
          format: 'jpeg',
          dataBase64: '',
          timestampSec: initialTimeSec,
        });
      });

    return () => {
      cancelled = true;
      void client.cancelVideoStream(streamId);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [client, sourcePath, streamId, markingEnabled]);

  // Repaint immediately when rotate180 or rimAnchorX toggles while paused
  useEffect(() => {
    paintFramePayload({
      width: 640,
      height: 360,
      format: 'jpeg',
      dataBase64: candidates[candidateIdx]?.dataBase64 ?? '',
      timestampSec: currentTime,
    });
  }, [candidateIdx, candidates, currentTime, paintFramePayload, rimAnchorX, rotate180]);

  const togglePlay = () => {
    if (playing) {
      setPlaying(false);
      void client.pauseVideoStream(streamId);
      audioClockRef.current?.pause();
    } else {
      setPlaying(true);
      void client.resumeVideoStream(streamId);
      audioClockRef.current?.play(currentTime, rate);
    }
  };

  const cycleRate = () => {
    const nextRate: 0.5 | 1 | 1.5 | 2 =
      rate === 0.5 ? 1 : rate === 1 ? 1.5 : rate === 1.5 ? 2 : 0.5;
    setRate(nextRate);
    void client.setVideoStreamRate(streamId, nextRate);
    audioClockRef.current?.setRate(nextRate);
  };

  const toggleMute = () => {
    const next = !muted;
    setMuted(next);
    audioClockRef.current?.setMuted(next);
  };

  const seekTo = async (nextSec: number) => {
    const clamped = Math.min(safeDuration, Math.max(0, nextSec));
    setCurrentTime(clamped);
    onTimeUpdate?.(clamped, (clamped / safeDuration) * 100);
    if (playing) {
      audioClockRef.current?.play(clamped, rate);
    }
    try {
      const frame = await client.extractFrame(sourcePath, clamped, 640, 'jpeg');
      paintFramePayload(frame);
    } catch {
      paintFramePayload({
        width: 640,
        height: 360,
        format: 'jpeg',
        dataBase64: '',
        timestampSec: clamped,
      });
    }
  };

  // Manual RimMarkBox drag handlers
  const getRelativePoint = (e: React.PointerEvent<HTMLDivElement>) => {
    const rect = stageRef.current?.getBoundingClientRect();
    if (!rect || rect.width === 0 || rect.height === 0) {
      return { x: 0.44, y: 0.24 };
    }
    return {
      x: Math.min(1, Math.max(0, (e.clientX - rect.left) / rect.width)),
      y: Math.min(1, Math.max(0, (e.clientY - rect.top) / rect.height)),
    };
  };

  const commitRimBox = (box: RimBox) => {
    if (!onRimBoxesChange) return;
    const filtered = rimBoxes.filter((b) => b.frameIndex !== box.frameIndex);
    onRimBoxesChange([...filtered, box]);
  };

  const handleStagePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!markingEnabled) return;
    const pt = getRelativePoint(e);
    setDragOrigin(pt);
    setDraftBox({
      x: pt.x,
      y: pt.y,
      width: 0.02,
      height: 0.02,
      frameIndex: candidateIdx,
    });
  };

  const handleStagePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!markingEnabled || !dragOrigin) return;
    const pt = getRelativePoint(e);
    setDraftBox({
      x: Math.min(dragOrigin.x, pt.x),
      y: Math.min(dragOrigin.y, pt.y),
      width: Math.max(0.05, Math.abs(pt.x - dragOrigin.x)),
      height: Math.max(0.05, Math.abs(pt.y - dragOrigin.y)),
      frameIndex: candidateIdx,
    });
  };

  const handleStagePointerUp = () => {
    if (!markingEnabled) return;
    if (draftBox && draftBox.width >= 0.04 && draftBox.height >= 0.04) {
      commitRimBox(draftBox);
    }
    setDragOrigin(null);
    setDraftBox(null);
  };

  const quickMarkFrame = () => {
    commitRimBox({
      x: Math.max(0.05, Math.min(0.82, rimAnchorX - 0.07)),
      y: 0.24,
      width: 0.14,
      height: 0.13,
      frameIndex: candidateIdx,
    });
    if (candidateIdx + 1 < candidateFrameCount) {
      setCandidateIdx((prev) => prev + 1);
    }
  };

  const activeRimBox =
    draftBox ?? rimBoxes.find((b) => b.frameIndex === candidateIdx) ?? null;

  // 9:16 safe-frame horizontal bounds inside 16:9 canvas
  const safeWidthPct = ((9 / 16) / (16 / 9)) * 100; // 31.64%
  const safeLeftPct = Math.max(
    0,
    Math.min(100 - safeWidthPct, rimAnchorX * 100 - safeWidthPct / 2)
  );

  return (
    <div
      data-testid="video-canvas-player"
      style={{ display: 'grid', gap: compact ? 0 : 12, height: compact ? '100%' : 'auto' }}
    >
      {/* Canvas Stage + Interactive Overlays */}
      <div
        ref={stageRef}
        className={`court-stage ${compact ? 'vertical-full' : ''}`}
        data-testid="video-canvas-stage"
        style={{ cursor: markingEnabled ? 'crosshair' : 'pointer' }}
        onPointerDown={handleStagePointerDown}
        onPointerMove={handleStagePointerMove}
        onPointerUp={handleStagePointerUp}
        onClick={() => {
          if (!markingEnabled) togglePlay();
        }}
      >
        <canvas
          ref={canvasRef}
          width={640}
          height={360}
          data-testid="video-canvas"
          style={{
            width: '100%',
            height: '100%',
            display: 'block',
            objectFit: compact ? 'cover' : 'contain',
          }}
        />

        {/* 9:16 Rim-Anchor Safe Frame Overlay */}
        {showSafeFrame && (
          <div
            data-testid="safe-frame-9x16"
            style={{ position: 'absolute', inset: 0, pointerEvents: 'none' }}
          >
            <div
              style={{
                position: 'absolute',
                top: 0,
                bottom: 0,
                left: 0,
                width: `${safeLeftPct}%`,
                background: 'rgba(4, 5, 8, 0.56)',
              }}
            />
            <div
              style={{
                position: 'absolute',
                top: 0,
                bottom: 0,
                right: 0,
                width: `${Math.max(0, 100 - safeLeftPct - safeWidthPct)}%`,
                background: 'rgba(4, 5, 8, 0.56)',
              }}
            />
            <div
              style={{
                position: 'absolute',
                top: 0,
                bottom: 0,
                left: `${safeLeftPct}%`,
                width: `${safeWidthPct}%`,
                borderLeft: '2px dashed rgba(255,255,255,0.72)',
                borderRight: '2px dashed rgba(255,255,255,0.72)',
              }}
            >
              <span
                className="badge mono"
                style={{
                  position: 'absolute',
                  top: 8,
                  left: '50%',
                  transform: 'translateX(-50%)',
                  background: 'rgba(6, 7, 10, 0.8)',
                }}
              >
                9:16
              </span>
            </div>
          </div>
        )}

        {/* macOS LiveDetectionCanvas Rule: ONLY Rim + confidence & Player + confidence render text micro-labels; ball renders pure geometry */}
        {showDetections && detectionBoxes.length > 0 && (
          <div
            data-testid="detection-overlay"
            style={{ position: 'absolute', inset: 0, pointerEvents: 'none' }}
          >
            {detectionBoxes.map((box) => {
              const color =
                box.kind === 'rim'
                  ? '#30D159'
                  : box.kind === 'player'
                    ? '#389CFF'
                    : '#FA8C17';
              const showMicroLabel = box.kind === 'rim' || box.kind === 'player';
              return (
                <div
                  key={box.id}
                  style={{
                    position: 'absolute',
                    left: `${box.x * 100}%`,
                    top: `${box.y * 100}%`,
                    width: `${box.width * 100}%`,
                    height: `${box.height * 100}%`,
                    border: `1.8px solid ${color}`,
                    borderRadius: 6,
                    background: `${color}12`,
                  }}
                >
                  {showMicroLabel && (
                    <span
                      className="mono"
                      style={{
                        position: 'absolute',
                        top: -21,
                        left: 0,
                        display: 'inline-flex',
                        alignItems: 'center',
                        gap: 4,
                        fontSize: 9.5,
                        fontWeight: 600,
                        padding: '2px 6px',
                        borderRadius: 4.5,
                        background: 'rgba(0, 0, 0, 0.66)',
                        border: `0.8px solid ${color}99`,
                        color: 'rgba(255,255,255,0.95)',
                        whiteSpace: 'nowrap',
                      }}
                    >
                      <span
                        style={{
                          width: 4,
                          height: 4,
                          borderRadius: 99,
                          background: color,
                        }}
                      />
                      {box.label} {Math.round(box.confidence * 100)}%
                    </span>
                  )}
                </div>
              );
            })}
          </div>
        )}

        {/* Manual Drag-to-Box RimMarkBox */}
        {markingEnabled && activeRimBox && (
          <div
            data-testid="rim-mark-box"
            className="rim-box-overlay"
            style={{
              left: `${activeRimBox.x * 100}%`,
              top: `${activeRimBox.y * 100}%`,
              width: `${activeRimBox.width * 100}%`,
              height: `${activeRimBox.height * 100}%`,
            }}
          />
        )}

        {/* Top HUD Badge */}
        {!compact && (
          <div
            style={{
              position: 'absolute',
              top: 10,
              left: 12,
              right: 12,
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              pointerEvents: 'none',
            }}
          >
            <div style={{ display: 'flex', gap: 6, alignItems: 'center' }}>
              <span className="badge badge-amber">
                {hwAccelActive ? 'HW Decode' : client.mode === 'mock' ? 'Canvas Preview' : 'CPU Decode'}
              </span>
              {rotate180 && <span className="badge badge-emerald mono">180°</span>}
              {title && <span className="badge">{title}</span>}
            </div>
            <span className="badge mono">
              {currentTime.toFixed(1)}s / {safeDuration.toFixed(1)}s
            </span>
          </div>
        )}

        {!playing && !markingEnabled && (
          <div
            style={{
              position: 'absolute',
              inset: 0,
              display: 'grid',
              placeItems: 'center',
              background: 'rgba(5, 6, 8, 0.28)',
              pointerEvents: 'none',
            }}
          >
            <div
              style={{
                width: 52,
                height: 52,
                borderRadius: 999,
                display: 'grid',
                placeItems: 'center',
                background: 'rgba(255,255,255,0.92)',
                color: '#06070a',
              }}
            >
              <Play size={22} fill="#06070a" />
            </div>
          </div>
        )}
      </div>

      {/* Transport & Overlay Controls */}
      {!compact && (
        <div
          className="glass-card"
          style={{
            padding: '10px 14px',
            display: 'flex',
            alignItems: 'center',
            gap: 8,
            flexWrap: 'wrap',
          }}
        >
          <button
            type="button"
            className="pill-secondary"
            style={{ padding: '6px 10px' }}
            aria-label={t('library.tips_play')}
            onClick={togglePlay}
          >
            {playing ? <Pause size={14} /> : <Play size={14} />}
          </button>
          <button
            type="button"
            className="pill-secondary"
            style={{ padding: '6px 10px' }}
            aria-label={t('library.seek_back')}
            onClick={() => void seekTo(currentTime - 2)}
          >
            <Rewind size={14} />
          </button>
          <input
            type="range"
            min={0}
            max={safeDuration}
            step={0.1}
            value={currentTime}
            onChange={(e) => void seekTo(Number(e.target.value))}
            aria-label="Video Timeline"
            style={{ flex: 1, minWidth: 120, accentColor: '#ffffff' }}
          />
          <button
            type="button"
            className="pill-secondary"
            style={{ padding: '6px 10px' }}
            aria-label={t('library.seek_forward')}
            onClick={() => void seekTo(currentTime + 2)}
          >
            <FastForward size={14} />
          </button>
          <button
            type="button"
            className="pill-secondary mono"
            style={{ padding: '6px 10px', minWidth: 46 }}
            onClick={cycleRate}
            data-testid="canvas-rate-btn"
          >
            {rate}×
          </button>
          <button
            type="button"
            className="pill-secondary"
            style={{ padding: '6px 10px' }}
            aria-label={t('library.playback_volume')}
            onClick={toggleMute}
          >
            {muted ? <VolumeX size={14} /> : <Volume2 size={14} />}
          </button>

          {onToggleRotate180 && (
            <button
              type="button"
              className={rotate180 ? 'pill-emerald' : 'pill-secondary'}
              style={{ padding: '6px 10px', fontSize: 12 }}
              data-testid="canvas-rotate-btn"
              onClick={onToggleRotate180}
            >
              <RotateCw size={13} />
              180°
            </button>
          )}
          <button
            type="button"
            className={showSafeFrame ? 'pill-emerald' : 'pill-secondary'}
            style={{ padding: '6px 10px', fontSize: 12 }}
            data-testid="canvas-safe-frame-btn"
            onClick={() => setShowSafeFrame((v) => !v)}
          >
            <Frame size={13} />
            9:16
          </button>
          <button
            type="button"
            className={showDetections ? 'pill-emerald' : 'pill-secondary'}
            style={{ padding: '6px 10px', fontSize: 12 }}
            data-testid="canvas-detections-btn"
            onClick={() => setShowDetections((v) => !v)}
          >
            <Eye size={13} />
            AI
          </button>
          {onRimBoxesChange && (
            <button
              type="button"
              className={markingEnabled ? 'pill-emerald' : 'pill-secondary'}
              style={{ padding: '6px 10px', fontSize: 12 }}
              data-testid="canvas-rim-mode-btn"
              onClick={() => setMarkingEnabled((v) => !v)}
            >
              <Crosshair size={13} />
              {t('import.step_rim')}
            </button>
          )}
        </div>
      )}

      {/* Manual RimMarkBox 3 / 8 / 12 Quality Milestone Bar + 16 Candidate Frames */}
      {markingEnabled && onRimBoxesChange && (
        <div
          className="glass-card"
          data-testid="rim-quality-panel"
          style={{ padding: 14, display: 'grid', gap: 12 }}
        >
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: 8,
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <Crosshair size={15} color="#FF8A2B" />
              <strong style={{ fontSize: 13 }}>
                {t('import.rim_title')} ({candidateIdx + 1}/{candidateFrameCount})
              </strong>
              <span
                data-testid="rim-quality-badge"
                className={`badge ${
                  rimQuality.tier === 'perfect'
                    ? 'badge-emerald'
                    : rimQuality.tier === 'none'
                      ? ''
                      : 'badge-amber'
                }`}
              >
                {rimQuality.count}/12 · {t(rimQuality.labelKey)}
              </span>
            </div>

            <div style={{ display: 'flex', gap: 6 }}>
              <button
                type="button"
                className="pill-secondary"
                data-testid="rim-quick-mark-btn"
                style={{ padding: '5px 10px', fontSize: 12 }}
                onClick={quickMarkFrame}
              >
                <Crosshair size={13} />
                {t('import.rim_confirm')}
              </button>
              <button
                type="button"
                className="pill-secondary"
                style={{ padding: '5px 10px', fontSize: 12 }}
                disabled={!activeRimBox}
                onClick={() =>
                  onRimBoxesChange(
                    rimBoxes.filter((b) => b.frameIndex !== candidateIdx)
                  )
                }
              >
                <RotateCcw size={13} />
                {t('import.rim_discard')}
              </button>
              <button
                type="button"
                className="pill-secondary"
                style={{ padding: '5px 10px', fontSize: 12 }}
                disabled={rimBoxes.length === 0}
                onClick={() => onRimBoxesChange([])}
              >
                <Trash2 size={13} />
                {t('import.rim_mark_clear')}
              </button>
            </div>
          </div>

          {/* 3 / 8 / 12 Quality Progress Bar */}
          <div data-testid="rim-quality-bar" style={{ display: 'grid', gap: 6 }}>
            <div
              style={{
                position: 'relative',
                height: 8,
                borderRadius: 999,
                background: 'rgba(255,255,255,0.08)',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  width: `${rimQuality.progressPct}%`,
                  height: '100%',
                  background:
                    rimQuality.tier === 'perfect'
                      ? '#34D399'
                      : rimQuality.tier === 'none'
                        ? 'rgba(255,255,255,0.45)'
                        : 'linear-gradient(90deg, #FF8A2B 0%, #FFFFFF 100%)',
                  transition: 'width 180ms ease',
                }}
              />
            </div>
            <div
              className="mono"
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                fontSize: 11,
                color: 'var(--text-muted)',
              }}
            >
              <span>0</span>
              <span style={{ color: rimQuality.count >= 3 ? '#34D399' : undefined }}>
                3 · {t('import.rim_tier_usable')}
              </span>
              <span style={{ color: rimQuality.count >= 8 ? '#34D399' : undefined }}>
                8 · {t('import.rim_tier_excellent')}
              </span>
              <span style={{ color: rimQuality.count >= 12 ? '#34D399' : undefined }}>
                12 · {t('import.rim_tier_perfect')}
              </span>
            </div>
          </div>

          {/* 16 Candidate Frame Selector Strip */}
          <div
            style={{
              display: 'flex',
              gap: 6,
              overflowX: 'auto',
              paddingBottom: 2,
            }}
          >
            {Array.from({ length: candidateFrameCount }, (_, idx) => {
              const marked = rimBoxes.some((b) => b.frameIndex === idx);
              const active = idx === candidateIdx;
              const ts = candidates[idx]?.timestampSec ?? idx * 7.5;
              return (
                <button
                  key={idx}
                  type="button"
                  className="pill-secondary mono"
                  style={{
                    padding: '4px 9px',
                    fontSize: 11,
                    borderColor: active
                      ? 'rgba(255,255,255,0.55)'
                      : marked
                        ? 'rgba(52,211,153,0.45)'
                        : undefined,
                    background: active ? 'rgba(255,255,255,0.16)' : undefined,
                  }}
                  onClick={() => setCandidateIdx(idx)}
                >
                  #{idx + 1} · {ts.toFixed(0)}s{marked ? ' ✓' : ''}
                </button>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
};
