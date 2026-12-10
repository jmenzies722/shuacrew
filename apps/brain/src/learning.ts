import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

/**
 * Shua as a coach: what the owner is learning (paths of lessons), how quizzes went, what's due for revision (spaced:
 * a right answer comes back later each time, a wrong one tomorrow) and the work they're proud of. One JSON file,
 * ~/.shuacrew/learning.json (0600), read and written only here.
 */
export const LEARNING_FILE = join(process.env.SHUACREW_HOME ?? join(homedir(), ".shuacrew"), "learning.json");

type Lesson = { title: string; done: boolean; score?: number; at?: string };
type Path = { id: string; goal: string; level: string; started: string; lessons: Lesson[] };
type Review = { topic: string; question: string; answer: string; due: string; days: number };
type Quiz = { topic: string; correct: boolean; at: string };
type Work = { title: string; where: string; note: string; at: string };
export type Learning = { paths: Path[]; reviews: Review[]; quizzes: Quiz[]; portfolio: Work[] };

const empty = (): Learning => ({ paths: [], reviews: [], quizzes: [], portfolio: [] });
const day = 86_400_000;

export function load(file = LEARNING_FILE): Learning {
  try { return { ...empty(), ...JSON.parse(readFileSync(file, "utf8")) }; } catch { return empty(); }
}

function save(l: Learning, file: string) {
  if (!existsSync(dirname(file))) mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
  writeFileSync(file, JSON.stringify(l, null, 2), { mode: 0o600 });
}

function findPath(l: Learning, id?: string): Path | undefined {
  if (!id) return l.paths.at(-1);
  const q = id.toLowerCase();
  return l.paths.find((p) => p.id === id) ?? l.paths.find((p) => p.goal.toLowerCase().includes(q));
}

export type LearnArgs = {
  action: "start_path" | "lesson_done" | "quiz" | "add_review" | "review_done" | "due" | "progress" | "portfolio_add";
  path?: string; goal?: string; level?: string; lessons?: string[]; lesson?: number; score?: number;
  topic?: string; question?: string; answer?: string; correct?: boolean; title?: string; where?: string; note?: string;
};

/** Does one learning action and says what happened, in a line or a short list Shua can read back. */
export function learn(a: LearnArgs, now = new Date(), file = LEARNING_FILE): string {
  const l = load(file);
  const iso = now.toISOString();
  switch (a.action) {
    case "start_path": {
      const lessons = (a.lessons ?? []).map((t) => t.trim()).filter(Boolean).slice(0, 30);
      if (!a.goal || lessons.length < 2) return "A path needs a goal and at least two lessons.";
      const id = Math.random().toString(36).slice(2, 7);
      l.paths.push({ id, goal: a.goal, level: a.level ?? "beginner", started: iso, lessons: lessons.map((title) => ({ title, done: false })) });
      save(l, file);
      return `Path "${a.goal}" saved with ${lessons.length} lessons (id ${id}). First: ${lessons[0]}.`;
    }
    case "lesson_done": {
      const p = findPath(l, a.path);
      if (!p) return "There's no learning path yet.";
      const i = a.lesson ?? p.lessons.findIndex((x) => !x.done);
      if (i < 0 || i >= p.lessons.length) return `All ${p.lessons.length} lessons of "${p.goal}" are done.`;
      p.lessons[i] = { ...p.lessons[i], done: true, score: a.score, at: iso };
      save(l, file);
      const next = p.lessons.find((x) => !x.done);
      const done = p.lessons.filter((x) => x.done).length;
      return `Lesson ${i + 1} done (${done}/${p.lessons.length}).${next ? ` Next: ${next.title}.` : ` That finishes "${p.goal}".`}`;
    }
    case "quiz": {
      if (!a.topic || a.correct === undefined) return "A quiz result needs a topic and whether it was right.";
      l.quizzes.push({ topic: a.topic, correct: a.correct, at: iso });
      if (l.quizzes.length > 500) l.quizzes = l.quizzes.slice(-500);
      // A miss comes back tomorrow as revision.
      if (!a.correct && a.question) l.reviews.push({ topic: a.topic, question: a.question, answer: a.answer ?? "", due: new Date(now.getTime() + day).toISOString(), days: 1 });
      save(l, file);
      return a.correct ? "Noted: right." : "Noted: missed. It'll come back for revision tomorrow.";
    }
    case "add_review": {
      if (!a.topic || !a.question) return "A revision card needs a topic and a question.";
      l.reviews.push({ topic: a.topic, question: a.question, answer: a.answer ?? "", due: new Date(now.getTime() + day).toISOString(), days: 1 });
      save(l, file);
      return "Added to revision, first due tomorrow.";
    }
    case "review_done": {
      const r = l.reviews.find((x) => x.question === a.question) ?? l.reviews.filter((x) => new Date(x.due) <= now)[0];
      if (!r) return "Nothing is due for revision.";
      r.days = a.correct ? Math.min(120, Math.round(r.days * 2.5)) : 1;
      r.due = new Date(now.getTime() + r.days * day).toISOString();
      save(l, file);
      return `Next time for that one: in ${r.days} day${r.days === 1 ? "" : "s"}.`;
    }
    case "due": {
      const due = l.reviews.filter((x) => new Date(x.due) <= now);
      if (!due.length) return "Nothing is due for revision.";
      return `${due.length} due:\n` + due.slice(0, 10).map((r) => `- [${r.topic}] ${r.question} (answer: ${r.answer})`).join("\n");
    }
    case "portfolio_add": {
      if (!a.title) return "Portfolio entries need a title.";
      l.portfolio.push({ title: a.title, where: a.where ?? "", note: a.note ?? "", at: iso });
      save(l, file);
      return `Added "${a.title}" to the portfolio (${l.portfolio.length} pieces).`;
    }
    case "progress":
    default:
      return progress(l, now);
  }
}

/** The skill map: each path's progress, quiz accuracy by topic this week and overall, revision due, portfolio size. */
export function progress(l: Learning, now = new Date()): string {
  if (!l.paths.length && !l.quizzes.length) return "Nothing learned with Shua yet.";
  const lines: string[] = [];
  for (const p of l.paths) {
    const done = p.lessons.filter((x) => x.done).length;
    const next = p.lessons.find((x) => !x.done);
    lines.push(`Path "${p.goal}" (${p.level}): ${done}/${p.lessons.length} lessons${next ? `, next: ${next.title}` : ", finished"}.`);
  }
  const week = l.quizzes.filter((q) => now.getTime() - new Date(q.at).getTime() < 7 * day);
  const byTopic = new Map<string, { right: number; all: number }>();
  for (const q of l.quizzes) {
    const t = byTopic.get(q.topic) ?? { right: 0, all: 0 };
    t.all++; if (q.correct) t.right++;
    byTopic.set(q.topic, t);
  }
  if (byTopic.size) lines.push("Quiz accuracy: " + [...byTopic].map(([t, s]) => `${t} ${Math.round((100 * s.right) / s.all)}% of ${s.all}`).join("; ") + ".");
  if (week.length) lines.push(`This week: ${week.length} quiz answers, ${week.filter((q) => q.correct).length} right.`);
  const due = l.reviews.filter((x) => new Date(x.due) <= now).length;
  lines.push(`Revision due: ${due}. Portfolio: ${l.portfolio.length} piece${l.portfolio.length === 1 ? "" : "s"}.`);
  return lines.join("\n");
}
