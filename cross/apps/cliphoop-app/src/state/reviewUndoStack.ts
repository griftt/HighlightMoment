import type { ClipVerdict } from '../bridge/types';

export type ReviewUndoEntry =
  | {
      kind: 'verdict';
      clipId: string;
      before: ClipVerdict;
      after: ClipVerdict;
    }
  | {
      kind: 'player';
      clipId: string;
      beforePlayerId: string | null;
      afterPlayerId: string | null;
    }
  | {
      kind: 'retrim';
      clipId: string;
      beforeLeadSec: number;
      beforeTrailSec: number;
      afterLeadSec: number;
      afterTrailSec: number;
    };

export class ReviewUndoStack {
  private undoStack: ReviewUndoEntry[] = [];
  private redoStack: ReviewUndoEntry[] = [];
  private readonly maxDepth: number;

  constructor(maxDepth = 50) {
    this.maxDepth = Math.max(1, maxDepth);
  }

  push(entry: ReviewUndoEntry): void {
    this.undoStack.push(entry);
    if (this.undoStack.length > this.maxDepth) {
      this.undoStack.shift();
    }
    this.redoStack = [];
  }

  undo(): ReviewUndoEntry | null {
    const entry = this.undoStack.pop() ?? null;
    if (entry) {
      this.redoStack.push(entry);
    }
    return entry;
  }

  redo(): ReviewUndoEntry | null {
    const entry = this.redoStack.pop() ?? null;
    if (entry) {
      this.undoStack.push(entry);
    }
    return entry;
  }

  get canUndo(): boolean {
    return this.undoStack.length > 0;
  }

  get canRedo(): boolean {
    return this.redoStack.length > 0;
  }

  get undoCount(): number {
    return this.undoStack.length;
  }

  get redoCount(): number {
    return this.redoStack.length;
  }

  clear(): void {
    this.undoStack = [];
    this.redoStack = [];
  }
}
