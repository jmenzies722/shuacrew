import { copyFileSync, existsSync, mkdirSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";

/**
 * Moves a conversation's transcript from one Claude login to another, so the next login can resume it with everything
 * said so far. Transcripts live at <config>/projects/<folder>/<session>.jsonl; the same relative path is used in the
 * new login. Returns true when the new login has it.
 */
export function carrySession(fromDir: string, toDir: string, session: string): boolean {
  if (!session || !/^[\w-]+$/.test(session)) return false;
  const projects = join(fromDir, "projects");
  let folders: string[] = [];
  try { folders = readdirSync(projects); } catch { return false; }
  for (const folder of folders) {
    const src = join(projects, folder, `${session}.jsonl`);
    if (!existsSync(src)) continue;
    const dst = join(toDir, "projects", folder, `${session}.jsonl`);
    try {
      mkdirSync(dirname(dst), { recursive: true, mode: 0o700 });
      copyFileSync(src, dst);
      return true;
    } catch { return false; }
  }
  return false;
}
