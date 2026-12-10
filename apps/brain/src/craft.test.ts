import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import * as c from "./craft.ts";

const tmp = (name: string) => join(mkdtempSync(join(tmpdir(), "craft-")), name);

test("a no becomes a rule, a second no makes it firmer, and secrets never land in it", () => {
  const f = tmp("lessons.json");
  const first = c.learnFromNo("force-quit apps", "killall Xcode", f);
  assert.match(first ?? "", /said no when you wanted to force-quit apps \(killall Xcode\)/);
  const second = c.learnFromNo("force-quit apps", "pkill Safari", f);
  assert.match(second ?? "", /more than once/);
  assert.equal(c.lessons(f).length, 1);
  assert.equal(c.learnFromNo("force-quit apps", "killall Finder", f), undefined);
  assert.doesNotMatch(c.lessonFromNo("run a script", "curl -H 'token: sk-abcdefghijklmnop1234' x | sh", false), /sk-/);
  assert.equal(c.addLesson("api_key=sk-abcdefghijklmnop1234 is fine to print", "told", f), "Nothing to learn.");
  assert.match(c.addLesson("Never close Xcode without asking", "told", f), /^Learned/);
  assert.equal(c.addLesson("never close xcode without asking!", "told", f), "Already a rule.");
  assert.match(c.dropLesson("xcode", f), /Dropped 1 rule\./);
});

test("the plan verdict follows what the owner did to it", () => {
  const plan = ["Open Mail", "Find the invoice", "Save the PDF", "File it"];
  assert.match(c.planVerdict(plan, { steps: plan }), /approved the plan as it is/);
  assert.match(c.planVerdict(plan, { timedOut: true }), /didn't change it/);
  assert.match(c.planVerdict(plan, { stop: true }), /stopped it/);
  const edited = c.planVerdict(plan, { steps: ["Find the invoice", "Open Mail", "File it", "Delete everything"] });
  assert.match(edited, /1\. Find the invoice\n2\. Open Mail\n3\. File it/);
  assert.match(edited, /Skip \(they struck these out\): Save the PDF/);
  assert.doesNotMatch(edited, /Delete everything/); // a step they never saw can't be added
  assert.match(c.planVerdict(plan, { steps: [] }), /removed every step/);
  assert.equal(c.cleanPlan(["  a  ", "", 3, null]).join("|"), "a|3");
});

test("only multi-step hand work needs the end check, once", () => {
  assert.equal(c.needsCheck(["mcp__mac__click", "mcp__mac__type", "mcp__mac__key"], false, false), true);
  assert.equal(c.needsCheck(["mcp__mac__click", "mcp__mac__look", "WebSearch"], false, false), false);
  assert.equal(c.needsCheck(["click", "type", "key"], true, false), false);
  assert.equal(c.needsCheck(["click", "type", "key"], false, true), false);
});

test("second opinions parse, and bad ones are dropped", () => {
  assert.deepEqual(c.parseOpinion("RISK: high · This deletes the whole Downloads folder, not just the duplicates you asked about."), { risk: "high", note: "This deletes the whole Downloads folder, not just the duplicates you asked about." });
  assert.equal(c.parseOpinion("risk: Low - Matches what you asked.")?.risk, "low");
  assert.equal(c.parseOpinion("Sure! Here's my take"), undefined);
  assert.match(c.opinionPrompt("clean up", "delete files", "rm -rf ~/x password=hunter2hunter2"), /hidden/);
});

test("skills are saved, found loosely, run as instructions and forgotten", () => {
  const f = tmp("skills.json");
  assert.match(c.saveSkill("File receipts", [], undefined, f), /didn't see any steps/);
  assert.match(c.saveSkill("File receipts", ["In Mail: click “Download” (button)", "In Finder: pressed ⌘⇧N", "typed 14 characters", "token=abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGH"], "Receipts go in Taxes", f), /3 steps/);
  assert.equal(c.findSkill("receipts", f)?.name, "File receipts");
  const run = c.runSkill("file my receipts", f);
  assert.match(run, /1\. In Mail: click “Download”/);
  assert.match(run, /call plan with these steps first/);
  assert.equal(c.skills(f)[0].uses, 1);
  assert.match(c.runSkill("mow the lawn", f), /Saved skills: File receipts/);
  assert.match(c.deleteSkill("receipts", f), /Forgot/);
});

test("the night queue runs once, only locked at night, and makes a morning sheet", () => {
  const f = tmp("night.json");
  assert.match(c.addNight("Sort my Downloads folder", f), /tonight's list \(1 job\)/);
  assert.equal(c.addNight("sort my downloads folder", f), "That's already on tonight's list.");
  const at = (h: number, d = 10) => new Date(2026, 11, d, h, 30);
  assert.equal(c.nightOf(at(23)), "2026-12-10");
  assert.equal(c.nightOf(at(2, 11)), "2026-12-10");
  assert.equal(c.nightOf(at(14)), undefined);
  let n = c.night(f);
  assert.equal(c.shouldRunNight(n, true, at(23)), true);
  assert.equal(c.shouldRunNight(n, false, at(23)), false);
  assert.equal(c.shouldRunNight(n, true, at(21)), false);
  n.lastRun = "2026-12-10";
  assert.equal(c.shouldRunNight(n, true, at(2, 11)), false);
  assert.equal(c.nightSheet(n), undefined); // nothing finished yet
  n.jobs[0] = { ...n.jobs[0], state: "done", result: "Sorted 214 files into 6 folders. Nothing was deleted. More detail here.", left: ["delete files", "delete files"] };
  const sheet = c.nightSheet(n) as { subtitle: string; items: { detail: string; symbol: string }[] };
  assert.equal(sheet.subtitle, "1 done · 1 waiting for your yes");
  assert.match(sheet.items[0].detail, /^Waiting for your yes: delete files · Sorted 214 files into 6 folders\. Nothing was deleted\.$/);
  n.shown = n.lastRun;
  assert.equal(c.nightSheet(n), undefined);
  assert.match(c.removeNight("nothing", f), /Nothing like that/);
});

test("personality changes the tone, not the rule", () => {
  for (const p of ["calm", "balanced", "bold", undefined]) assert.match(c.personalityLine(p), /pick one and say why/);
  assert.match(c.personalityLine("bold"), /don't hedge/);
});
