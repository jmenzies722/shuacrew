import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, loadJobs, pickResumable, saveJobs, type Job } from "./tasks.ts";

const job = (over: Partial<Job>): Job => ({ id: "a1", title: "Fix login", kind: "code", folder: "/tmp/x", started: Date.now(), state: "running", result: "", ...over });

test("a task that was running when the brain stopped comes back interrupted, with its session", () => {
  const file = join(mkdtempSync(join(tmpdir(), "shua-tasks-")), "tasks.json");
  saveJobs(file, [job({ session: "s-1", prompt: "do it" }), job({ id: "b2", title: "Research", state: "done", result: "Found it." })]);
  assert.equal(statSync(file).mode & 0o777, 0o600);
  const back = loadJobs(file);
  assert.equal(back[0].state, "interrupted"); assert.equal(back[0].session, "s-1"); assert.equal(back[0].prompt, "do it");
  assert.equal(back[1].state, "done");
});

test("a missing or broken file is just no tasks", () => {
  assert.deepEqual(loadJobs("/nonexistent/tasks.json"), []);
});

test("resume picks the named task, else the newest unfinished one, never a finished or running one", () => {
  const jobs = [job({ id: "a", title: "Fix login", state: "interrupted" }), job({ id: "b", title: "Write docs", state: "failed" }), job({ id: "c", title: "Research", state: "done" }), job({ id: "d", title: "Build", state: "running" })];
  assert.equal(pickResumable(jobs)?.id, "b");
  assert.equal(pickResumable(jobs, "login")?.id, "a");
  assert.equal(pickResumable(jobs, "a")?.id, "a");
  assert.equal(pickResumable(jobs, "research"), undefined);
  assert.match(describe(jobs[0]), /interrupted \(can be resumed\)/);
});
