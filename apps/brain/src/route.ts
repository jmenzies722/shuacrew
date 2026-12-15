/**
 * Which model answers a question. Short, self-contained questions (a sum, a definition, "what's on my screen") go to
 * the fast model; anything that acts on the Mac, touches the owner's apps, needs research or reads like real work
 * stays on the main one. When unsure, the main model: a slow right answer beats a fast wrong one.
 */
const WORK = /\b(open|close|quit|click|type|press|scroll|drag|run|install|delete|remove|move|rename|copy|paste|send|text|email|mail|message|call|reply|draft|write|rewrite|edit|fix|build|code|deploy|commit|book|order|buy|pay|schedule|remind|calendar|meeting|inbox|notion|linear|drive|slack|file|folder|download|dock|desk|windows?|tidy|layout|undo|search|look up|find|research|compare|latest|newest|news|price|weather|score|today|tomorrow|tonight|yesterday|this week|plan|summari[sz]e|analy[sz]e|review|teach|lesson|quiz|learn|remember|forget|timer|task|background|prompt|formali[sz]e|step by step|and then|after that|play|album|song|playlist|artist|new|recent|released?)\b/i;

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

/** Auto mode: how much thinking a question deserves. */
export type Tier = "quick" | "work" | "deep";
export type Effort = "low" | "medium" | "high";
export type Route = { tier: Tier; model: string; effort: Effort };

const DEEP = /\b(think (hard|deeply|carefully|it through)|deep dive|in depth|thorough(ly)?|step by step plan|architect(ure)?|design (a|an|the|my)|strategy|trade-?offs?|pros and cons|compare .+ (and|vs\.?|versus|with) |root cause|debug|investigate|diagnos|audit|review (my|this|the) (code|plan|contract|design|pr)|refactor|migrat|prove|derive|analy[sz]e|research|business plan|roadmap|write (a|an|the) (report|proposal|spec|essay))\b/i;

/** quick: short and self-contained. deep: asks for careful thought, or is long. work: everything else. */
export function tier(q: RouteInput): Tier {
  const text = q.text.trim();
  if (q.locked) return isSimple(q) ? "quick" : "work"; // the lock screen only answers: never the slow path
  if (DEEP.test(text) || text.length > 700 || (q.files ?? 0) >= 3) return "deep";
  return isSimple(q) ? "quick" : "work";
}

/**
 * The model and effort for this question. Auto off: the main model at the chosen effort (the old fast-model switch
 * still applies if one is set). Auto on: quick asks take the fast model (or the main one) at low effort, work stays on
 * the main model at the chosen effort, and deep asks take the deep model (or the main one) at high effort.
 */
export function pickRoute(q: RouteInput, cfg: { main: string; fast?: string; deep?: string; effort: Effort; auto: boolean }): Route {
  const t = tier(q);
  if (!cfg.auto) return { tier: t, model: pickModel(q, cfg.main, cfg.fast), effort: cfg.effort };
  // Owner, 2026-12-15: "research based and smart". A short ask isn't a simple one ("play Larry June's new album"
  // needs a search first), so quick asks no longer drop to low effort: they think as hard as any other.
  if (t === "quick") return { tier: t, model: cfg.fast || cfg.main, effort: cfg.effort };
  if (t === "deep") return { tier: t, model: cfg.deep || cfg.main, effort: "high" };
  return { tier: t, model: cfg.main, effort: cfg.effort };
}
