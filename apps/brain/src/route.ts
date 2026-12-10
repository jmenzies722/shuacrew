/**
 * Which model answers a question. Short, self-contained questions (a sum, a definition, "what's on my screen") go to
 * the fast model; anything that acts on the Mac, touches the owner's apps, needs research or reads like real work
 * stays on the main one. When unsure, the main model: a slow right answer beats a fast wrong one.
 */
const WORK = /\b(open|close|quit|click|type|press|scroll|drag|run|install|delete|remove|move|rename|copy|paste|send|text|email|mail|message|call|reply|draft|write|rewrite|edit|fix|build|code|deploy|commit|book|order|buy|pay|schedule|remind|calendar|meeting|inbox|notion|linear|drive|slack|file|folder|download|dock|desk|windows?|tidy|layout|undo|search|look up|find|research|compare|latest|newest|news|price|weather|score|today|tomorrow|tonight|yesterday|this week|plan|summari[sz]e|analy[sz]e|review|teach|lesson|quiz|learn|remember|forget|timer|task|background|prompt|formali[sz]e|step by step|and then|after that)\b/i;

export type RouteInput = { text: string; files?: number; selection?: boolean; locked?: boolean; remote?: boolean };

export function isSimple(q: RouteInput): boolean {
  const text = q.text.trim();
  if (!text || text.length > 140) return false;
  if (q.files || q.selection || q.remote) return false;
  if (text.split(/\s+/).length > 26) return false;
  if (/[\n;]/.test(text)) return false;
  return !WORK.test(text);
}

/** The model for this question: `fast` for simple ones when routing is on, otherwise `main`. */
export function pickModel(q: RouteInput, main: string, fast: string | undefined): string {
  if (!fast || fast === main) return main;
  return isSimple(q) ? fast : main;
}
