// @ts-nocheck
/**
 * Compacts local-llama sessions at low thinking.
 *
 * pi summarizes at the session's thinking level and has no setting for it. On
 * the local model that spends minutes of reasoning on a summary. Prompts, cut
 * point, file lists and previous-summary merging all stay pi's own.
 */
import { compact } from "@earendil-works/pi-coding-agent";

import { carryFileLists, compactWithLowThinking, shouldLowerThinking } from "./core.ts";
import { readSummarySettings } from "./settings.ts";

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
      settings = readSummarySettings(ctx);
    } catch (error) {
      onFallback(error instanceof Error ? error.message : String(error));
      return;
    }

    return compactWithLowThinking({
      compact,
      event,
      model: ctx.model,
      streamSimple: (model, context, options) => ctx.modelRegistry.streamSimple(model, context, options),
      requestOptions: settings.requestOptions,
      retry: settings.retry,
      onFallback,
    });
  });
}
