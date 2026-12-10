// What Shua has learned about its owner, kept across every conversation: one fact per line in ~/.shuacrew/memory.md
// (0600, this Mac only). Shua adds to it on its own (remember) when it learns something lasting, and forgets on request.

import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { homedir } from "node:os";

export const MEMORY_FILE = join(process.env.SHUACREW_HOME ?? join(homedir(), ".shuacrew"), "memory.md");
const LIMIT = 200;

export function memories(file = MEMORY_FILE): string[] {
  try {
    return readFileSync(file, "utf8").split("\n").map((l) => l.replace(/^\s*[-*]\s*/, "").trim()).filter((l) => l && !l.startsWith("#"));
  } catch { return []; }
}

function save(list: string[], file: string) {
  if (!existsSync(dirname(file))) mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
  writeFileSync(file, `# What Shua knows about you\n\n${list.map((l) => `- ${l}`).join("\n")}\n`, { mode: 0o600 });
  chmodSync(file, 0o600);
}

const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9 ]/g, "").replace(/\s+/g, " ").trim();

/** Add a fact; `replaces` (a few words of an older fact) swaps that one out. Duplicates are skipped. */
export function remember(fact: string, replaces?: string, file = MEMORY_FILE): string {
  const clean = fact.replace(/\s+/g, " ").trim().slice(0, 300);
  if (!clean) return "Nothing to remember.";
  let list = memories(file);
  if (replaces?.trim()) {
    const r = norm(replaces);
    list = list.filter((l) => !norm(l).includes(r));
  }
  if (list.some((l) => norm(l) === norm(clean))) return "Already known.";
  list.push(clean);
  if (list.length > LIMIT) list = list.slice(list.length - LIMIT);
  save(list, file);
  return `Remembered: ${clean}`;
}

/** Forget every fact containing these words. */
export function forget(about: string, file = MEMORY_FILE): string {
  const r = norm(about);
  if (!r) return "Nothing to forget.";
  const list = memories(file);
  const kept = list.filter((l) => !norm(l).includes(r));
  if (kept.length === list.length) return "Nothing like that was remembered.";
  save(kept, file);
  return `Forgot ${list.length - kept.length} thing${list.length - kept.length === 1 ? "" : "s"}.`;
}
