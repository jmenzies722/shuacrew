import { test } from "node:test";
import assert from "node:assert/strict";
import { StepScanner, StreamBook, StreamedBatch, canonical, stepLines, type Step } from "./stream-steps.ts";

const json = JSON.stringify({ steps: [{ do: "open", target: "Mail" }, { do: "click", label: "New {Message}", expect: "To:" }, { do: "type", text: "he said \"hi\" }]" }], summary: false });

test("steps come out one by one as the input streams in, in any chunk sizes", () => {
  for (const size of [1, 3, 7, 50, json.length]) {
    const s = new StepScanner();
    const got: Step[] = [];
    for (let i = 0; i < json.length; i += size) got.push(...s.feed(json.slice(i, i + size)));
    assert.deepEqual(got, JSON.parse(json).steps, `chunk ${size}`);
  }
});

test("a step is handed over the moment its object closes, before the rest exists", () => {
  const s = new StepScanner();
  assert.deepEqual(s.feed('{"steps":[{"do":"key","keys":"cmd+t"}'), [{ do: "key", keys: "cmd+t" }]);
  assert.deepEqual(s.feed(',{"do":"type","te'), []);
  assert.deepEqual(s.feed('xt":"a"}]}'), [{ do: "type", text: "a" }]);
});

test("objects outside steps are ignored", () => {
  const s = new StepScanner();
  assert.deepEqual(s.feed('{"other":[{"do":"click"}],"steps":[{"do":"wait","ms":5}]}'), [{ do: "wait", ms: 5 }]);
});

test("step lines are renumbered after earlier ones", () => {
  assert.deepEqual(stepLines("All steps ran in 0.3 s.\n1. click “Send”: done\nStopped here: steps 2-3 were not run.", 4),
    ["5. click “Send”: done", "Stopped here: steps 6-7 were not run."]);
  assert.deepEqual(stepLines("Not all steps ran in 0.1 s.\nStep 1+: not run, the owner took over.", 2), ["Step 3+: not run, the owner took over."]);
});

const reply = (n: string, ok = true) => ({ ok, message: `${ok ? "All steps ran" : "Not all steps ran"} in 0.1 s.\n1. ${n}: ${ok ? "done" : "failed"}` });

test("allowed steps run in order; the first risky one ends the streaming", async () => {
  const ran: string[] = [];
  const firsts: boolean[] = [];
  const b = new StreamedBatch(async (steps, first) => { ran.push(String(steps[0].label)); firsts.push(first); return reply(String(steps[0].label)); },
    (st) => st.label !== "Send");
  b.add({ do: "click", label: "Compose" });
  b.add({ do: "click", label: "To" });
  b.add({ do: "click", label: "Send" });
  b.add({ do: "click", label: "After" });
  b.written();
  await b.settled();
  assert.deepEqual(ran, ["Compose", "To"]);
  assert.deepEqual(firsts, [true, false]);
  assert.equal(b.ran, 2);
  assert.equal(b.ok, true);
  assert.deepEqual(b.lines, ["1. Compose: done", "2. To: done"]);
});

test("a failed step stops the rest", async () => {
  const ran: string[] = [];
  const b = new StreamedBatch(async (steps) => { ran.push(String(steps[0].label)); return reply(String(steps[0].label), steps[0].label !== "B"); }, () => true);
  for (const l of ["A", "B", "C"]) b.add({ do: "click", label: l });
  await b.settled();
  assert.deepEqual(ran, ["A", "B"]);
  assert.equal(b.ok, false);
  assert.equal(b.ran, 2);
});

test("stopping the turn stops steps not yet run", async () => {
  let release!: () => void;
  const gate = new Promise<void>((r) => (release = r));
  const ran: string[] = [];
  const b = new StreamedBatch(async (steps) => { ran.push(String(steps[0].label)); await gate; return reply("x"); }, () => true);
  b.add({ do: "click", label: "A" });
  b.add({ do: "click", label: "B" });
  await new Promise((r) => setTimeout(r, 0)); // A is under way
  b.cancel();
  release();
  await b.settled();
  assert.deepEqual(ran, ["A"]);
  assert.equal(b.ok, false);
});

test("the handler claims its own stream by matching steps; older unclaimed ones are dropped", () => {
  const book = new StreamBook();
  const noop = async () => reply("x");
  const old = new StreamedBatch(noop, () => false); old.add({ do: "click", label: "Old" });
  const mine = new StreamedBatch(noop, () => false); mine.add({ do: "type", text: "hi" });
  book.add(old); book.add(mine);
  assert.equal(book.claim([{ do: "type", text: "hi" }, { do: "key", keys: "return" }]), mine);
  assert.equal(book.claim([{ do: "click", label: "Old" }]), undefined);
  assert.equal(canonical({ do: "type", text: "hi", extra: 1 }), canonical({ text: "hi", do: "type" }));
});
