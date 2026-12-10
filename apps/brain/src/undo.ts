import { copyFileSync, existsSync, mkdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join } from "node:path";

/** Where copies of files go before Shua changes them, so "undo that" can put them back (the app prunes after a day). */
export const UNDO_DIR = join(process.env.SHUACREW_HOME ?? join(homedir(), ".shuacrew"), "undo");

/**
 * Before Shua writes or edits `path`: copy what's there now. Returns the backup's path, null if the file is new, or
 * undefined if it shouldn't be tracked (a folder, or bigger than 20 MB).
 */
export function backupBeforeWrite(path: string, dir = UNDO_DIR): string | null | undefined {
  if (!path || !path.startsWith("/")) return undefined;
  if (!existsSync(path)) return null;
  try {
    const st = statSync(path);
    if (!st.isFile() || st.size > 20 * 1024 * 1024) return undefined;
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    const backup = join(dir, `${Date.now()}-${Math.random().toString(36).slice(2, 6)}-${basename(path)}`);
    copyFileSync(path, backup);
    return backup;
  } catch {
    return undefined;
  }
}
