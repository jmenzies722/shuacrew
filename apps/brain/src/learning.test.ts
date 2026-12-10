import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { learn, load } from "./learning.ts";

const fresh = () => join(mkdtempSync(join(tmpdir(), "learn-")), "learning.json");

test("a path moves lesson by lesson", () => {
  const f = fresh();
  assert.match(learn({ action: "start_path", goal: "SwiftUI", lessons: ["Views", "State", "Lists"] }, new Date(), f), /3 lessons/);
  assert.match(learn({ action: "lesson_done", score: 0.9 }, new Date(), f), /1\/3.*Next: State/);
  assert.match(learn({ action: "progress" }, new Date(), f), /SwiftUI.*1\/3.*next: State/);
});

test("a missed quiz comes back for revision tomorrow, then later each time it's right", () => {
  const f = fresh(), t0 = new Date("2026-12-10T10:00:00Z");
  learn({ action: "quiz", topic: "Swift", question: "What does @State do?", answer: "Owns view state", correct: false }, t0, f);
  assert.equal(learn({ action: "due" }, t0, f), "Nothing is due for revision.");
  const t1 = new Date(t0.getTime() + 86_400_000 + 1);
  assert.match(learn({ action: "due" }, t1, f), /1 due/);
  assert.match(learn({ action: "review_done", correct: true }, t1, f), /in 3 days/);
  assert.match(learn({ action: "review_done", question: "What does @State do?", correct: true }, t1, f), /in 8 days/);
  assert.match(learn({ action: "review_done", question: "What does @State do?", correct: false }, t1, f), /in 1 day/);
});

test("portfolio and refusals", () => {
  const f = fresh();
  assert.match(learn({ action: "portfolio_add", title: "Run tracker app", where: "~/Code/personal/runs" }, new Date(), f), /1 piece/);
  assert.equal(load(f).portfolio.length, 1);
  assert.match(learn({ action: "start_path", goal: "x", lessons: ["one"] }, new Date(), f), /at least two/);
  assert.match(learn({ action: "lesson_done" }, new Date(), f), /no learning path/);
});
