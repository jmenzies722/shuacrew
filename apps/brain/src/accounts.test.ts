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

import { accountLines, accountName, connectorAccounts, findAccount } from "./accounts.ts";

test("account names are short and sayable", () => {
  assert.equal(accountName("Brazework's Organization", "a@b.com", "/x/.claude-bwpro"), "Brazework");
  assert.equal(accountName("", "sam@brazework.com", "/x/3"), "Brazework");
  assert.equal(accountName("sam@gmail.com", "sam@gmail.com", "/x/.shuacrew/claude-accounts/3"), "Account 3");
});

test("work logins are left out, names are unique, signed-out logins skipped", () => {
  const who: Record<string, { org?: string; email?: string }> = {
    "/h/.claude-bwpro": { org: "Brazework's Organization" },
    "/h/.shuacrew/claude-accounts/3": { org: "Brazework" },
    "/h/.claude-nectar": { org: "Nectar" },
    "/h/.shuacrew/claude-accounts/5": { org: "Nectar Inc", email: "x@nectar.com" },
  };
  const got = connectorAccounts([...Object.keys(who), "/h/.shuacrew/claude-accounts/9"], (d) => who[d]);
  assert.deepEqual(got.map((a) => a.name), ["Brazework", "Brazework 2"]);
});

test("finding an account by what was said", () => {
  const list = [
    { name: "Brazework", dir: "/h/.claude-bwpro", connectors: ["Notion", "Linear"] },
    { name: "Brazework 2", dir: "/h/.shuacrew/claude-accounts/3", connectors: ["Slack"] },
  ];
  assert.equal(findAccount(list, "brazework 2")?.dir, "/h/.shuacrew/claude-accounts/3");
  assert.equal(findAccount(list, "Brazework")?.dir, "/h/.claude-bwpro");
  assert.equal(findAccount(list, "slack")?.name, "Brazework 2");
  assert.equal(findAccount(list, "nope"), undefined);
  assert.equal(findAccount([list[0]], "")?.name, "Brazework");
  assert.match(accountLines(list), /Brazework: Notion, Linear/);
});
