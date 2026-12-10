// Shua by text, from the iPhone, the Watch or glasses that read messages aloud: the owner texts themself (their own
// number's iMessage thread) and Shua answers in that thread. Only that thread is read: nobody else can reach Shua.
// Needs Full Disk Access for ShuaCrew (to read ~/Library/Messages/chat.db); replies are sent with Messages.

import { execFile } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";

/** Shua's replies start with this, so they're never read back as questions. */
export const MARK = "◆";
const DB = join(homedir(), "Library/Messages/chat.db");

/** The text of a message whose `text` column is empty: newer macOS keeps it in attributedBody (a typedstream). */
export function bodyText(blob: Uint8Array | null | undefined): string {
  if (!blob?.length) return "";
  const buf = Buffer.from(blob);
  const at = buf.indexOf("NSString");
  if (at < 0) return "";
  let i = buf.indexOf(0x2b, at + 8); // '+' introduces the string
  if (i < 0 || i > at + 16) return "";
  i += 1;
  let len = buf[i];
  if (len === 0x81) { len = buf.readUInt16LE(i + 1); i += 3; }
  else if (len === 0x82) { len = buf.readUIntLE(i + 1, 3); i += 4; }
  else { i += 1; }
  return buf.subarray(i, i + len).toString("utf8").trim();
}

type Self = { chat: number; handle: string };

/** The owner's own thread: the chat whose identifier is one of the Mac's own iMessage logins. */
function findSelf(db: DatabaseSync): Self | undefined {
  const logins = new Set((db.prepare("select distinct account_login as a from chat where account_login is not null").all() as Array<{ a: string }>)
    .map((r) => String(r.a).replace(/^[EP]:/, "")));
  const chats = db.prepare("select ROWID as id, chat_identifier as c from chat where service_name = 'iMessage'").all() as Array<{ id: number; c: string }>;
  const self = chats.filter((r) => logins.has(r.c)).sort((a, b) => (a.c.includes("@") ? 1 : 0) - (b.c.includes("@") ? 1 : 0))[0];
  return self ? { chat: Number(self.id), handle: self.c } : undefined;
}

export function send(handle: string, text: string): Promise<void> {
  const script = `on run argv
  tell application "Messages"
    set s to 1st account whose service type = iMessage
    send (item 2 of argv) to participant (item 1 of argv) of s
  end tell
end run`;
  return new Promise((resolve, reject) => execFile("osascript", ["-e", script, handle, text], { timeout: 20_000 }, (e) => (e ? reject(e) : resolve())));
}

/** Watch the owner's own thread; each new text there is asked, and the answer sent back. */
export function watchTexts(ask: (text: string) => Promise<string>, log: (...a: unknown[]) => void): { stop: () => void; handle?: string } {
  let db: DatabaseSync;
  try { db = new DatabaseSync(DB, { readOnly: true }); }
  catch (e) { log("texts: can't read Messages (give ShuaCrew Full Disk Access):", e instanceof Error ? e.message : e); return { stop() {} }; }
  const self = findSelf(db);
  if (!self) { log("texts: no thread with yourself found in Messages"); db.close(); return { stop() {} }; }
  const newest = db.prepare("select ifnull(max(ROWID), 0) as m from message").get() as { m: number };
  let last = Number(newest.m);
  // Each text to yourself is stored twice; the received copy (is_from_me = 0) is the one to answer.
  const next = db.prepare(`select m.ROWID as id, m.text as text, m.attributedBody as body from message m
    join chat_message_join j on j.message_id = m.ROWID where j.chat_id = ? and m.ROWID > ? and m.is_from_me = 0 order by m.ROWID`);
  let busy = false;
  const tick = async () => {
    if (busy) return;
    busy = true;
    try {
      for (const row of next.all(self.chat, last) as Array<{ id: number; text: string | null; body: Uint8Array | null }>) {
        last = Math.max(last, Number(row.id));
        const text = (row.text ?? bodyText(row.body)).replace(/\uFFFC/g, "").trim(); // attachments alone have no words
        if (!text || text.startsWith(MARK)) continue;
        log(`texts: asked (${text.length} chars)`);
        let reply: string;
        try { reply = (await ask(text)).trim() || "Done."; } catch (e) { reply = `Sorry, that didn't work: ${e instanceof Error ? e.message : e}`; }
        await send(self.handle, `${MARK} ${reply}`.slice(0, 4000)).catch((e) => log("texts: reply failed:", e instanceof Error ? e.message : e));
      }
    } catch (e) { log("texts: read failed:", e instanceof Error ? e.message : e); }
    busy = false;
  };
  const timer = setInterval(() => void tick(), 2500);
  timer.unref();
  log("texts: listening in your own Messages thread");
  return { stop: () => { clearInterval(timer); db.close(); }, handle: self.handle };
}
