// What Shua may do on its own, and what waits for a yes in the notch.
//
// Shua can do anything on this Mac, but a few things can't be taken back or reach other people: deleting, sending,
// pushing, paying, admin rights, wiping disks. Those pause the turn and show a confirm card in the notch.

export type Verdict = { kind: "allow" } | { kind: "confirm"; reason: string } | { kind: "deny"; reason: string };

/** Never, even with a yes: these brick the Mac or wipe a disk. */
const NEVER: Array<[RegExp, string]> = [
  [/\brm\s+(-[a-z]*r[a-z]*f|-[a-z]*f[a-z]*r)[a-z]*\s+(\/|~\/?)(\s|$)/i, "wipe the whole disk or home folder"],
  [/\b(mkfs|newfs_\w+)\b/i, "format a disk"],
  [/\bdiskutil\s+(erase\w*|zeroDisk|secureErase|partitionDisk)\b/i, "erase a disk"],
  [/\bcsrutil\b|\bnvram\b/i, "change system security settings"],
  [/:\(\)\s*\{\s*:\|:&\s*\};:/, "run a fork bomb"],
];

/** Fine, after a yes. */
const ASK: Array<[RegExp, string]> = [
  [/\brm\b|\brmdir\b|\bunlink\b|\btrash\b|\bsrm\b/i, "delete files"],
  [/\bsudo\b|\bosascript\b.*administrator privileges/i, "use admin rights"],
  [/\bgit\s+(push|reset\s+--hard|clean\s+-[a-z]*f|branch\s+-D|checkout\s+--\s|restore\b)/i, "change git history or push"],
  [/\b(shutdown|reboot|halt)\b|restart computer|shut down/i, "restart or shut down the Mac"],
  [/\b(killall|pkill)\b|\bkill\s+-9\b/i, "force-quit apps"],
  [/\blaunchctl\s+(bootout|unload|remove|disable)\b/i, "stop a background service"],
  [/\bcurl\b[^|]*\|\s*(ba|z)?sh\b/i, "run a script from the internet"],
  [/\b(npm|pnpm|yarn|brew|pip3?)\s+(publish|uninstall|remove)\b/i, "publish or uninstall software"],
  [/\bdefaults\s+delete\b/i, "delete app settings"],
  [/\bvercel\b.*--prod|\bgh\s+(pr\s+merge|release\s+create|repo\s+delete)\b/i, "publish to the web"],
];

/** AppleScript that reaches other people or removes things. */
const SCRIPT_ASK: Array<[RegExp, string]> = [
  [/\bsend\b/i, "send a message or email"],
  [/\bdelete\b|\bmove\b[^\n]*\btrash\b|\bempty\s+trash\b/i, "delete something"],
  [/\b(shut down|restart|log out)\b/i, "restart or shut down the Mac"],
  [/\bdo shell script\b[^\n]*administrator/i, "use admin rights"],
];

/** Terminal apps. Shua runs commands itself, quietly, with Bash: it never opens one of these or types into one. */
const TERMINAL = /\b(Terminal|iTerm2?|Ghostty|Warp|Sable|kitty|Alacritty|WezTerm|Hyper)\b/i;
const NO_TERMINAL = "Shua runs commands quietly with Bash and never opens a terminal window. Run it with Bash instead.";

function match(rules: Array<[RegExp, string]>, text: string): string | undefined {
  for (const [rule, reason] of rules) if (rule.test(text)) return reason;
  return undefined;
}

/** A claude.ai connector tool (Gmail, Calendar, Notion, Linear, Drive, Vercel…): mcp__claude_ai_<Server>__<action>. */
const CONNECTOR = /^mcp__claude_ai_(.+?)__(.+)$/;
/** Connector actions that only look: these run on their own. Everything else (send, create, update, delete, deploy,
 *  pay, run SQL…) can reach people or change real data, so it waits for a yes. */
const LOOKS = /^(get|list|search|read|fetch|query|find|view|describe|retrieve|count|aggregate|lookup|preview|check|whoami|me$|my_|download|export|show|status|inspect|resolve_|suggest_time)/i;

export function connectorVerdict(tool: string): Verdict | undefined {
  const m = CONNECTOR.exec(tool);
  if (!m) return undefined;
  const server = m[1].replace(/_/g, " ").replace(/\s+[0-9a-f]{8}$/i, "");
  // Some servers prefix their own name (Notion: notion-fetch); judge the verb after it.
  const action = m[2].replace(new RegExp(`^${m[1].split("_")[0]}[-_]`, "i"), "");
  if (LOOKS.test(action) && !/(^|_)(send|delete|create|update|write|pay|transfer|deploy|execute|apply|merge|publish|trash|spam)(_|$)/i.test(action)) return { kind: "allow" };
  return { kind: "confirm", reason: `${action.replace(/_/g, " ")} in ${server}` };
}

/**
 * Buttons that send, pay, publish or delete. Same words as the Mac's `RiskyControl` (ShuaCrewCore/Drive.swift), which
 * also refuses a click whose real target is one of these when the label asked for isn't, so neither side alone can be
 * talked past. Only the first 40 characters count: a long sentence isn't a button.
 */
const RISKY_CONTROL: Array<[string, string]> = [
  ["send|send now|send message|send email", "send"],
  ["submit|submit order|submit payment", "submit"],
  ["delete|delete forever|delete permanently|delete account|erase|remove|discard|move to trash|empty trash", "delete"],
  ["purchase|buy|buy now|place order|pay|pay now|checkout|check out|complete order|confirm order|confirm purchase|subscribe|transfer", "pay"],
  ["publish|post|tweet|share now|go live|merge|deploy", "publish"],
];
const RISKY = RISKY_CONTROL.map(([words, reason]) => [
  new RegExp(`(?<![\\p{L}\\p{N}])(${words.split("|").map((w) => w.replace(/[.*+?^${}()[\]\\]/g, "\\$&").replace(/ /g, "\\s+")).join("|")})(?![\\p{L}\\p{N}])`, "iu"),
  reason,
] as const);

export function riskyControl(label: unknown): string | undefined {
  const text = String(label ?? "").trim().slice(0, 40);
  if (!text) return undefined;
  for (const [rule, reason] of RISKY) if (rule.test(text)) return reason;
  return undefined;
}

/** Keys that send in most composers (Mail, Messages, Slack): ⌘Return, ⌘Enter. */
const SENDS_BY_KEY = /^(cmd|command)\+(return|enter)$|^cmd\+shift\+d$/i;

function handStep(kind: string, input: Record<string, unknown>): Verdict | undefined {
  if (kind === "click" && riskyControl(input.label)) return { kind: "confirm", reason: `press “${String(input.label).trim()}”` };
  if (kind === "key") {
    const keys = String(input.keys ?? "").replace(/\s/g, "");
    if (SENDS_BY_KEY.test(keys)) return { kind: "confirm", reason: `press ${input.keys} (it usually sends)` };
    if (/^(cmd\+q|cmd\+opt\+esc|cmd\+shift\+q|cmd\+backspace|cmd\+delete)$/i.test(keys)) return { kind: "confirm", reason: `press ${input.keys}` };
  }
  return undefined;
}

export function judge(tool: string, input: Record<string, unknown>): Verdict {
  const connector = connectorVerdict(tool);
  if (connector) return connector;
  const name = tool.replace(/^mcp__mac__/, "");
  // Reaching people: always the owner's yes, with who and what on the card.
  if (name === "message") return { kind: "confirm", reason: `text ${String(input.to ?? "someone")}` };
  if (name === "call") return { kind: "confirm", reason: `call ${String(input.to ?? "someone")}` };
  if (name === "Bash" || name === "shell") {
    const command = String(input.command ?? "");
    // open -a, -na, -n -a, -b <bundle id>, in any segment of the command.
    for (const m of command.matchAll(/\bopen\b[^|;&]*?\s-[a-zA-Z]*([ab])\s+(["']?)([^"'|;&\s]+(?:\s[^-|;&"'][^|;&"'\s]*)*)\2/gi)) {
      if (TERMINAL.test(m[3]) || /com\.apple\.Terminal|com\.googlecode\.iterm2|com\.mitchellh\.ghostty|dev\.warp|net\.kovidgoyal\.kitty|org\.alacritty|wezterm/i.test(m[3])) return { kind: "deny", reason: NO_TERMINAL };
    }
    if (/\bopen\b[^|;&]*\.(command|tool|sh)\b/i.test(command)) return { kind: "deny", reason: NO_TERMINAL };
    if (/\bosascript\b/.test(command) && /tell\s+application\s+(id\s+)?\S*\s*["']?[^"']*(Terminal|iTerm|Ghostty|Warp|Sable)/i.test(command)) return { kind: "deny", reason: NO_TERMINAL };
    const never = match(NEVER, command);
    if (never) return { kind: "deny", reason: `Shua won't ${never}.` };
    const ask = match(ASK, command);
    return ask ? { kind: "confirm", reason: ask } : { kind: "allow" };
  }
  if (name === "applescript") {
    const script = String(input.script ?? "");
    const app = [...script.matchAll(/tell\s+application\s+(?:id\s+)?"([^"]+)"/gi)].map((m) => m[1]).join(" ");
    if (TERMINAL.test(app) || /com\.apple\.Terminal|com\.googlecode\.iterm2/i.test(app)) return { kind: "deny", reason: NO_TERMINAL };
    const ask = match(SCRIPT_ASK, script) ?? match(ASK, script);
    return ask ? { kind: "confirm", reason: ask } : { kind: "allow" };
  }
  if (name === "open") {
    const target = `${input.target ?? ""} ${input.with_app ?? ""}`;
    if (TERMINAL.test(target) || /\.(command|tool|sh)\b/i.test(String(input.target ?? ""))) return { kind: "deny", reason: NO_TERMINAL };
    return { kind: "allow" };
  }
  if (name === "Write" || name === "Edit" || name === "MultiEdit") {
    const path = String(input.file_path ?? "");
    if (/^\/(System|usr|bin|sbin|etc|private\/etc|Library\/(LaunchDaemons|Security))\//.test(path)) {
      return { kind: "confirm", reason: `change a system file (${path})` };
    }
    if (/\/\.(ssh|aws|gnupg)\/|\.env(\.|$)|credentials|keychain/i.test(path)) {
      return { kind: "confirm", reason: `change a secrets file (${path})` };
    }
    return { kind: "allow" };
  }
  if (name === "system" && /^(lock|sleep|empty_trash|eject_all|restart|shutdown)$/.test(String(input.action ?? ""))) {
    return { kind: "confirm", reason: String(input.action).replace("_", " ") };
  }
  if (name === "click" || name === "key") return handStep(name, input) ?? { kind: "allow" };
  if (name === "do") {
    // A batch waits for one yes covering every risky step in it, named on the card.
    const steps = Array.isArray(input.steps) ? (input.steps as Array<Record<string, unknown>>) : [];
    const risky = steps.map((st) => handStep(String(st?.do ?? ""), st ?? {})).filter((v): v is Verdict & { kind: "confirm" } => v?.kind === "confirm");
    return risky.length ? { kind: "confirm", reason: risky.map((v) => v.reason).join(", then ") } : { kind: "allow" };
  }
  return { kind: "allow" };
}

/**
 * While the Mac is locked, anyone standing at it can talk to Shua. So Shua may answer, look things up on the web and
 * run the music and volume, and nothing else: no files, commands, apps, screen, clicks, messages or settings.
 */
export function judgeLocked(tool: string, input: Record<string, unknown>): Verdict {
  const name = tool.replace(/^mcp__mac__/, "");
  if (name === "media" || name === "WebSearch" || name === "WebFetch" || name === "timer" || name === "show" || name === "live" || name === "weather") return { kind: "allow" };
  // Web search is loaded on demand: let it (and only it) be loaded.
  if (name === "ToolSearch" && /^select:(WebSearch|WebFetch)(,(WebSearch|WebFetch))*$/.test(String(input.query ?? "").replace(/\s/g, ""))) return { kind: "allow" };
  if (name === "system" && /^(volume|mute)$/.test(String(input.action ?? ""))) return { kind: "allow" };
  return { kind: "deny", reason: "The Mac is locked, so Shua can only answer, look things up, set timers, and control music and volume. Say that, and that it can do the rest once the Mac is unlocked." };
}
