// @ts-nocheck
/**
 * Hands long work over to a new session before pi has to compact.
 *
 * The working context goes into a file outside the repository, a new session
 * starts from that file, and carries on when the work was still in progress.
 *
 * Only command handlers may replace a session, so agent_settled dispatches the
 * /handoff command. agent_settled comes at the end of a whole run, though, and a
 * long run would reach compaction first. A run is therefore ended by declining
 * its next batch of tool calls with `terminate`: everything that ran is saved,
 * nothing is aborted, and the declined calls are written into the handoff.
 */
import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";

import { BorderedLoader, convertToLlm, getMarkdownTheme, serializeConversation } from "@earendil-works/pi-coding-agent";
import { Box, Markdown, Text } from "@earendil-works/pi-tui";

import { AUTO_MODEL_ROUTER_ENTRY_TYPE } from "../auto-model-router/core.ts";
import { GOAL_CUSTOM_ENTRY_TYPE, reconstructGoalFromEntries } from "../goal/core.ts";
import { shouldLowerThinking } from "../local-compaction/core.ts";
import { readSummarySettings } from "../local-compaction/settings.ts";
import {
  MAX_STOPPED_CALL_CHARS,
  MESSAGE_TYPE,
  STATE_ENTRY,
  SUMMARY_SYSTEM_PROMPT,
  buildHandoffMessage,
  buildSummaryPrompt,
  collectCarried,
  findCarried,
  firstResponseTokens,
  handoffStatus,
  headline,
  isAutomaticProvider,
  isHandoffDue,
  lastAssistantMessage,
  latestEntries,
  parseHandoffAt,
  parseSummary,
  renderHandoff,
  statusAfterRun,
  stoppedCalls,
  textOf,
  toolCallChars,
} from "./core.ts";
import { projectDir, pruneHistory, readCurrent, updateCurrent, writeHandoff } from "./store.ts";

const DECLINE_REASON = "Not run: this session is being handed off to a new one, which carries on from here.";

// A batch with an invalid call in it cannot be ended this way; do not decline for ever.
const MAX_DECLINES = 3;

// Other extensions keep session settings in custom entries, the latest one counting.
// Without the router's, a session locked to the local model would be routed away.
const SETTING_ENTRIES = [GOAL_CUSTOM_ENTRY_TYPE, AUTO_MODEL_ROUTER_ENTRY_TYPE];

export default function handoffExtension(pi) {
  const share = parseHandoffAt(process.env.PI_HANDOFF_AT);

  // Set by a failed or cancelled handoff, so that it is not tried again and
  // again. A compaction makes room and starts a new cycle.
  let automaticOff = false;
  // Whether the current batch of tool calls is declined; undefined until its first call.
  let declining;
  let declines = 0;
  // A /handoff typed during a run, and the handoff that agent_settled dispatches.
  let requested;
  let dispatched;
  let writing = false;

  pi.registerMessageRenderer(MESSAGE_TYPE, (message, { expanded, outputPad, keyHint }, theme) => {
    const box = new Box(outputPad ?? 1, 1, (text) => theme.bg("customMessageBg", text));
    const { path, goal } = message.details ?? {};
    box.addChild(new Text(theme.fg("customMessageLabel", theme.bold("Continued from an earlier session")), 0, 0));
    box.addChild(new Text(theme.fg("customMessageText", `${goal ?? ""}\n${path ?? ""}`.trim()), 0, 0));
    if (expanded) box.addChild(new Markdown(textOf(message.content), 0, 0, getMarkdownTheme()));
    else box.addChild(new Text(theme.fg("dim", keyHint("app.tools.expand", "to read it")), 0, 0));
    return box;
  });

  function isDue(ctx) {
    if (share === undefined || automaticOff || !isAutomaticProvider(ctx.model?.provider)) return false;
    const usage = ctx.getContextUsage();
    if (usage?.tokens == null) return false;
    const { compaction } = readSummarySettings(ctx);
    return isHandoffDue({
      tokens: usage.tokens,
      baseline: firstResponseTokens(ctx.sessionManager.getBranch()),
      contextWindow: usage.contextWindow,
      reserveTokens: compaction.reserveTokens,
      compactionEnabled: compaction.enabled,
      share,
    });
  }

  // A non-interactive run on such a session is not the user taking the work up again.
  function updateOrigin(ctx, change) {
    const origin = ctx.mode === "tui" ? findCarried(ctx.sessionManager.getBranch()) : undefined;
    if (!origin) return;
    try {
      updateCurrent(projectDir(ctx.cwd), origin.id, change);
    } catch {
      // Only the notice at the next start depends on this.
    }
  }

  pi.on("session_start", async (event, ctx) => {
    if (ctx.mode !== "tui") return;

    // pi starts a new session on the configured default, not on the model in use.
    const { model, thinkingLevel } = (event.reason === "new" && findCarried(ctx.sessionManager.getBranch())) || {};
    if (model) {
      const target = ctx.modelRegistry.find(model.provider, model.id);
      if (target && (ctx.model?.provider !== model.provider || ctx.model?.id !== model.id)) await pi.setModel(target);
      if (thinkingLevel) pi.setThinkingLevel(thinkingLevel);
    }

    if (event.reason !== "startup") return;
    const current = readCurrent(projectDir(ctx.cwd));
    if (!current || current.status === "finished" || current.successor === ctx.sessionManager.getSessionFile()) return;
    ctx.ui.notify(
      `Unfinished handoff from ${current.created.slice(0, 10)}: ${headline(current.goal)}\n/handoff-resume continues it, /handoff-dismiss drops it.`,
      "info",
    );
  });

  pi.on("session_compact", () => {
    automaticOff = false;
  });

  // The other order needs no guard: a handoff only starts while pi is idle, and
  // pi is not idle while it compacts.
  pi.on("session_before_compact", () => (writing ? { cancel: true } : undefined));

  pi.on("agent_start", (_event, ctx) => updateOrigin(ctx, { status: "in-progress" }));

  pi.on("turn_start", () => {
    declining = undefined;
  });

  pi.on("tool_call", (_event, ctx) => {
    // Decided once for the whole batch: the run only ends when every call is declined.
    declining ??= shouldDecline(ctx);
    if (declining) return { block: true, reason: DECLINE_REASON, terminate: true };
  });

  function shouldDecline(ctx) {
    try {
      // The user's queued message comes first; it may change what is to be done.
      if (ctx.mode !== "tui" || ctx.hasPendingMessages() || declines >= MAX_DECLINES) return false;
      if (toolCallChars(lastAssistantMessage(ctx.sessionManager.getBranch())) > MAX_STOPPED_CALL_CHARS) return false;
      if (!requested && !isDue(ctx)) return false;
      declines++;
      return true;
    } catch {
      // Throwing here would block the tool call.
      return false;
    }
  }

  pi.on("agent_settled", (event, ctx) => {
    // turn_start resets this, so it is only set when the run ended on a declined batch.
    const stopped = declining === true;
    const request = requested;
    declining = undefined;
    declines = 0;
    requested = undefined;

    const last = lastAssistantMessage(ctx.sessionManager.getBranch());
    if (!stopped || event.aborted) updateOrigin(ctx, { status: statusAfterRun(event.aborted, last) });

    // Never reached the command, for example because another extension took its name.
    if (dispatched) automaticOff = true;
    dispatched = undefined;

    if (ctx.mode !== "tui" || event.aborted || ctx.hasPendingMessages()) return;
    if (!stopped && !request && (last?.stopReason === "error" || !isDue(ctx))) return;
    dispatched = { stopped, instruction: request?.instruction };
    pi.sendUserMessage("/handoff", { expandPromptTemplates: true });
  });

  pi.registerCommand("handoff", {
    description: "Hand off to a new session now; text after the command becomes its first instruction",
    handler: async (args, ctx) => {
      const run = dispatched;
      dispatched = undefined;
      if (writing) return;
      if (ctx.mode !== "tui") {
        ctx.ui.notify("/handoff needs the interactive mode", "error");
        return;
      }
      if (!ctx.isIdle()) {
        // Something else started a run first; its end decides again.
        if (run) return;
        requested = { instruction: args.trim() || undefined };
        ctx.ui.notify("Handing off after the current step", "info");
        return;
      }
      await handOff(ctx, run ?? { stopped: false, instruction: args.trim() || undefined });
    },
  });

  async function handOff(ctx, { stopped, instruction }) {
    const giveUp = (message, level) => {
      automaticOff = true;
      ctx.ui.notify(`${message}. This session goes on as before; /handoff tries again.`, level);
    };
    const fail = (error) => {
      giveUp(`Handoff failed: ${error instanceof Error ? error.message : String(error)}`, "error");
      if (!stopped) return;
      // The run was only ended for the handoff, so without one it goes on.
      pi.sendMessage(
        {
          customType: "handoff-failed",
          content: "The session was not handed off after all. The last tool calls were not run: repeat them if they are still needed, and carry on.",
          display: false,
        },
        { triggerTurn: true },
      );
    };

    const branch = ctx.sessionManager.getBranch();
    const last = lastAssistantMessage(branch);
    if (!last) {
      ctx.ui.notify("Nothing to hand off yet", "info");
      return;
    }
    if (!ctx.model) {
      ctx.ui.notify("No model selected", "error");
      return;
    }

    let written;
    let message;
    let next;
    writing = true;
    try {
      const summary = await writeSummary(ctx, { stopped, instruction });
      if (!summary) {
        giveUp(stopped ? "Handoff cancelled, the last tool calls were not run" : "Handoff cancelled", "info");
        return;
      }

      const sessionFile = ctx.sessionManager.getSessionFile();
      const carried = collectCarried(branch, sessionFile, findCarried(branch)?.carried);
      const status = handoffStatus(stopped, summary.status);
      const sessionGoal = reconstructGoalFromEntries(branch);
      const created = new Date().toISOString();
      const dir = projectDir(ctx.cwd);
      written = writeHandoff(
        dir,
        renderHandoff({
          nonce: randomBytes(4).toString("hex"),
          created,
          cwd: ctx.cwd,
          status,
          sessionGoal,
          carried,
          summary,
          stoppedCalls: stopped ? stoppedCalls(last) : [],
        }),
        { status, created, goal: headline(summary.goal), carried, settings: latestEntries(branch, SETTING_ENTRIES) },
      );
      next = { state: written.state, go: stopped, instruction, parentSession: sessionFile };
      message = await openSession(ctx, next);
    } catch (error) {
      message = error instanceof Error ? error.message : String(error);
    } finally {
      writing = false;
    }

    // After a successful switch ctx and pi belong to a session that is gone.
    if (message === undefined) return;
    written?.rollback();
    fail(message);
  }

  /** Resolves to undefined when the user cancels; rejects when the notes are unusable. */
  async function writeSummary(ctx, { stopped, instruction }) {
    const { requestOptions } = readSummarySettings(ctx);
    const conversation = serializeConversation(convertToLlm(ctx.sessionManager.buildSessionProjection().messages));
    const level = pi.getThinkingLevel();
    const request = async (signal) => {
      const stream = ctx.modelRegistry.streamSimple(
        ctx.model,
        {
          systemPrompt: SUMMARY_SYSTEM_PROMPT,
          messages: [{
            role: "user",
            content: [{ type: "text", text: buildSummaryPrompt(conversation, { stopped, instruction }) }],
            timestamp: Date.now(),
          }],
        },
        {
          ...requestOptions,
          signal,
          reasoning: shouldLowerThinking(ctx.model.provider, level) ? "low" : level === "off" ? undefined : level,
          cacheRetention: "none",
          sessionId: randomUUID(),
        },
      );
      const answer = await stream.result();
      if (signal.aborted || answer.stopReason === "aborted") return { cancelled: true };
      if (answer.stopReason === "error") throw new Error(answer.errorMessage || "the model returned an error");
      if (answer.stopReason === "length") throw new Error("the notes hit the model's output limit");
      const text = answer.content.filter((block) => block.type === "text").map((block) => block.text).join("\n");
      const summary = parseSummary(text);
      if (!summary) throw new Error(text.trim() ? "the model did not write usable notes" : "the model wrote no notes");
      return { summary };
    };

    const tokens = ctx.getContextUsage()?.tokens;
    const size = tokens ? ` (${Math.round(tokens / 1000)}K tokens)` : "";
    // custom() must always resolve, so an error travels as a value.
    const result = await ctx.ui.custom((tui, theme, _keys, done) => {
      const loader = new BorderedLoader(tui, theme, `Handing off to a new session${size}: writing the notes...`);
      loader.onAbort = () => done({ cancelled: true });
      request(loader.signal).then(done, (error) => done(loader.signal.aborted ? { cancelled: true } : { error }));
      return loader;
    });
    if (result?.error) throw result.error;
    return result?.summary;
  }

  /**
   * Starts a session from a handoff file. Resolves to the reason when the old
   * session is still there, and to undefined once it has been replaced.
   */
  async function openSession(ctx, { state, go, instruction, parentSession }) {
    // Read back rather than passed on: the file is what the user can check and edit.
    const content = readFileSync(state.file, "utf8");
    const { id, file: path, carried, settings } = state;
    const model = { provider: ctx.model.provider, id: ctx.model.id };
    const thinkingLevel = pi.getThinkingLevel();
    const draft = ctx.ui.getEditorText();
    const dir = projectDir(ctx.cwd);

    // pi exits when either callback throws, because the old session is gone by then.
    let setupError;
    const result = await ctx.newSession({
      parentSession,
      setup: async (sessionManager) => {
        try {
          sessionManager.appendCustomEntry(STATE_ENTRY, { id, path, carried, model, thinkingLevel });
          for (const { customType, data } of settings) sessionManager.appendCustomEntry(customType, data);
        } catch (error) {
          setupError = error;
        }
      },
      withSession: async (next) => {
        const report = (error) => next.ui.notify(`Handoff: ${error instanceof Error ? error.message : String(error)}`, "error");
        try {
          if (draft) next.ui.setEditorText(draft);
          if (setupError) report(setupError);
          // Work must not move to another provider just because the model could not be selected.
          const sameModel = next.model?.provider === model.provider && next.model?.id === model.id;
          const start = (go || Boolean(instruction)) && sameModel && !setupError;
          // One message: pi shows only the latest of several in a row.
          const outcome = !sameModel
            ? `${model.provider}/${model.id} could not be selected here, so nothing was started.`
            : start
              ? "The work goes on here."
              : "Nothing is running; your next message goes on from here.";
          next.ui.notify(`New session, continued from ${path}\n${outcome}`, sameModel ? "info" : "warning");

          // Not awaited: this would only resolve at the end of the new session's run.
          const message = { customType: MESSAGE_TYPE, content: buildHandoffMessage(content, path, start && !instruction), display: true, details: { path, goal: state.goal } };
          if (start && !instruction) {
            next.sendMessage(message, { triggerTurn: true }).catch(report);
          } else {
            await next.sendMessage(message);
            if (start) next.sendUserMessage(instruction).catch(report);
          }
          updateCurrent(dir, id, { successor: next.sessionManager.getSessionFile() });
          pruneHistory(dir);
        } catch (error) {
          report(error);
        }
      },
    });
    return result.cancelled ? "another extension kept the session from being replaced" : undefined;
  }

  pi.registerCommand("handoff-resume", {
    description: "Continue this project's last handoff",
    handler: async (_args, ctx) => {
      if (ctx.mode !== "tui" || !ctx.isIdle()) {
        ctx.ui.notify("/handoff-resume needs an idle interactive session", "error");
        return;
      }
      const state = readCurrent(projectDir(ctx.cwd));
      if (!state) {
        ctx.ui.notify("This project has no handoff", "info");
        return;
      }
      const go = state.status === "in-progress";
      if (state.successor && state.successor === ctx.sessionManager.getSessionFile()) {
        ctx.ui.notify(`This session already continues ${state.file}`, "info");
        return;
      }
      // pi writes a session file once the conversation in it has started. From
      // then on that session knows more than the handoff it came from.
      if (state.successor && existsSync(state.successor)) {
        await ctx.switchSession(state.successor, { withSession: (next) => continueSession(next, go) });
        return;
      }
      if (!ctx.model) {
        ctx.ui.notify("No model selected", "error");
        return;
      }
      try {
        const kept = await openSession(ctx, { state, go, parentSession: state.carried.sessions.at(-1) });
        if (kept) ctx.ui.notify(`Handoff not resumed: ${kept}`, "error");
      } catch (error) {
        ctx.ui.notify(`Handoff not resumed: ${error instanceof Error ? error.message : String(error)}`, "error");
      }
    },
  });

  pi.registerCommand("handoff-dismiss", {
    description: "Stop mentioning this project's last handoff at startup",
    handler: async (_args, ctx) => {
      const dir = projectDir(ctx.cwd);
      const state = readCurrent(dir);
      try {
        if (state) updateCurrent(dir, state.id, { status: "finished" });
        ctx.ui.notify(state ? `Dismissed. The file stays at ${state.file}` : "This project has no handoff", "info");
      } catch (error) {
        ctx.ui.notify(`Could not dismiss the handoff: ${error instanceof Error ? error.message : String(error)}`, "error");
      }
    },
  });
}

/** Restarts work that was cut off, for example because pi was closed during a run. */
async function continueSession(next, go) {
  try {
    const last = lastAssistantMessage(next.sessionManager.getBranch());
    // pi falls back to another model when it cannot restore the session's own.
    if (!go || (last && last.provider !== next.model?.provider)) return;
    next
      .sendMessage(
        { customType: "handoff-continue", content: "pi was closed while this work was in progress. Check what the last step left behind, then carry on.", display: true },
        { triggerTurn: true },
      )
      .catch((error) => next.ui.notify(`Handoff: ${error.message}`, "error"));
  } catch (error) {
    next.ui.notify(`Handoff: ${error instanceof Error ? error.message : String(error)}`, "error");
  }
}
