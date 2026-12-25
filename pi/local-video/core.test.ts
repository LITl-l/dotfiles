import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";

import { formatClip, formatProgress, makeClip } from "./core.ts";

const clip = { id: "20261225-093105", path: "/v/20261225-093105.mp4", quality: "draft", width: 704, height: 384, frames: 124, fps: 24, seed: 7, took_s: 100 };

/** A stand-in for local-video that keeps its request beside itself. */
function fakeCommand(body: string) {
  const dir = mkdtempSync(join(tmpdir(), "pi-local-video-"));
  const command = join(dir, "local-video");
  writeFileSync(command, `#!${process.execPath}\nconst fs = require("node:fs"), dir = ${JSON.stringify(dir)};\nconst say = (e) => console.log(JSON.stringify(e));\n${body}`);
  chmodSync(command, 0o755);
  return { command, dir };
}

test("sends the request, reports progress and returns the clip", async () => {
  const { command, dir } = fakeCommand(`
    fs.writeFileSync(dir + "/request", fs.readFileSync(0));
    say({ step: 2, steps: 8, left_s: 70 }); console.log("noise"); say({ clip: ${JSON.stringify(clip)} });`);
  const seen: unknown[] = [];
  const made = await makeClip({ scene: "猫" }, { command, onProgress: (progress) => seen.push(progress) });
  assert.deepEqual(made, clip);
  assert.deepEqual(seen, [{ step: 2, steps: 8, left_s: 70 }]);
  assert.deepEqual(JSON.parse(readFileSync(join(dir, "request"), "utf8")), { scene: "猫" });
});

test("rejects with the command's own message", async () => {
  const { command } = fakeCommand(`say({ error: "the local model is answering another program" }); process.exitCode = 1;`);
  await assert.rejects(makeClip({}, { command }), /No clip was made: the local model is answering another program/);
});

test("rejects when the command crashes or is missing", async () => {
  const { command } = fakeCommand(`console.error("boom"); process.exitCode = 1;`);
  await assert.rejects(makeClip({}, { command }), /boom/);
  await assert.rejects(makeClip({}, { command: "/nonexistent/local-video" }), /cannot run/);
});

test("cancelling lets the command clean up before it returns", async () => {
  const { command, dir } = fakeCommand(`
    process.on("SIGTERM", () => setTimeout(() => { fs.writeFileSync(dir + "/cleaned", ""); process.exit(130); }, 200));
    fs.writeFileSync(dir + "/started", ""); setInterval(() => {}, 1000);`);
  const controller = new AbortController();
  const running = makeClip({}, { command, signal: controller.signal });
  while (!existsSync(join(dir, "started"))) await sleep(20);
  controller.abort();
  await assert.rejects(running, /Cancelled/);
  assert.ok(existsSync(join(dir, "cleaned")));
});

test("words the progress", () => {
  assert.equal(formatProgress({ step: 0, steps: 8, left_s: 331 }), "loading the video model, about 6 min left");
  assert.equal(formatProgress({ step: 3, steps: 8, left_s: 62 }), "step 3 of 8, about 65 s left");
  assert.equal(formatProgress({ step: 8, steps: 8, left_s: 2 }), "finishing, about 5 s left");
});

test("the result names what the next change needs, and stays short", () => {
  const text = formatClip(clip);
  for (const part of [clip.id, clip.path, "704x384", "5.2 s", "seed 7"]) assert.ok(text.includes(part), part);
  assert.ok(text.length < 400);
  assert.ok(formatClip({ ...clip, note: "The draft is missing." }).includes("The draft is missing."));
});
