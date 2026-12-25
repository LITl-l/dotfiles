// Runs against the real pi package, resolved from node_modules. The harness
// stands in for pi's session runtime; flake.nix has no terminal to run one in.
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const root = mkdtempSync(join(tmpdir(), "pi-handoff-"));
process.env.PI_CODING_AGENT_DIR = root;
delete process.env.PI_HANDOFF_AT;
const { initTheme } = await import("@earendil-works/pi-coding-agent");
initTheme("dark");
const { default: handoffExtension } = await import("./index.ts");
const { projectDir, readCurrent, updateCurrent } = await import("./store.ts");

const NOTES = "## Status\nfinished\n## Goal\nFix the parser\n## Current state\nlexer done\n## Next step\nEdit parse.ts";
const user = (content: string) => ({ type: "message", message: { role: "user", content } });
const assistant = (totalTokens: number, content: any[] = [{ type: "text", text: "Done." }], rest = {}) =>
  ({ type: "message", message: { role: "assistant", provider: "local-llama", content, stopReason: "stop", usage: { totalTokens }, ...rest } });
const bash = (command = "ls") => ({ type: "toolCall", id: "c1", name: "bash", arguments: { command } });

let projects = 0;

function harness(options: any = {}) {
  // One state home per test; the cwd may be shared by two harnesses to act out a restart.
  const cwd = options.cwd ?? mkdtempSync(join(root, `project-${projects++}-`));
  process.env.XDG_STATE_HOME = join(cwd, "state");
  const handlers: Record<string, Function[]> = {};
  const commands: Record<string, any> = {};
  const log = { notes: [] as string[], sent: [] as any[], requests: [] as any[], newSessions: [] as any[], switched: [] as string[], models: [] as any[] };
  const branch: any[] = options.branch ?? [user("please fix the parser"), assistant(9000), assistant(options.tokens ?? 85000, options.content)];
  const model = options.model ?? { provider: "local-llama", id: "muse-glimmer-1.5-30b", contextWindow: 131072 };
  let idle = true;
  let tokens = options.tokens ?? 85000;

  const ui = {
    notify: (message: string) => log.notes.push(message),
    getEditorText: () => options.draft ?? "",
    setEditorText: (text: string) => log.sent.push({ draft: text }),
    custom: (factory: Function) => new Promise((resolve) => {
      let component: any;
      const done = (value: any) => { component?.dispose(); resolve(value); };
      component = factory({ requestRender() {} }, { fg: (_: string, text: string) => text }, {}, done);
      if (options.escape) component.handleInput("\x1b");
    }),
  };
  const ctx: any = {
    cwd, ui, model, mode: options.mode ?? "tui", hasUI: true,
    isProjectTrusted: () => false,
    isIdle: () => idle,
    hasPendingMessages: () => options.pending ?? false,
    getContextUsage: () => ({ tokens, contextWindow: model.contextWindow }),
    sessionManager: {
      getBranch: () => branch,
      getSessionFile: () => options.sessionFile ?? join(cwd, "old.jsonl"),
      buildSessionProjection: () => ({ messages: branch.filter((entry) => entry.type === "message").map((entry) => entry.message) }),
    },
    modelRegistry: {
      find: (provider: string, id: string) => ({ provider, id }),
      streamSimple(_model: any, context: any, request: any) {
        log.requests.push({ prompt: context.messages[0].content[0].text, request });
        return { result: async () => {
          options.onRequest?.();
          if (options.answer instanceof Error) return { stopReason: "error", errorMessage: options.answer.message, content: [] };
          return { stopReason: options.stopReason ?? "stop", content: [{ type: "text", text: options.answer ?? NOTES }] };
        } };
      },
    },
    async newSession(request: any) {
      if (options.cancelNewSession) return { cancelled: true };
      const entries: any[] = [];
      await request.setup({ appendCustomEntry: (customType: string, data: any) => entries.push({ type: "custom", customType, data }) });
      log.newSessions.push({ parentSession: request.parentSession, entries });
      await request.withSession(replacement(options.nextModel ?? model));
      return { cancelled: false };
    },
    async switchSession(path: string, request: any) {
      log.switched.push(path);
      await request.withSession(replacement(model));
      return { cancelled: false };
    },
  };
  const replacement = (nextModel: any) => ({
    ui, model: nextModel,
    sessionManager: { getSessionFile: () => join(cwd, "new.jsonl"), getBranch: () => [assistant(10)] },
    sendMessage: async (message: any, sendOptions: any) => { log.sent.push({ message, ...sendOptions }); },
    sendUserMessage: async (text: string) => { log.sent.push({ user: text }); },
  });

  let commandRun: Promise<any> | undefined;
  handoffExtension({
    on: (name: string, handler: Function) => (handlers[name] ??= []).push(handler),
    registerCommand: (name: string, command: any) => { commands[name] = command; },
    registerMessageRenderer() {},
    getThinkingLevel: () => "xhigh",
    setThinkingLevel: (level: string) => log.models.push(level),
    setModel: async (target: any) => { log.models.push(target); return true; },
    sendMessage: (message: any, sendOptions: any) => log.sent.push({ message, ...sendOptions }),
    sendUserMessage: (text: string, sendOptions: any) => {
      assert.equal(sendOptions.expandPromptTemplates, true);
      commandRun = Promise.resolve().then(() => commands[text.slice(1)].handler("", ctx));
    },
  });

  const emit = async (name: string, event: any = {}) => {
    let result;
    for (const handler of handlers[name] ?? []) result = (await handler(event, ctx)) ?? result;
    return result;
  };
  const settle = async (event = { aborted: false }) => {
    commandRun = undefined;
    await emit("agent_settled", event);
    await commandRun;
  };
  return {
    cwd, ctx, log, emit, settle, branch,
    dir: projectDir(cwd),
    current: () => readCurrent(projectDir(cwd)),
    run: (name: string, args = "") => commands[name].handler(args, ctx),
    setIdle: (value: boolean) => { idle = value; },
    setTokens: (value: number) => { tokens = value; },
    /** A run that wants another tool call. */
    async toolTurn() {
      await emit("turn_start");
      return emit("tool_call", {});
    },
  };
}

test("a long run ends on declined tool calls, switches and carries on", async () => {
  const h = harness({ content: [bash()], draft: "half a thought" });
  const declined = await h.toolTurn();
  assert.equal(declined.block, true);
  assert.equal(declined.terminate, true);
  assert.deepEqual(await h.emit("tool_call", {}), declined, "every call of the batch");
  await h.settle();

  assert.equal(h.log.requests.length, 1);
  assert.equal(h.log.requests[0].request.reasoning, "low");
  assert.equal(h.log.requests[0].request.timeoutMs, 300000);
  assert.match(h.log.requests[0].prompt, /please fix the parser/);

  const current = h.current()!;
  assert.equal(current.status, "in-progress", "whatever the model claims");
  assert.equal(current.successor, join(h.cwd, "new.jsonl"));
  assert.match(readFileSync(current.file, "utf8"), /please fix the parser[^]*Edit parse\.ts[^]*bash \{"command":"ls"\}[^]*old\.jsonl/);

  const [{ parentSession, entries }] = h.log.newSessions;
  assert.equal(parentSession, join(h.cwd, "old.jsonl"));
  assert.deepEqual(entries[0].data.model, { provider: "local-llama", id: "muse-glimmer-1.5-30b" });
  assert.equal(entries[0].data.thinkingLevel, "xhigh");
  const [draft, kickoff] = h.log.sent;
  assert.equal(draft.draft, "half a thought");
  assert.equal(kickoff.triggerTurn, true);
  assert.match(kickoff.message.content, /Carry on with it now/);
  assert.ok(h.log.notes.some((note) => note.includes(current.file)));
});

test("a finished run switches and waits", async () => {
  const h = harness();
  await h.settle();
  assert.equal(h.current()?.status, "finished");
  assert.equal(h.log.sent.length, 1);
  assert.equal(h.log.sent[0].triggerTurn, undefined);
  assert.match(h.log.sent[0].message.content, /Do not start on this by yourself/);
});

test("an unclear status waits and stays unfinished", async () => {
  const h = harness({ answer: NOTES.replace("finished", "still going") });
  await h.settle();
  assert.equal(h.current()?.status, "waiting");
  assert.equal(h.log.sent[0].triggerTurn, undefined);
});

test("nothing happens automatically where it must not", async () => {
  const cases: Record<string, any> = {
    "below the threshold": { tokens: 60000 },
    "past pi's compaction trigger": { tokens: 120000 },
    "another provider": { model: { provider: "anthropic", id: "x", contextWindow: 131072 } },
    "print mode": { mode: "print" },
    "rpc mode": { mode: "rpc" },
    "a queued user message": { pending: true },
  };
  for (const [name, options] of Object.entries(cases)) {
    const h = harness({ content: [bash()], ...options });
    assert.equal(await h.toolTurn(), undefined, name);
    await h.settle();
    assert.equal(h.log.requests.length, 0, name);
  }
  const aborted = harness();
  await aborted.settle({ aborted: true });
  assert.equal(aborted.log.requests.length, 0);
});

test("calls that carry generated text run before the handoff", async () => {
  const h = harness({ content: [bash("x".repeat(3000))] });
  assert.equal(await h.toolTurn(), undefined);
  h.branch.push(assistant(86000, [bash()]));
  assert.equal((await h.toolTurn()).terminate, true);
});

test("an abort after the declined calls cancels the handoff", async () => {
  const h = harness({ content: [bash()] });
  await h.toolTurn();
  await h.settle({ aborted: true });
  assert.equal(h.log.requests.length, 0);
});

test("batches that cannot be ended are not declined for ever", async () => {
  const h = harness({ content: [bash()] });
  for (let turn = 0; turn < 3; turn++) assert.ok(await h.toolTurn());
  assert.equal(await h.toolTurn(), undefined);
});

const failures: Record<string, any> = {
  "a model error": { answer: new Error("503 loading model") },
  "empty notes": { answer: "" },
  "malformed notes": { answer: "All done, good luck!" },
  "truncated notes": { stopReason: "length" },
  "a cancelled new session": { cancelNewSession: true },
};
for (const [name, options] of Object.entries(failures)) {
  test(`${name} keeps the old session, tells once and does not retry`, async () => {
    const h = harness({ content: [bash()], ...options });
    await h.toolTurn();
    await h.settle();
    assert.equal(h.log.newSessions.length, 0);
    assert.equal(h.log.notes.length, 1);
    assert.match(h.log.notes[0], /Handoff failed: /);
    assert.equal(h.current(), undefined, "no handoff is left behind");
    // The run was only stopped for the handoff, so it goes on.
    assert.equal(h.log.sent.length, 1);
    assert.equal(h.log.sent[0].triggerTurn, true);

    assert.equal(await h.toolTurn(), undefined);
    await h.settle();
    assert.equal(h.log.requests.length, 1);
    assert.equal(h.log.notes.length, 1);

    // A compaction starts a new cycle.
    await h.emit("session_compact");
    assert.ok(await h.toolTurn());
  });
}

test("a write error keeps the old session", async () => {
  const h = harness();
  writeFileSync(join(h.cwd, "state"), "in the way");
  await h.settle();
  assert.equal(h.log.newSessions.length, 0);
  assert.match(h.log.notes[0], /Handoff failed: /);
  assert.equal(h.log.sent.length, 0, "a run that had ended is not restarted");
  await h.settle();
  assert.equal(h.log.notes.length, 1);
});

test("Escape cancels, starts nothing and is not asked again", async () => {
  const h = harness({ content: [bash()], escape: true });
  await h.toolTurn();
  await h.settle();
  assert.equal(h.log.newSessions.length, 0);
  assert.equal(h.log.sent.length, 0);
  assert.equal(h.current(), undefined);
  assert.equal(h.log.notes.length, 1);
  assert.match(h.log.notes[0], /cancelled/);
  assert.equal(await h.toolTurn(), undefined);
});

test("pi cannot compact while the notes are written", async () => {
  let during: any;
  const h = harness({ onRequest: () => { during = h.emit("session_before_compact"); } });
  await h.settle();
  assert.deepEqual(await during, { cancel: true });
  assert.equal(await h.emit("session_before_compact"), undefined);
});

test("/handoff works with any model and size; its text becomes the first instruction", async () => {
  const h = harness({ model: { provider: "anthropic", id: "x", contextWindow: 200000 }, tokens: 500 });
  await h.run("handoff", "now write the docs");
  assert.match(h.log.requests[0].prompt, /now write the docs/);
  assert.equal(h.log.requests[0].request.reasoning, "xhigh");
  assert.deepEqual(h.log.sent[1], { user: "now write the docs" });

  const plain = harness({ tokens: 500 });
  await plain.run("handoff");
  assert.equal(plain.log.sent.length, 1);
  assert.equal(plain.log.sent[0].triggerTurn, undefined);
});

test("/handoff during a run takes effect after the current step", async () => {
  const h = harness({ content: [bash()], tokens: 500 });
  h.setIdle(false);
  await h.run("handoff");
  assert.equal(h.log.requests.length, 0);
  assert.ok((await h.toolTurn()).terminate);
  h.setIdle(true);
  await h.settle();
  assert.equal(h.log.sent.at(-1).triggerTurn, true);
});

test("nothing starts when the new session ends up on another model", async () => {
  const h = harness({ content: [bash()], nextModel: { provider: "anthropic", id: "x" } });
  await h.toolTurn();
  await h.settle();
  assert.equal(h.log.sent.length, 1);
  assert.equal(h.log.sent[0].triggerTurn, undefined);
  assert.ok(h.log.notes.some((note) => note.includes("could not be selected")));
});

test("the new session gets the model, thinking level, goal and router mode of the old one", async () => {
  const h = harness();
  h.branch.unshift(
    { type: "custom", customType: "goal", data: { action: "set", goal: "old" } },
    { type: "custom", customType: "goal", data: { action: "set", goal: "ship 1.0" } },
    { type: "custom", customType: "auto_model_router", data: { mode: "off" } },
  );
  await h.settle();
  const { entries } = h.log.newSessions[0];
  assert.deepEqual(entries.slice(1), [
    { type: "custom", customType: "goal", data: { action: "set", goal: "ship 1.0" } },
    { type: "custom", customType: "auto_model_router", data: { mode: "off" } },
  ]);
  assert.match(readFileSync(h.current()!.file, "utf8"), /ship 1\.0/);

  const next = harness({ cwd: h.cwd, branch: entries, model: { provider: "anthropic", id: "x", contextWindow: 1 } });
  await next.emit("session_start", { reason: "new" });
  assert.deepEqual(next.log.models, [{ provider: "local-llama", id: "muse-glimmer-1.5-30b" }, "xhigh"]);
  assert.equal(next.log.notes.length, 0);
});

test("a new session that starts large does not hand off again at once", async () => {
  const h = harness({ content: [bash()], branch: [assistant(82000, [bash()])], tokens: 82000 });
  assert.equal(await h.toolTurn(), undefined);
  await h.settle();
  assert.equal(h.log.requests.length, 0);
});

test("user messages survive two handoffs", async () => {
  const first = harness();
  await first.settle();
  const branch = [...first.log.newSessions[0].entries, user("and add a test"), assistant(9000), assistant(85000)];
  const second = harness({ cwd: first.cwd, branch, sessionFile: "/s/new.jsonl" });
  await second.settle();
  const { userMessages, sessions } = second.current()!.carried;
  assert.deepEqual(userMessages.map(({ text }) => text), ["please fix the parser", "and add a test"]);
  assert.deepEqual(sessions, [join(first.cwd, "old.jsonl"), "/s/new.jsonl"]);
});

test("a restart mentions an unfinished handoff and one command resumes it", async () => {
  const old = harness({ content: [bash()] });
  await old.toolTurn();
  await old.settle();

  const print = harness({ cwd: old.cwd, branch: [], mode: "print" });
  await print.emit("session_start", { reason: "startup" });
  assert.equal(print.log.notes.length, 0);

  const h = harness({ cwd: old.cwd, branch: [], sessionFile: "/s/today.jsonl" });
  await h.emit("session_start", { reason: "startup" });
  assert.equal(h.log.notes.length, 1);
  assert.match(h.log.notes[0], /Fix the parser[^]*\/handoff-resume/);
  assert.equal(h.log.newSessions.length + h.log.sent.length, 0, "nothing is loaded by itself");

  await h.run("handoff-resume");
  assert.equal(h.log.newSessions.length, 1);
  assert.equal(h.log.sent[0].triggerTurn, true);
  assert.equal(h.log.requests.length, 0);
});

test("resuming goes to the session that already took the handoff up", async () => {
  const old = harness({ content: [bash()] });
  await old.toolTurn();
  await old.settle();
  writeFileSync(join(old.cwd, "new.jsonl"), "");

  const h = harness({ cwd: old.cwd, branch: [], sessionFile: "/s/today.jsonl" });
  await h.run("handoff-resume");
  assert.deepEqual(h.log.switched, [join(old.cwd, "new.jsonl")]);
  assert.equal(h.log.sent[0].triggerTurn, true);

  const same = harness({ cwd: old.cwd, branch: [], sessionFile: join(old.cwd, "new.jsonl") });
  await same.emit("session_start", { reason: "startup" });
  assert.equal(same.log.notes.length, 0);
});

test("the notice goes away once the work is finished or dismissed", async () => {
  const old = harness({ content: [bash()] });
  await old.toolTurn();
  await old.settle();
  const [state] = old.log.newSessions[0].entries;

  const next = harness({ cwd: old.cwd, branch: [state, assistant(100, [{ type: "text", text: "Shall I go on?" }])], tokens: 100 });
  await next.emit("agent_start");
  assert.equal(next.current()?.status, "in-progress");
  await next.settle();
  assert.equal(next.current()?.status, "waiting");
  next.branch.push(assistant(100, [{ type: "text", text: "All tests pass." }]));
  await next.settle();
  assert.equal(next.current()?.status, "finished");

  updateCurrent(next.dir, next.current()!.id, { status: "waiting" });
  await next.run("handoff-dismiss");
  const h = harness({ cwd: old.cwd, branch: [] });
  await h.emit("session_start", { reason: "startup" });
  assert.equal(h.log.notes.length, 0);
  assert.ok(existsSync(h.current()!.file));
});

test("commands report when there is nothing to work on", async () => {
  const h = harness({ branch: [] });
  for (const name of ["handoff", "handoff-resume", "handoff-dismiss"]) await h.run(name);
  assert.equal(h.log.notes.length, 3);
  assert.equal(h.log.requests.length, 0);
});
