import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { forget, memories, remember } from "./memory.ts";

const file = () => join(mkdtempSync(join(tmpdir(), "shua-mem-")), "memory.md");

test("remembers, skips duplicates and keeps the file private", () => {
  const f = file();
  assert.match(remember("Prefers oat milk", undefined, f), /Remembered/);
  assert.equal(remember("prefers oat milk.", undefined, f), "Already known.");
  assert.deepEqual(memories(f), ["Prefers oat milk"]);
  assert.equal(statSync(f).mode & 0o777, 0o600);
});

test("replaces an older fact and forgets on request", () => {
  const f = file();
  remember("Lives in Austin", undefined, f);
  remember("Sister is Maya", undefined, f);
  remember("Lives in Denver", "lives in austin", f);
  assert.deepEqual(memories(f), ["Sister is Maya", "Lives in Denver"]);
  assert.equal(forget("maya", f), "Forgot 1 thing.");
  assert.equal(forget("nothing here", f), "Nothing like that was remembered.");
  assert.deepEqual(memories(f), ["Lives in Denver"]);
});
