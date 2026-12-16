// Steps that run as they are written (owner, 2026-12-16: "build all three", after Freefall's "each command runs the
// moment its line is written").
//
// The model writes a `do` batch as one tool call. Without this, nothing moves until the whole call is written and
// checked. Here the tool's input is read while it streams in (`input_json_delta`): each step object that closes is
// handed to the Mac at once, one after another, so the first click lands while the model is still writing the rest.
// Only steps the policy lets run on their own are streamed; the first step that would need the owner's yes (or is
// refused) ends the streaming, and the normal path (permission check, then the tool's own handler) does the rest.

export type Step = Record<string, unknown>;

/** Reads `{"steps":[{…},{…}…` as it arrives and hands back each step object the moment it is complete. */
export class StepScanner {
  private buf = "";
  private i = 0;
  private stack: string[] = [];
  private inString = false;
  private escaped = false;
  private stringStart = -1;
  private lastString = "";
  private key = "";
  private inSteps = false;
  private objectStart = -1;

  feed(chunk: string): Step[] {
    this.buf += chunk;
    const out: Step[] = [];
    for (; this.i < this.buf.length; this.i++) {
      const c = this.buf[this.i];
      if (this.inString) {
        if (this.escaped) this.escaped = false;
        else if (c === "\\") this.escaped = true;
        else if (c === '"') {
          this.inString = false;
          if (this.stack.length === 1) this.lastString = this.buf.slice(this.stringStart + 1, this.i);
        }
        continue;
      }
      if (c === '"') { this.inString = true; this.stringStart = this.i; continue; }
      if (c === ":" && this.stack.length === 1) { this.key = this.lastString; continue; }
      if (c === "{" || c === "[") {
        if (c === "[" && this.stack.length === 1) this.inSteps = this.key === "steps";
        if (c === "{" && this.stack.length === 2 && this.inSteps) this.objectStart = this.i;
        this.stack.push(c);
        continue;
      }
      if (c === "}" || c === "]") {
        this.stack.pop();
        if (c === "}" && this.stack.length === 2 && this.inSteps && this.objectStart >= 0) {
          try {
            const step = JSON.parse(this.buf.slice(this.objectStart, this.i + 1));
            if (step && typeof step === "object" && !Array.isArray(step)) out.push(step as Step);
          } catch { /* not a whole object after all: the normal path runs it */ }
          this.objectStart = -1;
        }
        if (c === "]" && this.stack.length === 1) this.inSteps = false;
      }
    }
    return out;
  }
}

const KEYS = ["do", "id", "label", "x", "y", "double", "right", "text", "keys", "direction", "amount", "target", "ms", "for", "expect", "expect_ms"];

/** One step as a fixed string, so the streamed copy and the checked copy the handler gets can be compared. */
export function canonical(step: Step | undefined): string {
  if (!step) return "";
  return JSON.stringify(KEYS.map((k) => (step[k] === undefined || step[k] === null ? null : step[k])));
}

export type RunResult = { ok: boolean; message: string };
/** Runs steps on the Mac. `first`: the first call of this batch (the Mac clears an old stop then, not later). */
export type Runner = (steps: Step[], first: boolean) => Promise<RunResult>;

/**
 * The step lines from one `do` reply, renumbered to sit after `offset` earlier steps. The Mac's reply is a header line
 * ("All steps ran in 0.4 s.") and then "1. click “Compose”: …" lines.
 */
export function stepLines(message: string, offset: number): string[] {
  return message.split("\n").slice(1).filter((l) => l.trim()).map((l) => l
    .replace(/^(\d+)\./, (_, n) => `${Number(n) + offset}.`)
    .replace(/^Step (\d+)\+/, (_, n) => `Step ${Number(n) + offset}+`)
    .replace(/^Stopped here: steps (\d+)-(\d+)/, (_, a, b) => `Stopped here: steps ${Number(a) + offset}-${Number(b) + offset}`));
}

/** One `do` call being written: the steps seen so far, and the ones already handed to the Mac. */
export class StreamedBatch {
  readonly seen: Step[] = [];
  /** Steps that have been run (or tried) on the Mac, in order. */
  ran = 0;
  ok = true;
  lines: string[] = [];
  readonly started = Date.now();
  /** When each step was handed over, ms after the tool call began. */
  readonly sentAt: number[] = [];
  writtenAt?: number;
  private open = true;
  private cancelled = false;
  private chain: Promise<void> = Promise.resolve();
  claimed = false;

  private run: Runner;
  private allowed: (step: Step) => boolean;
  constructor(run: Runner, allowed: (step: Step) => boolean) { this.run = run; this.allowed = allowed; }

  /** A step finished streaming in: run it now if it may run on its own and nothing before it went wrong. */
  add(step: Step) {
    this.seen.push(step);
    if (!this.open) return;
    if (!this.allowed(step)) { this.open = false; return; }
    const index = this.seen.length - 1;
    this.sentAt.push(Date.now() - this.started);
    this.chain = this.chain.then(async () => {
      if (!this.ok || this.cancelled) return;
      try {
        const r = await this.run([step], index === 0);
        this.ran = index + 1;
        this.lines.push(...stepLines(r.message, index));
        if (!r.ok) { this.ok = false; this.open = false; }
      } catch (e) {
        this.ran = index + 1;
        this.lines.push(`${index + 1}. ${String(step.do ?? "step")}: failed, ${e instanceof Error ? e.message : String(e)}`);
        this.ok = false; this.open = false;
      }
    });
  }

  /** The whole call has been written. */
  written() { this.writtenAt ??= Date.now() - this.started; this.open = false; }

  cancel() { this.cancelled = true; this.open = false; this.ok = false; }

  /** Wait for every handed-over step to finish. */
  settled(): Promise<void> { return this.chain; }

  /** True when this stream is the batch the handler was given (the same steps, in order, as far as both go). */
  matches(steps: Step[]): boolean {
    if (!this.seen.length || this.seen.length > steps.length) return false;
    return this.seen.every((s, i) => canonical(s) === canonical(steps[i]));
  }
}

/** The batches being written right now, oldest first; the `do` handler claims its own. */
export class StreamBook {
  private list: StreamedBatch[] = [];
  add(b: StreamedBatch) { this.list.push(b); if (this.list.length > 8) this.list.shift(); }
  claim(steps: Step[]): StreamedBatch | undefined {
    const at = this.list.findIndex((b) => !b.claimed && b.matches(steps));
    if (at < 0) return undefined;
    const b = this.list[at];
    b.claimed = true;
    this.list.splice(0, at + 1); // older ones were never run (refused at the gate): drop them
    return b;
  }
  cancelAll() { for (const b of this.list) b.cancel(); this.list = []; }
}
