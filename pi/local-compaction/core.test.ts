import test from "node:test";
import assert from "node:assert/strict";

import { carryFileLists, compactWithLowThinking, shouldLowerThinking } from "./core.ts";

const text = (value: string, stopReason = "stop") => ({
  stopReason,
  content: [{ type: "text", text: value }],
});

function run(overrides: Record<string, any> = {}) {
  const fallbacks: string[] = [];
  const result = compactWithLowThinking({
    compact: async () => ({ summary: "a summary" }),
    event: { preparation: {}, signal: new AbortController().signal },
    model: {},
    streamSimple: () => ({ result: async () => text("a summary") }),
    requestOptions: {},
    retry: { enabled: false },
    onFallback: (reason) => fallbacks.push(reason),
    ...overrides,
  });
  return { result, fallbacks };
}

test("lowers only the levels above low, and only for local-llama", () => {
  for (const level of ["medium", "high", "xhigh", "max"]) {
    assert.equal(shouldLowerThinking("local-llama", level), true, level);
  }
  for (const level of ["off", "minimal", "low", undefined]) {
    assert.equal(shouldLowerThinking("local-llama", level), false, String(level));
  }
  assert.equal(shouldLowerThinking("anthropic", "xhigh"), false);
  assert.equal(shouldLowerThinking(undefined, "xhigh"), false);
});

test("carries file lists forward only from an extension-written compaction", () => {
  const details = { readFiles: ["old-read.ts"], modifiedFiles: ["old-edit.ts"] };
  const carried = (branch: any[]) => {
    const fileOps = { read: new Set(["new.ts"]), written: new Set(), edited: new Set() };
    carryFileLists({ fileOps }, branch);
    return [[...fileOps.read], [...fileOps.edited]];
  };
  assert.deepEqual(
    carried([{ type: "compaction", fromHook: true, details }, { type: "message" }]),
    [["new.ts", "old-read.ts"], ["old-edit.ts"]],
  );
  for (const branch of [
    [],
    [{ type: "compaction", fromHook: true, details: { other: 1 } }],
    [{ type: "compaction", fromHook: true }],
    [{ type: "compaction", fromHook: true, details }, { type: "compaction", fromHook: false, details }],
  ]) {
    assert.deepEqual(carried(branch), [["new.ts"], []]);
  }
});

test("returns pi's compaction result unchanged", async () => {
  const compaction = { summary: "s", firstKeptEntryId: "e1", tokensBefore: 9, usage: {}, details: { readFiles: ["a"] } };
  const { result, fallbacks } = run({ compact: async () => compaction });
  assert.deepEqual(await result, { compaction });
  assert.deepEqual(fallbacks, []);
});

test("falls back to pi's default when compaction throws", async () => {
  const { result, fallbacks } = run({ compact: async () => { throw new Error("Summarization failed: 500"); } });
  assert.equal(await result, undefined);
  assert.deepEqual(fallbacks, ["Summarization failed: 500"]);
});

test("falls back when the model answered nothing, even though pi appended file lists", async () => {
  const { result, fallbacks } = run({
    streamSimple: () => ({ result: async () => text("  \n") }),
    compact: async (...args: any[]) => {
      await (await args[7]({}, {}, {})).result();
      return { summary: "\n\n<read-files>\na.ts\n</read-files>" };
    },
  });
  assert.equal(await result, undefined);
  assert.equal(fallbacks.length, 1);
});

test("an errored attempt that a retry recovers is not an empty summary", async () => {
  const answers = [{ stopReason: "error", content: [] }, text("recovered")];
  const { result } = run({
    streamSimple: () => { const answer = answers.shift(); return { result: async () => answer }; },
    compact: async (...args: any[]) => {
      await (await args[7]({}, {}, {})).result();
      const second = await (await args[7]({}, {}, {})).result();
      return { summary: second.content[0].text };
    },
  });
  assert.deepEqual(await result, { compaction: { summary: "recovered" } });
});

test("an abort cancels instead of starting pi's default compaction", async () => {
  for (const compact of [
    async () => ({ summary: "partial" }),
    async () => { throw new Error("aborted"); },
  ]) {
    const controller = new AbortController();
    controller.abort();
    const { result, fallbacks } = run({ compact, event: { preparation: {}, signal: controller.signal } });
    assert.deepEqual(await result, { cancel: true });
    assert.deepEqual(fallbacks, []);
  }
});
