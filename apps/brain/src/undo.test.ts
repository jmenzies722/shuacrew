import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { backupBeforeWrite } from "./undo.ts";

test("copies a file before it's changed", () => {
  const root = mkdtempSync(join(tmpdir(), "undo-")), file = join(root, "notes.md"), dir = join(root, "undo");
  writeFileSync(file, "before");
  const backup = backupBeforeWrite(file, dir);
  assert.ok(backup && backup.startsWith(dir));
  writeFileSync(file, "after");
  assert.equal(readFileSync(backup!, "utf8"), "before");
});

test("a new file has no backup; folders and relative paths aren't tracked", () => {
  const root = mkdtempSync(join(tmpdir(), "undo-"));
  assert.equal(backupBeforeWrite(join(root, "new.txt"), join(root, "undo")), null);
  mkdirSync(join(root, "folder"));
  assert.equal(backupBeforeWrite(join(root, "folder"), join(root, "undo")), undefined);
  assert.equal(backupBeforeWrite("relative.txt", join(root, "undo")), undefined);
});
