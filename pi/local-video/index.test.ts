import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join } from "node:path";

import localVideoExtension from "./index.ts";

function registerTool() {
  let tool: any;
  localVideoExtension({ registerTool: (definition: any) => (tool = definition) } as any);
  return tool;
}

/** Runs the tool against a command that returns its request as the clip. */
async function execute(params: any, updates: any[] = []) {
  const dir = mkdtempSync(join(tmpdir(), "pi-local-video-"));
  writeFileSync(
    join(dir, "local-video"),
    `#!${process.execPath}\nconst request = JSON.parse(require("node:fs").readFileSync(0));
console.log(JSON.stringify({ step: 1, steps: 8, left_s: 60 }));
console.log(JSON.stringify({ clip: { id: "c1", path: "/v/c1.mp4", frames: 124, fps: 24, request } }));`,
  );
  chmodSync(join(dir, "local-video"), 0o755);
  const original = process.env.PATH;
  process.env.PATH = dir + delimiter + original;
  try {
    return await registerTool().execute("call-1", params, undefined, (update: any) => updates.push(update));
  } finally {
    process.env.PATH = original;
  }
}

test("a new clip starts as a draft, a change keeps the quality of its source", async () => {
  assert.equal((await execute({ scene: "x" })).details.request.quality, "draft");
  assert.equal((await execute({ scene: "x", quality: "full" })).details.request.quality, "full");
  assert.deepEqual((await execute({ from: "c0", scene: "y" })).details.request, { from: "c0", scene: "y" });
});

test("progress is shown as updates and stays out of the result", async () => {
  const updates: any[] = [];
  const result = await execute({ scene: "x" }, updates);
  assert.match(updates[0].content[0].text, /step 1 of 8/);
  assert.match(result.content[0].text, /\/v\/c1\.mp4/);
  assert.doesNotMatch(result.content[0].text, /step/);
});

test("the definition costs the context little", () => {
  const { description, promptSnippet, promptGuidelines, parameters } = registerTool();
  assert.ok(JSON.stringify({ description, promptSnippet, promptGuidelines, parameters }).length < 2600);
});
