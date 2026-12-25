// Runs against the real pi package, resolved from node_modules: compact() takes
// twelve positional arguments, and only pi itself can show that they still line up.
import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.PI_CODING_AGENT_DIR = mkdtempSync(join(tmpdir(), "pi-local-compaction-"));
const { default: localCompactionExtension } = await import("./index.ts");

const usage = {
  input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
};

function harness({ provider = "local-llama", level = "xhigh", answer = "## Goal\nsummary" as string | Error } = {}) {
  const requests: Array<{ prompt: string; options: any }> = [];
  const notifications: string[] = [];
  let handler: Function;
  localCompactionExtension({
    on: (_name: string, registered: Function) => { handler = registered; },
    getThinkingLevel: () => level,
  });
  const ctx = {
    cwd: process.env.PI_CODING_AGENT_DIR,
    hasUI: true,
    ui: { notify: (message: string) => notifications.push(message) },
    isProjectTrusted: () => false,
    model: { provider, id: "muse-glimmer-1.5-30b", reasoning: true, contextWindow: 131072, maxTokens: 32768 },
    modelRegistry: {
      streamSimple(_model: any, context: any, options: any) {
        requests.push({ prompt: JSON.stringify(context), options });
        const message = answer instanceof Error
          ? { role: "assistant", stopReason: "error", errorMessage: answer.message, content: [], usage }
          : { role: "assistant", stopReason: "stop", content: [{ type: "text", text: answer }], usage };
        return { result: async () => message };
      },
    },
  };
  const compact = (event: Record<string, any> = {}) => handler({
    preparation: {
      firstKeptEntryId: "kept",
      messagesToSummarize: [{ role: "user", content: "please fix the parser", timestamp: 0 }],
      turnPrefixMessages: [],
      isSplitTurn: false,
      tokensBefore: 100000,
      previousSummary: "earlier summary",
      fileOps: { read: new Set(["read.ts"]), written: new Set(), edited: new Set(["edited.ts"]) },
      settings: { enabled: true, reserveTokens: 16384, keepRecentTokens: 20000 },
    },
    branchEntries: [],
    signal: new AbortController().signal,
    ...event,
  }, ctx);
  return { compact, notifications, requests };
}

test("runs pi's own compaction at low thinking", async () => {
  const { compact, requests } = harness();
  const signal = new AbortController().signal;
  const { compaction } = await compact({ customInstructions: "keep the API names", signal });

  assert.equal(requests.length, 1);
  assert.equal(requests[0].options.reasoning, "low");
  assert.equal(requests[0].options.signal, signal);
  assert.equal(requests[0].options.timeoutMs, 300000);
  assert.match(requests[0].prompt, /please fix the parser/);
  assert.match(requests[0].prompt, /earlier summary/);
  assert.match(requests[0].prompt, /Additional focus: keep the API names/);

  assert.match(compaction.summary, /^## Goal\nsummary/);
  assert.equal(compaction.firstKeptEntryId, "kept");
  assert.equal(compaction.tokensBefore, 100000);
  assert.deepEqual(compaction.details, { readFiles: ["read.ts"], modifiedFiles: ["edited.ts"] });
});

test("leaves other providers and already-low levels to pi", async () => {
  for (const options of [{ provider: "anthropic" }, { level: "off" }, { level: "low" }]) {
    const { compact, requests } = harness(options);
    assert.equal(await compact(), undefined);
    assert.equal(requests.length, 0);
  }
});

test("falls back to pi on a failed or empty summary", async () => {
  for (const answer of [new Error("400 template error"), ""]) {
    const { compact, notifications } = harness({ answer });
    assert.equal(await compact(), undefined);
    assert.equal(notifications.length, 1);
  }
});
