import { chmodSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

/**
 * Background tasks that survive a restart. Each task's state and its Claude session id are kept in
 * ~/.shuacrew/tasks.json (0600). A task that was running when the brain went away (the app quit, was updated, the
 * Mac restarted) comes back as "interrupted" and can be resumed from where its session stopped.
 */
export type Job = {
  id: string; title: string; kind: "code" | "general"; folder: string; started: number;
  state: "running" | "done" | "failed" | "interrupted"; result: string;
  /** The instructions it was started with, so it can be continued. */
  prompt?: string;
  /** Its Claude session, once known: resuming picks up the same conversation, files read and all. */
  session?: string;
  resumes?: number;
  /** Things it wanted to do that need the owner's yes (refused in the background, reported as left over). */
  left?: string[];
};

const KEEP = 30;

/** Read saved tasks. Anything still marked running belongs to a brain that is gone: it becomes interrupted. */
export function loadJobs(file: string): Job[] {
  if (!existsSync(file)) return [];
  try {
    const raw = JSON.parse(readFileSync(file, "utf8")) as Job[];
    if (!Array.isArray(raw)) return [];
    return raw.filter((j) => j && typeof j.id === "string" && typeof j.title === "string").slice(-KEEP)
      .map((j) => (j.state === "running" ? { ...j, state: "interrupted" as const, result: j.result || "Stopped part-way when Shua restarted." } : j));
  } catch { return []; }
}

export function saveJobs(file: string, jobs: Job[]) {
  try {
    mkdirSync(dirname(file), { recursive: true });
    const tmp = `${file}.tmp`;
    writeFileSync(tmp, JSON.stringify(jobs.slice(-KEEP).map((j) => ({ ...j, result: j.result.slice(0, 6000), prompt: j.prompt?.slice(0, 12000) })), null, 1), { mode: 0o600 });
    chmodSync(tmp, 0o600);
    renameSync(tmp, file);
  } catch { /* best effort: the task itself still runs */ }
}

/** Which task "resume it" means: the named one, else the newest that can be resumed. */
export function pickResumable(jobs: Job[], which?: string): Job | undefined {
  const open = jobs.filter((j) => j.state === "interrupted" || j.state === "failed");
  if (!which) return open.at(-1);
  const q = which.toLowerCase();
  return open.find((j) => j.id === which) ?? [...open].reverse().find((j) => j.title.toLowerCase().includes(q));
}

export function describe(j: Job, now = Date.now()): string {
  const mins = Math.round((now - j.started) / 60000);
  const state = j.state === "interrupted" ? "interrupted (can be resumed)" : j.state === "failed" ? "failed (can be resumed)" : j.state;
  return `${j.title} [${j.id}] (${j.kind}): ${state}, started ${mins} min ago${j.result ? `. Result: ${j.result.slice(0, 1200)}` : ""}`;
}
