export const LOCAL_PROVIDER = "local-llama";

const LEVELS_ABOVE_LOW = new Set(["medium", "high", "xhigh", "max"]);

export function shouldLowerThinking(provider: string | undefined, level: string | undefined): boolean {
  return provider === LOCAL_PROVIDER && level !== undefined && LEVELS_ABOVE_LOW.has(level);
}

/**
 * Restores the file lists of the previous compaction when an extension wrote it.
 * pi carries them forward only from entries it wrote itself, so without this
 * each low-thinking compaction would make the next one forget earlier files.
 */
export function carryFileLists(preparation: any, branchEntries: any[]): void {
  const previous = branchEntries.findLast((entry) => entry.type === "compaction");
  if (!previous?.fromHook) return;
  const { readFiles, modifiedFiles } = previous.details ?? {};
  if (!Array.isArray(readFiles) || !Array.isArray(modifiedFiles)) return;
  for (const file of readFiles) preparation.fileOps.read.add(file);
  for (const file of modifiedFiles) preparation.fileOps.edited.add(file);
}

type StreamFn = (model: any, context: any, options: any) => any;

export interface LowThinkingCompactionInput {
  /** pi's exported compact(); injected so the unit tests need no pi. */
  compact: (...args: any[]) => Promise<any>;
  event: { preparation: any; customInstructions?: string; signal: AbortSignal };
  model: any;
  streamSimple: StreamFn;
  /** Per-request timeout and provider retries, which pi's own stream function adds. */
  requestOptions: Record<string, unknown>;
  retry: any;
  onFallback: (reason: string) => void;
}

/**
 * Runs pi's own compaction at low thinking. Resolves to a session_before_compact
 * result, or to undefined to let pi run its default compaction.
 */
export async function compactWithLowThinking(input: LowThinkingCompactionInput) {
  const { event, model, onFallback } = input;
  const { preparation, customInstructions, signal } = event;

  // compact() appends file lists and split-turn headings, so an empty model
  // answer does not show in the summary it returns; look at each answer instead.
  let emptyAnswer = false;
  const streamFn: StreamFn = async (requestModel, context, options) => {
    const stream = input.streamSimple(requestModel, context, { ...input.requestOptions, ...options });
    const answer = await stream.result();
    if (answer.stopReason === "stop" && !hasText(answer)) emptyAnswer = true;
    return stream;
  };

  let compaction;
  try {
    compaction = await input.compact(
      preparation,
      model,
      // No key, headers or env: like pi's own stream function, streamSimple
      // resolves auth per request and would take these as explicit overrides.
      undefined,
      undefined,
      customInstructions,
      signal,
      "low",
      streamFn,
      undefined,
      input.retry,
    );
  } catch (error) {
    if (signal.aborted) return { cancel: true };
    onFallback(error instanceof Error ? error.message : String(error));
    return undefined;
  }

  // An aborted request resolves with partial text instead of throwing.
  if (signal.aborted) return { cancel: true };
  if (emptyAnswer || !compaction?.summary?.trim()) {
    onFallback("the summary was empty");
    return undefined;
  }
  return { compaction };
}

function hasText(message: any): boolean {
  return message.content.some((block: any) => block.type === "text" && block.text.trim() !== "");
}
