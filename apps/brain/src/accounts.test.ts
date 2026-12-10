import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { carrySession } from "./accounts.ts";

test("carries a conversation to the other login", () => {
  const a = mkdtempSync(join(tmpdir(), "acct-a-")), b = mkdtempSync(join(tmpdir(), "acct-b-"));
  mkdirSync(join(a, "projects", "-Users-me"), { recursive: true });
  writeFileSync(join(a, "projects", "-Users-me", "abc-123.jsonl"), '{"said":"hi"}\n');
  assert.equal(carrySession(a, b, "abc-123"), true);
  assert.equal(readFileSync(join(b, "projects", "-Users-me", "abc-123.jsonl"), "utf8"), '{"said":"hi"}\n');
});

test("no transcript, or a strange id: nothing carried", () => {
  const a = mkdtempSync(join(tmpdir(), "acct-a-")), b = mkdtempSync(join(tmpdir(), "acct-b-"));
  assert.equal(carrySession(a, b, "missing"), false);
  assert.equal(carrySession(a, b, "../../etc/passwd"), false);
  assert.equal(carrySession(a, b, ""), false);
});
