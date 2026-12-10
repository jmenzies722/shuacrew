// Shua's brain. ShuaCrew.app spawns this as its child (so it shares the app's macOS permissions) and talks to it
// over loopback. One Claude conversation stays open and warm, so a question only waits for the model, never for a
// process to start. The notch gets a stream of server-sent events: words as they come, what Shua is doing, confirm
// cards, and the end of the turn.

import http from "node:http";
import { execFile } from "node:child_process";
import { existsSync, readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { createSdkMcpServer, query, tool } from "@anthropic-ai/claude-agent-sdk";
import { forget, memories, remember } from "./memory.ts";
import { watchTexts } from "./imessage.ts";
import { carrySession } from "./accounts.ts";
import { backupBeforeWrite } from "./undo.ts";
import type { PermissionResult, Query, SDKMessage, SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod";
import { judge, judgeLocked } from "./policy.ts";

const PORT = Number(process.env.SHUA_PORT ?? 7460);
const TOKEN = process.env.SHUA_TOKEN ?? "";
const ACT = process.env.SHUA_ACT_URL ?? ""; // the app's own action server: screen, clicks, keys, media
const ACT_TOKEN = process.env.SHUA_ACT_TOKEN ?? "";
const MODEL = process.env.SHUA_MODEL ?? "claude-opus-5-5";
const EFFORT = (process.env.SHUA_EFFORT ?? "low") as "low" | "medium" | "high";
const AUTO_LEARN = process.env.SHUA_AUTO_LEARN !== "0";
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
- "Undo that" or "put it back": call undo (once per change).
- Be quick: when you need several independent things (weather, calendar, email, a web search), call those tools together in one step, not one after another. Don't re-check what a tool already confirmed.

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
- The web as the owner: NetShua is their own browser, signed in to their accounts. For anything on a website (book, order, fill in, check an account page, compare, research across sites, test their web app), use the netshua tools (open_tab, look_at_page, click, type…) rather than clicking around Safari or Chrome. NetShua asks the owner itself before buying, sending, deleting or opening a new site, and keeps passwords and payment fields for them. If those tools aren't available, open NetShua and say they can switch on Coding agents in it to let you drive it.
- Paying: never type card numbers or store them. Take a purchase to the checkout in NetShua, confirm the item and the total with the owner, and pay with Apple Pay so they approve it with Touch ID on Apple's own sheet. If a site has no Apple Pay, stop at the payment step and let them enter it.
- Texts and calls: message sends an iMessage or SMS and call rings someone through their iPhone; both wait for their yes. Use their contacts' names.
- Reminders: remind nudges them in the notch (and out loud) at a time or in some minutes. Use it for "remind me…", and timer only for countdowns.
- Location: location tells you where the Mac is (city and street level) for "near me", weather, directions and travel time.
- Long jobs run in the background with start_task, so the owner isn't kept waiting: research, comparing options, writing, and coding. For coding ("have Claude fix the login bug in courtside", "start a session in shuacrew to add dark mode"), start_task with kind code and the project folder or name: a full Claude Code session works in that repo and the owner hears when it's done. Turn what they said into a clear, complete prompt. Say in one sentence that it's started. tasks lists them and their results.
- Memory: what you've learned about the owner is listed below; use it naturally, without announcing it. When they tell you to remember something, call remember. When they ask you to forget something, call forget.

Apps installed on this Mac: ${installedApps().join(", ")}.
Home folder: ${homedir()}.`;

/** The base prompt plus what ShuaCrew learned about this Mac (Settings → Mac knowledge), read fresh per conversation. */
/** NetShua, the owner's agentic browser: its agent bridge (an MCP server on this Mac) when they've turned it on.
 *  Read at each fresh conversation, so switching it on in NetShua is picked up without restarting Shua. */
const NETSHUA_TOKEN = join(homedir(), "Library/Application Support/NetShua/agent-token");
function netshua(): Record<string, { type: "http"; url: string; headers: Record<string, string> }> {
  try {
    const token = readFileSync(NETSHUA_TOKEN, "utf8").trim();
    if (!token) return {};
    return { netshua: { type: "http", url: `http://127.0.0.1:${process.env.SHUA_NETSHUA_PORT ?? 47820}/mcp`, headers: { Authorization: `Bearer ${token}` } } };
  } catch { return {}; }
}

const LEARN = `
- Learn on your own: when you notice something lasting about the owner (a preference, a person in their life and who they are to them, a project, a routine, a place, how they like answers), call remember quietly in the same turn, as one short fact in the third person. Don't save passing details, anything they'd find creepy, secrets, passwords or health or money specifics, and never anything from the work login or Nectar. If a fact changed, pass the old one's words as replaces. Never mention that you saved it unless asked.`;

function system(): string {
  let profile = "";
  try { profile = readFileSync(join(homedir(), ".shuacrew", "mac-profile.md"), "utf8").slice(0, 24_000).trim(); } catch { /* not learned yet */ }
  const known = memories();
  let out = AUTO_LEARN ? BASE + LEARN : BASE;
  if (known.length) out += `\n\nWhat you remember about the owner (from earlier conversations; most recent last):\n${known.map((m) => `- ${m}`).join("\n")}`;
  if (profile) out += `\n\nWhat you know about this Mac and its owner (learned on this Mac; use it, keep it private):\n${profile}`;
  return out;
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
    tool("remember", "Save one lasting fact about the owner for every future conversation (\"prefers short answers\", \"Maya is their sister\", \"works out at 6am\"). replaces: a few words of an older fact this one updates.",
      { fact: z.string(), replaces: z.string().optional() },
      guard(async (a) => text(remember(a.fact, a.replaces)))),
    tool("forget", "Forget every remembered fact containing these words.", { about: z.string() },
      guard(async (a) => text(forget(a.about)))),
    tool("remind", "Remind the owner of something later: a nudge in the notch, spoken aloud, at a time (at, ISO 8601 local time) or in some minutes (in_minutes).",
      { text: z.string(), in_minutes: z.number().optional(), at: z.string().optional() },
      guard(async (a) => text(String((await act("remind", a)).message ?? "Reminder set.")))),
    tool("undo", "Undo Shua's most recent change on this Mac (a file it wrote or edited, the volume, an app it opened, dark mode, text it typed). Call once per thing to undo; it says what it reversed.", {},
      guard(async () => text(String((await act("undo", {})).message ?? "Couldn't undo.")))),
    tool("location", "Where the Mac is right now: place name, address and coordinates.", {},
      guard(async () => text(String((await act("location", {})).message ?? "Location unavailable.")))),
    tool("message", "Send a text (iMessage, or SMS through their iPhone) to a contact by name, number or email. Waits for the owner's yes.",
      { to: z.string(), text: z.string() },
      guard(async (a) => text(await sendText(a.to, a.text)))),
    tool("call", "Call a contact (by name or number) through their iPhone, or with facetime:true a FaceTime audio call. Waits for the owner's yes.",
      { to: z.string(), facetime: z.boolean().optional() },
      guard(async (a) => text(await placeCall(a.to, a.facetime === true)))),
    tool("start_task", "Run a longer job in the background while the owner gets on with things; they hear when it's done. kind code runs a full Claude Code session in a project (folder: a path, or a project name under ~/Code), for building, fixing and reviewing code. kind general is research, comparison or writing.",
      { title: z.string().describe("A few words"), prompt: z.string().describe("The complete instructions"), kind: z.enum(["code", "general"]), folder: z.string().optional() },
      guard(async (a) => text(startJob(a.title, a.prompt, a.kind, a.folder)))),
    tool("tasks", "The background tasks: which are running, and the results of finished ones.", {},
      guard(async () => text(listJobs()))),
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
  Grep: "Searching files", camera: "Looking through the camera", timer: "Setting a timer", show: "Making a card", remember: "Remembering", forget: "Forgetting", remind: "Setting a reminder", location: "Finding where you are", undo: "Undoing", message: "Texting", call: "Calling", start_task: "Starting a task", tasks: "Checking tasks", WebSearch: "Searching the web", WebFetch: "Reading a page",
};

// ---------------------------------------------------------------------------------------------------------------
// Texts and calls, through Messages and the iPhone. The policy holds both for the owner's yes.

function osa(script: string, ...args: string[]): Promise<string> {
  return new Promise((resolve, reject) => execFile("osascript", ["-e", script, ...args], { timeout: 20_000 }, (e, out, err) => (e ? reject(new Error(String(err || e.message).trim())) : resolve(String(out).trim()))));
}

/** A contact's name → their number or email (mobile first). A number or email passes through. */
async function handleFor(to: string): Promise<string> {
  if (/^\+?[\d\s().-]{7,}$/.test(to) || /@/.test(to)) return to.replace(/[\s().-]/g, "");
  const found = await osa(`on run argv
  tell application "Contacts"
    set ps to (every person whose name contains (item 1 of argv))
    if ps is {} then return ""
    set p to item 1 of ps
    repeat with ph in phones of p
      if label of ph contains "mobile" or label of ph contains "iPhone" then return value of ph
    end repeat
    if (count of phones of p) > 0 then return value of phone 1 of p
    if (count of emails of p) > 0 then return value of email 1 of p
    return ""
  end tell
end run`, to);
  if (!found) throw new Error(`No contact named ${to}.`);
  return found.replace(/[\s().-]/g, "");
}

async function sendText(to: string, body: string): Promise<string> {
  const handle = await handleFor(to);
  for (const service of ["iMessage", "SMS", "RCS"]) {
    try {
      await osa(`on run argv
  tell application "Messages"
    set s to 1st account whose service type = ${service}
    send (item 2 of argv) to participant (item 1 of argv) of s
  end tell
end run`, handle, body);
      return `Sent to ${to} by ${service}.`;
    } catch { /* try the next service */ }
  }
  throw new Error(`Messages couldn't send to ${to}.`);
}

async function placeCall(to: string, facetime: boolean): Promise<string> {
  const handle = await handleFor(to);
  await new Promise<void>((resolve, reject) => execFile("open", [`${facetime ? "facetime-audio" : "tel"}://${encodeURIComponent(handle)}`], (e) => (e ? reject(e) : resolve())));
  return `Calling ${to}${facetime ? " on FaceTime" : " through the iPhone"}. The Mac may show a Call button to press.`;
}

// ---------------------------------------------------------------------------------------------------------------
// Background tasks: each its own Claude session, so the notch stays free. Coding tasks are full Claude Code
// sessions in the project (its CLAUDE.md and settings apply); they appear in Claude Code's history too.

type Job = { id: string; title: string; kind: "code" | "general"; folder: string; started: number; state: "running" | "done" | "failed"; result: string };
const jobs: Job[] = [];
const TASK_NOTE = `\n\nYou are running in the background for the owner, who isn't watching. Finish the whole job without asking questions; make sensible choices and note them. Anything that needs their yes (sending, deleting, pushing, paying) is refused here: skip it and list it as left for them. Don't commit or push unless the instructions say to. End with a short summary of what you did and what's left, in plain sentences.`;

function projectFolder(folder?: string): string {
  const home = homedir();
  if (!folder) return home;
  const raw = folder.replace(/^~(?=\/|$)/, home);
  const candidates = raw.startsWith("/") ? [raw] : [join(home, "Code/personal", raw), join(home, "Code", raw), join(home, "Developer/projects", raw), join(home, raw)];
  const hit = candidates.find((c) => { try { return statSync(c).isDirectory(); } catch { return false; } });
  if (!hit) throw new Error(`No project folder called ${folder}.`);
  if (/\/Code\/nectar(\/|$)/i.test(hit)) throw new Error("Work projects stay out of Shua.");
  return hit;
}

function startJob(title: string, prompt: string, kind: "code" | "general", folder?: string): string {
  const job: Job = { id: Math.random().toString(36).slice(2, 8), title, kind, folder: projectFolder(kind === "code" ? folder : folder ?? undefined), started: Date.now(), state: "running", result: "" };
  if (kind === "code" && !existsSync(join(job.folder, ".git")) && job.folder === homedir()) throw new Error("Which project? Give a folder or project name for a coding task.");
  jobs.push(job);
  void runJob(job, prompt);
  log(`task ${job.id} started: ${title} (${kind}) in ${job.folder}`);
  return `Started "${title}" in the background${kind === "code" ? ` in ${job.folder.replace(homedir(), "~")}` : ""}.`;
}

function listJobs(): string {
  if (!jobs.length) return "No background tasks yet.";
  return jobs.slice(-8).map((j) => `${j.title} (${j.kind}): ${j.state}, started ${Math.round((Date.now() - j.started) / 60000)} min ago${j.result ? `. Result: ${j.result.slice(0, 1200)}` : ""}`).join("\n");
}

async function runJob(job: Job, prompt: string) {
  const env: Record<string, string> = { ...process.env } as Record<string, string>;
  env.CLAUDE_CONFIG_DIR = brain.configDir;
  env.MCP_CONNECTION_NONBLOCKING = "true";
  delete env.ANTHROPIC_API_KEY;
  const decide = async (name: string, input: Record<string, unknown>): Promise<PermissionResult> => {
    const v = judge(name, input);
    if (v.kind === "allow") return { behavior: "allow", updatedInput: input };
    return { behavior: "deny", message: v.kind === "deny" ? v.reason : `Running in the background, so "${v.reason}" is left for the owner. Skip it and say so in your summary.` };
  };
  try {
    const q = query({
      prompt,
      options: {
        model: MODEL,
        effort: "medium",
        systemPrompt: job.kind === "code" ? { type: "preset", preset: "claude_code", append: TASK_NOTE } : system() + TASK_NOTE,
        settingSources: job.kind === "code" ? ["project"] : [],
        strictMcpConfig: false,
        mcpServers: { ...netshua() },
        cwd: job.folder,
        env,
        pathToClaudeCodeExecutable: CLAUDE,
        permissionMode: "default",
        maxTurns: 120,
        disallowedTools: ["AskUserQuestion", "ExitPlanMode"],
        canUseTool: (name, input) => decide(name, input),
        hooks: {
          PreToolUse: [{
            hooks: [async (input) => {
              if (input.hook_event_name !== "PreToolUse") return {};
              const v = judge(input.tool_name, (input.tool_input ?? {}) as Record<string, unknown>);
              if (v.kind !== "deny") return {};
              return { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: v.reason } };
            }],
          }],
        },
      },
    });
    for await (const m of q) {
      if (m.type === "result") job.result = m.subtype === "success" ? m.result : `It stopped early (${m.subtype}).`;
    }
    job.state = "done";
  } catch (e) {
    job.state = "failed";
    job.result = e instanceof Error ? e.message : String(e);
  }
  log(`task ${job.id} ${job.state} after ${Math.round((Date.now() - job.started) / 1000)} s`);
  const summary = job.result.replace(/[*_`#>]/g, "").split(/(?<=[.!?])\s/).slice(0, 2).join(" ").slice(0, 300);
  await act("notify", { title: job.title, text: job.state === "done" ? `${job.title} is done. ${summary}` : `${job.title} failed: ${summary}`, detail: job.result.slice(0, 4000) }).catch((e) => log("notify failed:", e));
}

class Conversation {
  private inbox: SDKUserMessage[] = [];
  private wake?: () => void;
  private q?: Query;
  private turn?: Turn;
  /** This turn came from the lock screen: only answers, web search, music and volume. */
  private locked = false;
  /** This turn came by text from the owner's phone: nothing that needs a yes can run, since they aren't at the Mac. */
  private remote = false;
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

  /** Starts a conversation; with `resume`, it picks up that earlier conversation (everything said so far). */
  start(resume?: string) {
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
        mcpServers: { mac, ...netshua() },
        includePartialMessages: true,
        ...(resume ? { resume } : {}),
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
              if (verdict.kind !== "deny") {
                // Files Shua writes can be put back: copy what's there first and tell the app ("undo that").
                if (/^(Write|Edit|MultiEdit)$/.test(input.tool_name) && typeof args.file_path === "string") {
                  const backup = backupBeforeWrite(args.file_path);
                  if (backup !== undefined) void act("undo_push", { path: args.file_path, backup }).catch(() => undefined);
                }
                return {};
              }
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
    if (this.remote) return { behavior: "deny", message: `This came by text, so "${verdict.reason}" waits until they're at the Mac to approve it with Touch ID. Say that in one sentence.` };
    const id = Math.random().toString(36).slice(2, 10);
    const detail = String(input.command ?? input.script ?? input.file_path ?? input.keys ?? input.action ?? (name.endsWith("message") ? input.text : undefined) ?? ([input.to, input.subject ?? input.summary ?? input.title].filter(Boolean).join(" · ") || "")).slice(0, 400);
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
    // The conversation comes along: its transcript is copied to the backup login, which resumes it, so Shua still
    // knows everything you'd talked about. (If it can't be copied, the question still goes, in a fresh conversation.)
    const carried = carrySession(CLAUDE_DIR, BACKUP_DIR, this.session);
    log(carried ? "conversation carried to the backup account" : "conversation not carried: starting fresh on the backup");
    this.start(carried ? this.session : undefined);
    this.ask(ask.content, turn, ask.locked, this.remote);
    this.lastAsk = { ...ask, retried: true };
    return true;
  }

  get account() { return this.dir === CLAUDE_DIR ? "main" : "backup"; }

  get busy() { return !!this.turn; }
  get warm() { return this.ready; }

  get configDir() { return this.dir; }

  ask(content: SDKUserMessage["message"]["content"], turn: Turn, locked = false, remote = false) {
    if (!this.q) this.start();
    this.turn = turn;
    this.locked = locked;
    this.remote = remote;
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

/** A question texted from the owner's phone: waits its turn, answers in plain text. */
async function askByText(said: string): Promise<string> {
  for (let i = 0; brain.busy && i < 360; i++) await new Promise((r) => setTimeout(r, 500));
  return new Promise((resolve) => {
    let reply = "";
    const context = `[${stamp()} · sent by TEXT from their iPhone or Watch (they may be away from the Mac, and can't see the notch or cards): answer in one to three short plain sentences; give links as plain URLs]`;
    const timeout = setTimeout(() => resolve(reply || "That took too long; try again at the Mac."), 5 * 60_000);
    brain.ask([{ type: "text", text: `${context}\n${said}` }] as SDKUserMessage["message"]["content"], {
      send: (e) => { if (e.type === "delta") reply += String(e.text ?? ""); if (e.type === "error") reply ||= `Sorry: ${e.message}`; },
      done: () => { clearTimeout(timeout); resolve(reply); },
    }, false, true);
  });
}
if (process.env.SHUA_TEXTS !== "0") watchTexts(askByText, log);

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
