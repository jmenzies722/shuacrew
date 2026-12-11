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

/** Another of the owner's Claude logins whose connectors Shua can look things up in. */
export type Account = { name: string; dir: string; connectors: string[]; at?: string };

/** Work logins stay out: Shua is personal. Matched on the folder and on the organisation's name. */
export const WORK = /nectar/i;

/** A short, sayable name for a login, from its organisation ("Brazework's Organization" → "Brazework"). */
export function accountName(org: string | undefined, email: string | undefined, dir: string): string {
  const cleaned = (org ?? "").replace(/['’]s\s+(organi[sz]ation|team|workspace)$/i, "").replace(/\s+(organi[sz]ation)$/i, "").trim();
  if (cleaned && !/@/.test(cleaned)) return cleaned;
  const domain = (email ?? "").split("@")[1]?.split(".")[0];
  if (domain && !/^(gmail|icloud|me|outlook|hotmail|yahoo|proton|protonmail)$/i.test(domain)) return domain[0].toUpperCase() + domain.slice(1);
  return `Account ${dir.split("/").filter(Boolean).pop()?.replace(/^\.claude-?/, "") || "other"}`;
}

/**
 * The logins Shua may look things up in: every backup login that is signed in, minus work ones, with names made
 * unique ("Brazework", "Brazework 2"). `read` returns a login's organisation name and email, or undefined if it
 * isn't signed in.
 */
export function connectorAccounts(dirs: string[], read: (dir: string) => { org?: string; email?: string } | undefined): Account[] {
  const out: Account[] = [];
  for (const dir of dirs) {
    if (WORK.test(dir)) continue;
    const who = read(dir);
    if (!who || WORK.test(who.org ?? "") || WORK.test(who.email ?? "")) continue;
    let name = accountName(who.org, who.email, dir);
    for (let n = 2; out.some((a) => a.name.toLowerCase() === name.toLowerCase()); n++) name = `${accountName(who.org, who.email, dir)} ${n}`;
    out.push({ name, dir, connectors: [] });
  }
  return out;
}

/** The account someone means by "brazework", "the team one", "account 3": exact name, then a word in it, then one that has that connector. */
export function findAccount(accounts: Account[], said: string): Account | undefined {
  const want = said.trim().toLowerCase();
  if (!want) return accounts.length === 1 ? accounts[0] : undefined;
  return accounts.find((a) => a.name.toLowerCase() === want)
    ?? accounts.find((a) => a.name.toLowerCase().includes(want) || want.includes(a.name.toLowerCase()))
    ?? accounts.find((a) => a.dir.toLowerCase().endsWith(want))
    ?? accounts.find((a) => a.connectors.some((c) => c.toLowerCase() === want || want.includes(c.toLowerCase())));
}

/** One line per account for the system prompt, so "my Brazework Notion" can be answered without guessing. */
export function accountLines(accounts: Account[]): string {
  return accounts.map((a) => `- ${a.name}: ${a.connectors.length ? a.connectors.join(", ") : "connectors not listed yet (ask it anyway)"}`).join("\n");
}
