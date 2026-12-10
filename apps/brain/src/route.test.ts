import { test } from "node:test";
import assert from "node:assert/strict";
import { isSimple, pickModel } from "./route.ts";

test("short self-contained questions are simple", () => {
  for (const text of ["What's 17 times 23?", "Explain what a mutex is in one sentence.", "Which app am I using right now?", "Describe what's on my screen in one sentence.", "How do you say thank you in Japanese?"]) {
    assert.equal(isSimple({ text }), true, text);
  }
});

test("anything that acts, researches or touches the owner's apps stays on the main model", () => {
  for (const text of ["Open Safari", "What's the weather in New York today?", "Who won the most recent Formula 1 race? latest", "Send Sam a text saying hi", "What's on my calendar?",
    "Fix the bug in this file", "Compare these two laptops", "Remind me at 5", "Turn that into a prompt", "Click the blue button and then type hello"]) {
    assert.equal(isSimple({ text }), false, text);
  }
});

test("context makes a question not simple", () => {
  assert.equal(isSimple({ text: "What is this?", files: 1 }), false);
  assert.equal(isSimple({ text: "What does this mean?", selection: true }), false);
  assert.equal(isSimple({ text: "x ".repeat(100) }), false);
  assert.equal(isSimple({ text: "hello", remote: true }), false);
});

test("routing is off without a fast model", () => {
  assert.equal(pickModel({ text: "What's 2 plus 2?" }, "main", undefined), "main");
  assert.equal(pickModel({ text: "What's 2 plus 2?" }, "main", "main"), "main");
  assert.equal(pickModel({ text: "What's 2 plus 2?" }, "main", "fast"), "fast");
  assert.equal(pickModel({ text: "Open Safari" }, "main", "fast"), "main");
});
