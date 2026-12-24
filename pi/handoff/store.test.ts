import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

import { HISTORY_LIMIT, projectDir, pruneHistory, readCurrent, updateCurrent, writeHandoff } from "./store.ts";

const root = mkdtempSync(join(tmpdir(), "pi-handoff-store-"));
const carried = { userMessages: [], omittedMessages: 0, modifiedFiles: [], readFiles: [], sessions: [] };
const state = (second: number) => ({
  status: "in-progress" as const, goal: `g${second}`, carried, settings: [],
  created: new Date(Date.UTC(2026, 0, 1, 0, 0, second)).toISOString(),
});
const mode = (path: string) => (statSync(path).mode & 0o777).toString(8);
let count = 0;
const freshDir = () => join(root, `${count++}`, "pi-handoff", "project");

test("each project has its own directory outside the project", () => {
  const env = { XDG_STATE_HOME: "/state" };
  assert.match(projectDir("/work/a b", env), /^\/state\/pi-handoff\/a_b-[0-9a-f]{12}$/);
  assert.notEqual(projectDir("/work/app", env), projectDir("/other/app", env));
  assert.ok(projectDir("/work/app", {}).startsWith(join(homedir(), ".local", "state", "pi-handoff")));
  // The specification says to ignore a relative value.
  assert.equal(projectDir("/work/app", { XDG_STATE_HOME: "state" }), projectDir("/work/app", {}));

  mkdirSync(join(root, "real"));
  symlinkSync(join(root, "real"), join(root, "link"));
  assert.equal(projectDir(join(root, "link"), env), projectDir(join(root, "real"), env));
});

test("only the owner can read a handoff, whatever was there before", () => {
  const dir = freshDir();
  mkdirSync(dir, { recursive: true });
  chmodSync(dir, 0o755);
  chmodSync(join(dir, ".."), 0o755);
  const { state: current } = writeHandoff(dir, "notes", state(1));
  assert.equal(mode(dir), "700");
  assert.equal(mode(join(dir, "..")), "700");
  assert.equal(mode(current.file), "600");
  assert.equal(mode(join(dir, "current.json")), "600");
  assert.equal(readFileSync(current.file, "utf8"), "notes");
});

test("a rollback restores the handoff before it", () => {
  const dir = freshDir();
  const first = writeHandoff(dir, "one", state(1));
  const second = writeHandoff(dir, "two", state(2));
  assert.equal(readCurrent(dir)?.id, second.state.id);
  second.rollback();
  assert.equal(readCurrent(dir)?.id, first.state.id);
  first.rollback();
  assert.equal(readCurrent(dir), undefined);
  assert.deepEqual(readdirSync(dir), []);
});

test("a write error leaves the handoff before it in place", () => {
  const dir = freshDir();
  const first = writeHandoff(dir, "one", state(1));
  chmodSync(first.state.file, 0o600);
  mkdirSync(join(dir, `current.json.${process.pid}.tmp`));
  assert.throws(() => writeHandoff(dir, "two", state(2)));
  assert.equal(readCurrent(dir)?.id, first.state.id);
  assert.equal(readdirSync(dir).filter((name) => name.endsWith(".md")).length, 1);
});

test("updates only touch the handoff they are meant for", () => {
  const dir = freshDir();
  const first = writeHandoff(dir, "one", state(1)).state;
  updateCurrent(dir, first.id, { status: "finished", successor: "/s/b.jsonl" });
  assert.equal(readCurrent(dir)?.status, "finished");
  const second = writeHandoff(dir, "two", state(2)).state;
  updateCurrent(dir, first.id, { status: "finished" });
  assert.equal(readCurrent(dir)?.id, second.id);
  assert.equal(readCurrent(dir)?.status, "in-progress");
  assert.equal(readCurrent(dir)?.successor, undefined);
});

test("the history keeps the latest handoffs", () => {
  const dir = freshDir();
  const all = Array.from({ length: HISTORY_LIMIT + 3 }, (_, second) => writeHandoff(dir, "x", state(second)).state);
  pruneHistory(dir);
  assert.deepEqual(all.map(({ file }) => existsSync(file)), all.map((_, index) => index >= 3));
});

test("an unreadable or missing current handoff counts as none", () => {
  const dir = freshDir();
  assert.equal(readCurrent(dir), undefined);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "current.json"), "{");
  assert.equal(readCurrent(dir), undefined);
  writeFileSync(join(dir, "current.json"), JSON.stringify({ id: "x", file: join(dir, "gone.md") }));
  assert.equal(readCurrent(dir), undefined);
});
