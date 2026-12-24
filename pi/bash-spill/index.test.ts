import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import bashSpillExtension from "./index.ts";

const large = { toolName: "bash", content: [{ type: "text", text: "x".repeat(20_000) }], isError: false };

async function emit(event: any, { provider = "local-llama", stateHome = mkdtempSync(join(tmpdir(), "pi-bash-spill-state-")) } = {}) {
  const handlers = new Map<string, Function>();
  bashSpillExtension({ on: (name: string, handler: Function) => handlers.set(name, handler) } as any);

  const original = process.env.XDG_STATE_HOME;
  process.env.XDG_STATE_HOME = stateHome;
  try {
    return { result: await handlers.get("tool_result")!(event, { model: { provider } }), stateHome };
  } finally {
    if (original === undefined) delete process.env.XDG_STATE_HOME;
    else process.env.XDG_STATE_HOME = original;
  }
}

test("shortens large bash output of the local model and saves it in the state directory", async () => {
  const { result, stateHome } = await emit(large);
  assert.ok(result.content[0].text.length < 6000);
  assert.equal(readdirSync(join(stateHome, "pi-bash-spill")).length, 1);
});

test("leaves other providers, other tools and calls made by a tool alone", async () => {
  assert.equal((await emit(large, { provider: "anthropic" })).result, undefined);
  assert.equal((await emit({ ...large, toolName: "read" })).result, undefined);
  assert.equal((await emit({ ...large, parentToolCallId: "call-1" })).result, undefined);
});

test("keeps the original result when the output cannot be saved", async () => {
  const stateHome = join(mkdtempSync(join(tmpdir(), "pi-bash-spill-state-")), "file");
  writeFileSync(stateHome, "");
  assert.equal((await emit(large, { stateHome })).result, undefined);
});
