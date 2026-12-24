import { getAgentDir, SettingsManager } from "@earendil-works/pi-coding-agent";

// What pi passes when httpIdleTimeoutMs is 0, its "no timeout" value.
const NO_TIMEOUT_MS = 2147483647;

/**
 * What pi's own summary requests use. The extension context does not expose the
 * session's settings manager, so this reads the same files.
 */
export function readSummarySettings(ctx: any) {
  const settings = SettingsManager.create(ctx.cwd, getAgentDir(), { projectTrusted: ctx.isProjectTrusted() });
  const provider = settings.getProviderRetrySettings();
  return {
    compaction: settings.getCompactionSettings(ctx.model),
    retry: settings.getRetrySettings(),
    requestOptions: {
      timeoutMs: provider.timeoutMs ?? (settings.getHttpIdleTimeoutMs() || NO_TIMEOUT_MS),
      maxRetries: provider.maxRetries,
      maxRetryDelayMs: provider.maxRetryDelayMs,
    },
  };
}
