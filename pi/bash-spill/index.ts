/**
 * Keeps large bash output out of a local model's small context window.
 *
 * Loaded globally by Home Manager at ~/.pi/agent/extensions/bash-spill/index.ts.
 */

// @ts-nocheck
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";

import { cleanUp, spillBashResult } from "./core.ts";

const PROVIDER = "local-llama";

function spillDir() {
  const state = process.env.XDG_STATE_HOME;
  return join(state && isAbsolute(state) ? state : join(homedir(), ".local", "state"), "pi-bash-spill");
}

export default function (pi) {
  pi.on("tool_result", async (event, ctx) => {
    if (event.toolName !== "bash" || ctx.model?.provider !== PROVIDER) return;
    // Another tool made this call: its result goes to that tool, not into the context.
    if (event.parentToolCallId) return;

    try {
      const dir = spillDir();
      const replacement = await spillBashResult(event, dir);
      if (replacement) await cleanUp(dir).catch(() => {});
      return replacement;
    } catch {
      // The full output in the context is better than none.
      return;
    }
  });
}
