import { test } from "node:test";
import assert from "node:assert/strict";
import { completeMessage, dangling, parseComplete } from "./judge.ts";

test("a dangling last word means more is coming", () => {
  for (const w of ["open Safari and", "what's the weather in", "send an email to Ian saying", "remind me to call mom at", "hey can", "play the", "um", "open Notes,", ""])
    assert.equal(dangling(w), true, w);
  for (const w of ["play my focus playlist", "summarize this", "turn it up", "what's on my calendar today?", "close all my Chrome tabs.", "tell me more", "turn it down please"])
    assert.equal(dangling(w), false, w);
});

test("the judge's one word is read either way", () => {
  assert.equal(parseComplete("done"), "done");
  assert.equal(parseComplete(" More."), "more");
  assert.equal(parseComplete("I think"), undefined);
});

test("the heard words go in as quoted data, cut to the last 400 characters", () => {
  const m = completeMessage("x".repeat(500) + " end");
  assert.ok(m.startsWith("[complete]"));
  assert.ok(m.includes('"""') && m.length < 900);
});
