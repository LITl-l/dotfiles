// @ts-nocheck
/**
 * Compacts local-llama sessions at low thinking.
 *
 * pi summarizes at the session's thinking level and has no setting for it. On
 * the local model that spends minutes of reasoning on a summary. Prompts, cut
 * point, file lists and previous-summary merging all stay pi's own.
 */
import { compact, getAgentDir, SettingsManager } from "@earendil-works/pi-coding-agent";

import { carryFileLists, compactWithLowThinking, shouldLowerThinking } from "./core.ts";

// What pi passes when httpIdleTimeoutMs is 0, its "no timeout" value.
const NO_TIMEOUT_MS = 2147483647;

export default function localCompactionExtension(pi) {
  pi.on("session_before_compact", async (event, ctx) => {
    // Also when pi compacts by itself: the previous entry may still be ours.
    carryFileLists(event.preparation, event.branchEntries);
    if (!shouldLowerThinking(ctx.model?.provider, pi.getThinkingLevel())) return;

    const onFallback = (reason) => {
      if (ctx.hasUI) ctx.ui.notify(`Low-thinking compaction failed (${reason}); using pi's default`, "warning");
    };

    let settings;
    try {
      settings = readSettings(ctx);
    } catch (error) {
      onFallback(error instanceof Error ? error.message : String(error));
      return;
    }

    return compactWithLowThinking({
      compact,
      event,
      model: ctx.model,
      streamSimple: (model, context, options) => ctx.modelRegistry.streamSimple(model, context, options),
      ...settings,
      onFallback,
    });
  });
}

// The context does not expose the session's settings, so read the same files.
function readSettings(ctx) {
  const settings = SettingsManager.create(ctx.cwd, getAgentDir(), { projectTrusted: ctx.isProjectTrusted() });
  const provider = settings.getProviderRetrySettings();
  return {
    retry: settings.getRetrySettings(),
    requestOptions: {
      timeoutMs: provider.timeoutMs ?? (settings.getHttpIdleTimeoutMs() || NO_TIMEOUT_MS),
      maxRetries: provider.maxRetries,
      maxRetryDelayMs: provider.maxRetryDelayMs,
    },
  };
}
