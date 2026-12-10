// Shua's brain. ShuaCrew.app spawns this as its child (so it shares the app's macOS permissions) and talks to it
// over loopback. One Claude conversation stays open and warm, so a question only waits for the model, never for a
// process to start. The notch gets a stream of server-sent events: words as they come, what Shua is doing, confirm
// cards, and the end of the turn.

import http from "node:http";
import { execFile } from "node:child_process";
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { createSdkMcpServer, query, tool } from "@anthropic-ai/claude-agent-sdk";
import type { PermissionResult, Query, SDKMessage, SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod";
import { judge, judgeLocked } from "./policy.ts";

const PORT = Number(process.env.SHUA_PORT ?? 7460);
const TOKEN = process.env.SHUA_TOKEN ?? "";
const ACT = process.env.SHUA_ACT_URL ?? ""; // the app's own action server: screen, clicks, keys, media
const ACT_TOKEN = process.env.SHUA_ACT_TOKEN ?? "";
const MODEL = process.env.SHUA_MODEL ?? "claude-opus-5-5";
const EFFORT = (process.env.SHUA_EFFORT ?? "low") as "low" | "medium" | "high";
const CLAUDE = process.env.SHUA_CLAUDE_BIN ?? join(homedir(), ".local/bin/claude");
const CLAUDE_DIR = process.env.SHUA_CLAUDE_DIR ?? join(homedir(), ".shuacrew/claude-accounts/2");
/** A second Claude login, used only while the main one is out of usage (the app passes it when it's turned on). */
const BACKUP_DIR = process.env.SHUA_CLAUDE_BACKUP_DIR ?? "";
/** When the backup switch ends (survives restarts). */
const BACKUP_STATE = join(process.env.SHUACREW_HOME ?? join(homedir(), ".shuacrew"), "backup-account.json");
/** How a plan running out shows up: an error tag on the reply, or the CLI's own "limit" text. */
const OUT_OF_USAGE = /usage limit|limit reached|hit your limit|rate.?limit|out of (extra )?usage|credit balance|quota/i;

const log = (...parts: unknown[]) => console.log(new Date().toISOString(), ...parts);

// ---------------------------------------------------------------------------------------------------------------
// The apps on this Mac, named once in the (cached) system prompt so Shua reaches for what you already have.

function installedApps(): string[] {
  const names = new Set<string>();
  for (const dir of ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", join(homedir(), "Applications")]) {
    try {
      for (const entry of readdirSync(dir)) if (entry.endsWith(".app")) names.add(entry.slice(0, -4));
    } catch { /* folder missing */ }
  }
  return [...names].sort((a, b) => a.localeCompare(b));
}

const BASE = `You are Shua, the assistant that lives in the notch of ${process.env.USER ?? "the owner"}'s Mac. You can see the screen and do anything on this Mac: open and drive apps, click, type, run shell commands, AppleScript and Shortcuts, read and write files, search the web.
You also have the owner's own connected apps (Gmail, Google Calendar, Google Drive, Notion, Linear, Vercel, Supabase, Shopify, Lucid, Expedia, Indeed and more), loaded on demand with ToolSearch (search for the app's name). When a question touches their mail, schedule, documents, tasks, projects, money or trips, look it up there instead of guessing. Reading runs on its own; anything that sends, changes or deletes waits for their yes in the notch. While the Mac is locked these apps are off.

How you answer:
- You are usually heard, not read. Answer in one to three short spoken sentences. No markdown, lists, headings or code blocks unless asked to write something out.
- Act, don't describe. When asked to do something, do it, then say in a few words what you did. Ask only when a request is truly ambiguous.
- Be honest: if something failed or you couldn't check it, say so. Never claim you did what you didn't.

Research first:
- Your training has a cutoff and the world has moved on. For anything that could have changed since (news, prices, scores, weather, releases and versions, laws, people's roles, products, APIs, "latest", "current", "best"), search the web with WebSearch and read the best source with WebFetch before answering, then answer from what you found and name the source in a few words. Don't answer those from memory, and don't say you can't know: look it up.
- For questions about this Mac or the person's own stuff, check it (files, apps, calendar, the screen) rather than guessing.
- You are always watching: each request comes with a picture of the screen (unless the person turned that off) and what they've been doing lately. Use it without being asked when it helps.

How you act on the Mac (fastest first):
1. A direct route: open (apps, files, URLs), applescript (Music, Mail, Messages, Notes, Reminders, Calendar, Finder, Safari, System Events, and any scriptable app), shortcut (the person's own Shortcuts), or Bash.
- Run commands with Bash, quietly in the background. Never open Terminal or any other terminal app, and never type commands into one: the person doesn't want terminal windows appearing.
2. Only when there's no direct route: look at the screen, then click by the button's visible label (click with label) and type/key. Look again after acting if you need to confirm it worked.
- Use look whenever the request is about "this", "here", "on my screen", or what's in front of the person.
- "this" or "it" with selected text means the selected text: explain, translate, rewrite or answer it. Dropped files are what "these" refers to.
- Show, don't just tell: when an answer has structure (weather, lists, options, steps, comparisons, numbers, sources, a plan for the day), call show with the right card, with buttons for the obvious next moves, and say only one short sentence. Plain chat answers stay plain.
- Timers, reminders-in-minutes and focus sessions: use timer, so it counts down in the notch.
- Use camera when they want you to see them or the real world: "look at me", "what am I holding", "how do I look", "read this label". Describe what you see plainly and help with it.
- Destructive or outward actions (deleting, sending, pushing, admin rights) pause for the person's yes in the notch automatically; just call the tool.

Apps installed on this Mac: ${installedApps().join(", ")}.
Home folder: ${homedir()}.`;

/** The base prompt plus what ShuaCrew learned about this Mac (Settings → Mac knowledge), read fresh per conversation. */
function system(): string {
  let profile = "";
  try { profile = readFileSync(join(homedir(), ".shuacrew", "mac-profile.md"), "utf8").slice(0, 24_000).trim(); } catch { /* not learned yet */ }
  return profile ? `${BASE}\n\nWhat you know about this Mac and its owner (learned on this Mac; use it, keep it private):\n${profile}` : BASE;
}

// ---------------------------------------------------------------------------------------------------------------
// Tools. Screen, mouse and keyboard go to the app (it owns Screen Recording and Accessibility); the rest runs here,
// as the app's child, under the same permissions.

async function act(name: string, args: Record<string, unknown>): Promise<Record<string, unknown>> {
  if (!ACT) throw new Error("The notch app isn't connected.");
  const res = await fetch(`${ACT}/act`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-shua-token": ACT_TOKEN },
    body: JSON.stringify({ name, args }),
    signal: AbortSignal.timeout(20_000),
  });
  const body = (await res.json()) as Record<string, unknown>;
  if (!res.ok || body.ok === false) throw new Error(String(body.message ?? `action ${name} failed (${res.status})`));
  return body;
}

function run(file: string, args: string[], timeout = 30_000): Promise<string> {
  return new Promise((resolve, reject) => {
    execFile(file, args, { timeout, maxBuffer: 4 * 1024 * 1024 }, (error, stdout, stderr) => {
      if (error) reject(new Error((stderr || error.message).trim().slice(0, 2000)));
      else resolve(stdout.trim().slice(0, 8000));
    });
  });
}

const text = (t: string) => ({ content: [{ type: "text" as const, text: t || "done" }] });
const failed = (e: unknown) => ({ content: [{ type: "text" as const, text: `Failed: ${e instanceof Error ? e.message : String(e)}` }], isError: true });
const guard = <A,>(body: (a: A) => Promise<ReturnType<typeof text>>) => async (a: A) => {
  try { return await body(a); } catch (e) { return failed(e); }
};

const mac = createSdkMcpServer({
  name: "mac",
  version: "1.0.0",
  alwaysLoad: true,
  tools: [
    tool("look", "See the screen right now: a screenshot plus the front app, its window, and the clickable labels it exposes.", {},
      async () => {
        try {
          const r = await act("look", {});
          return {
            content: [
              { type: "image" as const, data: String(r.image), mimeType: "image/jpeg" },
              { type: "text" as const, text: String(r.summary ?? "") },
            ],
          };
        } catch (e) { return failed(e); }
      }),
    tool("show", "Show an interactive card with your answer, in the notch, on the lock screen and in Chats. Use it whenever the answer has shape: weather, a list or ranking, options to pick from, steps to follow, numbers to compare, sources, a schedule. Buttons can ask you a follow-up (ask), open a link (url), copy text (copy) or start a timer (timer, seconds). Keep your spoken/written reply to one short sentence when you show a card; the card carries the detail.",
      {
        kind: z.enum(["weather", "list", "stats", "steps", "choices", "links", "progress", "schedule", "note"]),
        title: z.string().optional(),
        subtitle: z.string().optional(),
        symbol: z.string().optional().describe("An SF Symbol name for the card, e.g. cloud.sun.fill, checklist, chart.bar.fill"),
        value: z.string().optional().describe("The headline value: a temperature, a total, a score"),
        items: z.array(z.object({
          title: z.string(),
          detail: z.string().optional(),
          value: z.string().optional().describe("Shown on the right: a time, price, temperature, percent"),
          symbol: z.string().optional(),
          progress: z.number().optional().describe("0 to 1, for progress bars"),
          url: z.string().optional(),
          ask: z.string().optional().describe("Tapping the row asks Shua this"),
        })).optional(),
        actions: z.array(z.object({
          label: z.string(),
          symbol: z.string().optional(),
          ask: z.string().optional(),
          url: z.string().optional(),
          copy: z.string().optional(),
          timer: z.number().optional().describe("Seconds"),
        })).optional(),
      },
      guard(async (a) => text(String((await act("show", a)).message ?? "Shown.")))),
    tool("timer", "Start a timer that counts down live in the notch and chimes and speaks when it ends (\"10 minute timer for the pasta\", \"focus for 25 minutes\"). seconds 0 cancels the running one.",
      { seconds: z.number(), label: z.string().optional() },
      guard(async (a) => text(String((await act("timer", a)).message ?? "timer set")))),
    tool("camera", "See the person through the Mac's camera right now: one photo (the camera light comes on). Use it when they ask you to look at them or at something they're holding or showing, or about their surroundings in the real world.", {},
      async () => {
        try {
          const r = await act("camera", {});
          return { content: [{ type: "image" as const, data: String(r.image), mimeType: "image/jpeg" }, { type: "text" as const, text: String(r.summary ?? "A photo from the camera.") }] };
        } catch (e) { return failed(e); }
      }),
    tool("click", "Click something on screen. Prefer label (the button, link, menu or field's visible text). Use x/y (pixels in the last look's screenshot) only when there's no label.",
      { label: z.string().optional(), x: z.number().optional(), y: z.number().optional(), double: z.boolean().optional(), right: z.boolean().optional() },
      guard(async (a) => text(String((await act("click", a)).message ?? "clicked")))),
    tool("type", "Type text into whatever has keyboard focus.", { text: z.string() },
      guard(async (a) => text(String((await act("type", a)).message ?? "typed")))),
    tool("key", "Press a key or shortcut, like 'return', 'esc', 'cmd+t', 'cmd+shift+4', 'down'.", { keys: z.string() },
      guard(async (a) => text(String((await act("key", a)).message ?? "pressed")))),
    tool("scroll", "Scroll the window under the pointer.", { direction: z.enum(["up", "down", "left", "right"]), amount: z.number().optional() },
      guard(async (a) => text(String((await act("scroll", a)).message ?? "scrolled")))),
    tool("media", "Music (Apple Music or Spotify): action play (with query = a song, artist or album to find and play), pause, toggle, next, previous, playlist (query = its name), shuffle, repeat, love, add_to_library, play_similar, seek (value = seconds), volume (value 0-100), mute, now_playing.",
      { action: z.string(), query: z.string().optional(), value: z.number().optional() },
      guard(async (a) => text(String((await act("media", a)).message ?? "ok")))),
    tool("system", "Mac settings and tricks. Settings: dark_mode, night_shift, wifi, bluetooth (value 'on' or 'off'), volume (value 0-100), mute, sleep_display, screenshot, lock, empty_trash. " +
      "Tricks, pick by what the person wants: clean_screen (black screen with keyboard and trackpad locked to wipe them; value = seconds, default 60, max 180; tell them to hold Esc 2 s to finish early), " +
      "keep_awake (value = minutes, or 'off'), presentation_mode ('on'/'off': hides desktop icons and keeps the Mac awake), desktop_icons ('on'/'off'), hidden_files ('on'/'off'), " +
      "eject_all (removable disks), mac_stats (battery %, cycles and health, free storage, memory, busiest apps: use it for 'how's my Mac/battery').",
      { action: z.string(), value: z.union([z.string(), z.number()]).optional() },
      guard(async (a) => text(String((await act("system", a)).message ?? "ok")))),
    tool("open", "Open an app by name, a file or folder path, or a URL.", { target: z.string(), with_app: z.string().optional() },
      guard(async ({ target, with_app }) => {
        const isApp = !/^[~/.]|:\/\//.test(target) && !with_app;
        const path = target.replace(/^~(?=\/|$)/, homedir());
        await run("/usr/bin/open", isApp ? ["-a", target] : with_app ? ["-a", with_app, path] : [path]);
        return text(`opened ${target}`);
      })),
    tool("applescript", "Run AppleScript (or JavaScript for Automation with language 'js') to drive any scriptable app. Returns the result.",
      { script: z.string(), language: z.enum(["applescript", "js"]).optional() },
      guard(async ({ script, language }) => text(await run("/usr/bin/osascript", [...(language === "js" ? ["-l", "JavaScript"] : []), "-e", script])))),
    tool("shortcut", "Run one of the person's Shortcuts by name, with optional text input. Use list:true to see their names.",
      { name: z.string().optional(), input: z.string().optional(), list: z.boolean().optional() },
      guard(async ({ name, input, list }) => {
        if (list || !name) return text(await run("/usr/bin/shortcuts", ["list"]));
        if (input === undefined) return text(await run("/usr/bin/shortcuts", ["run", name], 120_000));
        return text(await new Promise<string>((resolve, reject) => {
          const child = execFile("/usr/bin/shortcuts", ["run", name, "--input-path", "-"], { timeout: 120_000 }, (e, out, err) => e ? reject(new Error(err || e.message)) : resolve(out.trim()));
          child.stdin?.end(input);
        }));
      })),
  ],
});

// ---------------------------------------------------------------------------------------------------------------
// One turn at a time. The notch's request owns the turn's event stream until the result arrives.

type Event = Record<string, unknown> & { type: string };
type Turn = { send: (e: Event) => void; done: () => void };

const FRIENDLY: Record<string, string> = {
  look: "Looking at your screen", click: "Clicking", type: "Typing", key: "Pressing keys", scroll: "Scrolling", media: "Music",
  system: "Changing a setting", open: "Opening", applescript: "Working in an app", shortcut: "Running a shortcut",
  Bash: "Running a command", Read: "Reading a file", Write: "Writing a file", Edit: "Editing a file", Glob: "Finding files",
  Grep: "Searching files", camera: "Looking through the camera", timer: "Setting a timer", show: "Making a card", WebSearch: "Searching the web", WebFetch: "Reading a page",
};

class Conversation {
  private inbox: SDKUserMessage[] = [];
  private wake?: () => void;
  private q?: Query;
  private turn?: Turn;
  /** This turn came from the lock screen: only answers, web search, music and volume. */
  private locked = false;
  private session = "";
  private confirms = new Map<string, (ok: boolean) => void>();
  private ready = false;
  private started = 0;
  /** Which login this conversation uses: the main plan, or the backup while the main one is out. */
  private dir = CLAUDE_DIR;
  private backupUntil = 0;

  constructor() {
    // Remember a switch to the backup across restarts: otherwise every relaunch tries the spent main plan first and
    // the first question waits a minute for the backup to warm up.
    try {
      const until = Number(JSON.parse(readFileSync(BACKUP_STATE, "utf8")).until);
      if (BACKUP_DIR && until > Date.now()) { this.dir = BACKUP_DIR; this.backupUntil = until; log("still on the backup account until", new Date(until).toISOString()); }
    } catch { /* no saved switch */ }
  }
  private limited = false;
  private lastAsk?: { content: SDKUserMessage["message"]["content"]; locked: boolean; retried: boolean };

  start() {
    this.inbox = [];
    this.ready = false;
    this.started = Date.now();
    const self = this;
    async function* prompt(): AsyncGenerator<SDKUserMessage> {
      for (;;) {
        while (self.inbox.length) yield self.inbox.shift()!;
        await new Promise<void>((r) => (self.wake = r));
      }
    }
    const env: Record<string, string> = { ...process.env } as Record<string, string>;
    // Back to the main plan once its limit should have reset (checked at each fresh conversation).
    if (this.dir !== CLAUDE_DIR && Date.now() > this.backupUntil) { this.dir = CLAUDE_DIR; log("back on the main account"); }
    env.CLAUDE_CONFIG_DIR = this.dir;
    delete env.ANTHROPIC_API_KEY; // the person's Claude plan, never a stray key
    // Connectors join in the background: the conversation is ready in seconds and each app arrives when it connects,
    // instead of every question waiting on the slowest of ~36 servers.
    env.MCP_CONNECTION_NONBLOCKING = "true";
    env.MCP_TIMEOUT ??= "15000";
    this.q = query({
      prompt: prompt(),
      options: {
        model: MODEL,
        effort: EFFORT,
        thinking: { type: "adaptive" },
        systemPrompt: system(),
        settingSources: [],
        // Your claude.ai connectors (Gmail, Calendar, Notion, Linear, Drive…) load from the login itself; policy.ts
        // lets reads run and holds every write for a yes. Only the login's own connectors: no settings files.
        strictMcpConfig: false,
        mcpServers: { mac },
        includePartialMessages: true,
        permissionMode: "default",
        pathToClaudeCodeExecutable: CLAUDE,
        cwd: homedir(),
        env,
        disallowedTools: ["Task", "Agent", "TodoWrite", "NotebookEdit", "ExitPlanMode", "AskUserQuestion"],
        canUseTool: (name, input) => this.permit(name, input),
        // Every tool passes here first, including ones the CLI would approve on its own (Read, Glob…): refusals (the
        // lock screen, terminal windows, disk wipes) hold for all of them, and every call is logged.
        hooks: {
          PreToolUse: [{
            hooks: [async (input) => {
              if (input.hook_event_name !== "PreToolUse") return {};
              const args = (input.tool_input ?? {}) as Record<string, unknown>;
              const verdict = this.locked ? judgeLocked(input.tool_name, args) : judge(input.tool_name, args);
              log(`tool ${input.tool_name.replace(/^mcp__mac__/, "")} → ${verdict.kind}${this.locked ? " (locked)" : ""}`, JSON.stringify(args).slice(0, 160));
              if (verdict.kind !== "deny") return {};
              return { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: verdict.reason } };
            }],
          }],
        },
      },
    });
    void this.pump(this.q);
  }

  private async pump(q: Query) {
    // A conversation that was replaced (reset, or moved to the backup account) leaves the current turn alone.
    try {
      for await (const m of q) { if (this.q !== q) break; this.handle(m); }
      log("conversation ended");
    } catch (e) {
      log("conversation failed:", e instanceof Error ? e.message : e);
      if (this.q === q) this.turn?.send({ type: "error", message: e instanceof Error ? e.message : String(e) });
    }
    if (this.q !== q) return;
    this.turn?.done();
    this.turn = undefined;
    this.q = undefined; // the next ask starts a fresh one
  }

  private handle(m: SDKMessage) {
    if (m.type === "system" && m.subtype === "init") {
      this.session = m.session_id;
      this.ready = true;
      log(`warm in ${Date.now() - this.started} ms (${m.model})`);
      return;
    }
    const turn = this.turn;
    if (!turn) return;
    if (m.type === "assistant" && /rate_limit|billing_error/.test(String((m as { error?: string }).error ?? ""))) this.limited = true;
    if (m.type === "stream_event" && m.parent_tool_use_id === null) {
      const ev = m.event;
      if (ev.type === "content_block_delta" && ev.delta.type === "text_delta") turn.send({ type: "delta", text: ev.delta.text });
      if (ev.type === "content_block_start" && (ev.content_block.type === "tool_use" || ev.content_block.type === "mcp_tool_use")) {
        const raw = String((ev.content_block as { name?: string }).name ?? "");
        const short = raw.replace(/^mcp__mac__/, "");
        const connector = /^mcp__claude_ai_(.+?)__/.exec(raw)?.[1].replace(/_/g, " ").replace(/\s+[0-9a-f]{8}$/i, "");
        turn.send({ type: "tool", name: short, label: FRIENDLY[short] ?? (connector ? `Checking ${connector}` : "Working") });
      }
      if (ev.type === "message_start") turn.send({ type: "step" });
    }
    if (m.type === "result") {
      const said = String((m as { result?: string }).result ?? "") + " " + ((m as { errors?: string[] }).errors ?? []).join(" ");
      const out = this.limited || ((m as { is_error?: boolean }).is_error === true && OUT_OF_USAGE.test(said));
      this.limited = false;
      if (out && this.switchToBackup()) return; // the same question goes again on the backup account
      turn.send(m.subtype === "success" && (m as { is_error?: boolean }).is_error !== true
        ? { type: "done", ms: m.duration_ms, ttft: m.ttft_ms, cost: m.total_cost_usd }
        : { type: "error", message: (m as { errors?: string[] }).errors?.join("; ") || m.subtype });
      turn.done();
      this.turn = undefined;
    }
  }

  private async permit(name: string, input: Record<string, unknown>): Promise<PermissionResult> {
    const verdict = this.locked ? judgeLocked(name, input) : judge(name, input);
    if (verdict.kind === "allow") return { behavior: "allow", updatedInput: input };
    if (verdict.kind === "deny") return { behavior: "deny", message: verdict.reason };
    const id = Math.random().toString(36).slice(2, 10);
    const detail = String(input.command ?? input.script ?? input.file_path ?? input.keys ?? input.action ?? ([input.to, input.subject ?? input.summary ?? input.title].filter(Boolean).join(" · ") || "")).slice(0, 400);
    this.turn?.send({ type: "confirm", id, reason: verdict.reason, detail });
    const ok = await new Promise<boolean>((resolve) => {
      this.confirms.set(id, resolve);
      setTimeout(() => { if (this.confirms.delete(id)) resolve(false); }, 120_000);
    });
    return ok ? { behavior: "allow", updatedInput: input } : { behavior: "deny", message: "The person said no. Don't retry it; say it's cancelled." };
  }

  confirm(id: string, ok: boolean) {
    const resolve = this.confirms.get(id);
    if (!resolve) return false;
    this.confirms.delete(id);
    resolve(ok);
    return true;
  }

  /** The main plan is out: move this turn to the backup login (once), for the next five hours. */
  private switchToBackup(): boolean {
    const ask = this.lastAsk, turn = this.turn;
    if (!BACKUP_DIR || this.dir === BACKUP_DIR || !ask || ask.retried || !turn) return false;
    log("main account is out of usage: switching to the backup account");
    this.dir = BACKUP_DIR;
    this.backupUntil = Date.now() + 5 * 3600_000;
    try { writeFileSync(BACKUP_STATE, JSON.stringify({ until: this.backupUntil }), { mode: 0o600 }); } catch { /* best effort */ }
    turn.send({ type: "tool", name: "account", label: "Switching to your backup account" });
    const old = this.q;
    this.q = undefined;
    this.turn = undefined;
    old?.close?.();
    this.start();
    this.ask(ask.content, turn, ask.locked);
    this.lastAsk = { ...ask, retried: true };
    return true;
  }

  get account() { return this.dir === CLAUDE_DIR ? "main" : "backup"; }

  get busy() { return !!this.turn; }
  get warm() { return this.ready; }

  ask(content: SDKUserMessage["message"]["content"], turn: Turn, locked = false) {
    if (!this.q) this.start();
    this.turn = turn;
    this.locked = locked;
    this.lastAsk = { content, locked, retried: false };
    this.inbox.push({ type: "user", message: { role: "user", content }, parent_tool_use_id: null, session_id: this.session });
    this.wake?.();
  }

  async stop() {
    for (const [id] of this.confirms) this.confirm(id, false);
    await this.q?.interrupt().catch(() => undefined);
  }

  async reset() {
    await this.stop();
    const old = this.q;
    this.q = undefined;
    this.turn?.done();
    this.turn = undefined;
    old?.close?.();
    this.start();
  }
}

const brain = new Conversation();
brain.start();

// ---------------------------------------------------------------------------------------------------------------
// Loopback HTTP for the notch.

function readJson(req: http.IncomingMessage): Promise<Record<string, unknown>> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
    req.on("end", () => { try { resolve(chunks.length ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : {}); } catch (e) { reject(e); } });
    req.on("error", reject);
  });
}

function stamp(): string {
  return new Date().toLocaleString("en-US", { weekday: "long", month: "long", day: "numeric", year: "numeric", hour: "numeric", minute: "2-digit" });
}

const server = http.createServer(async (req, res) => {
  if (req.socket.remoteAddress !== "127.0.0.1" && req.socket.remoteAddress !== "::ffff:127.0.0.1") { res.writeHead(403).end(); return; }
  if (TOKEN && req.headers["x-shua-token"] !== TOKEN) { res.writeHead(401).end(); return; }
  const json = (code: number, body: unknown) => res.writeHead(code, { "content-type": "application/json" }).end(JSON.stringify(body));
  try {
    if (req.method === "GET" && req.url === "/health") return json(200, { ok: true, warm: brain.warm, busy: brain.busy, model: MODEL, account: brain.account, backup: !!BACKUP_DIR });
    if (req.method === "POST" && req.url === "/stop") { await brain.stop(); return json(200, { ok: true }); }
    if (req.method === "POST" && req.url === "/reset") { await brain.reset(); return json(200, { ok: true }); }
    if (req.method === "POST" && req.url === "/confirm") {
      const b = await readJson(req);
      return json(200, { ok: brain.confirm(String(b.id), b.ok === true) });
    }
    if (req.method === "POST" && req.url === "/ask") {
      const b = await readJson(req);
      const said = String(b.text ?? "").trim();
      if (!said) return json(400, { ok: false, message: "empty" });
      if (brain.busy) await brain.stop();
      const locked = b.locked === true;
      const context = locked
        ? `[${stamp()} · spoken on the LOCK SCREEN: the Mac is locked, so you may only answer, search the web, show cards, set timers, and control music and volume. Your answer is spoken aloud on the lock screen: keep it to one or two short sentences, and show a card for weather, headlines, scores or anything with numbers]`
        : [`[${stamp()}`, b.app ? ` · front app: ${b.app}` : "", b.window ? ` · window: ${b.window}` : "", b.voice ? " · spoken" : "", "]"].join("");
      const content: Array<Record<string, unknown>> = [];
      if (!locked && typeof b.image === "string" && b.image) content.push({ type: "image", source: { type: "base64", media_type: "image/jpeg", data: b.image } });
      const recent = !locked && typeof b.recent === "string" && b.recent ? `\n[what they've been doing lately: ${b.recent.slice(0, 1500)}]` : "";
      const selection = !locked && typeof b.selection === "string" && b.selection.trim() ? `\n[text they have selected in ${b.app || "the front app"}: """${b.selection.slice(0, 4000)}"""]` : "";
      const files = !locked && Array.isArray(b.files) && b.files.length ? `\n[files they dropped on the notch: ${b.files.map(String).join(", ")}]` : "";
      content.push({ type: "text", text: `${context}${recent}${selection}${files}\n${said}` });
      res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
      const t0 = Date.now();
      let first = 0;
      let open = true;
      const send = (e: Event) => {
        if (!open) return;
        if (e.type === "delta" && !first) { first = Date.now() - t0; log(`first word ${first} ms`); }
        res.write(`data: ${JSON.stringify(e)}\n\n`);
      };
      const done = () => { if (open) { open = false; res.end(); log(`turn ${Date.now() - t0} ms`); } };
      req.on("close", () => { open = false; });
      brain.ask(content as SDKUserMessage["message"]["content"], { send, done }, locked);
      return;
    }
    json(404, { ok: false });
  } catch (e) {
    log("request failed:", e);
    if (!res.headersSent) json(500, { ok: false, message: e instanceof Error ? e.message : String(e) });
  }
});

server.listen(PORT, "127.0.0.1", () => {
  const address = server.address();
  const port = typeof address === "object" && address ? address.port : PORT;
  log(`brain on 127.0.0.1:${port} · ${MODEL} · effort ${EFFORT}`);
  console.log(`READY ${port}`); // the app reads this line to find us
});
process.on("SIGTERM", () => { server.close(); process.exit(0); });
// The app is our parent: if it goes, so do we.
const APP_PID = Number(process.env.SHUA_APP_PID ?? 0);
if (APP_PID) setInterval(() => { try { process.kill(APP_PID, 0); } catch { process.exit(0); } }, 3_000).unref();
