/**
 * Runs the local-video command and turns its JSON lines into text.
 */

import { spawn } from "node:child_process";

/** After SIGTERM the command stops the engine and waits until its VRAM is free. */
const KILL_DELAY_MS = 15_000;

export type Clip = {
  id: string;
  path: string;
  quality: string;
  width: number;
  height: number;
  frames: number;
  fps: number;
  seed: number;
  took_s: number;
  note?: string;
  [key: string]: unknown;
};

export type Progress = { step: number; steps: number; left_s: number };

export function formatProgress({ step, steps, left_s }: Progress): string {
  const left = left_s >= 90 ? `${Math.round(left_s / 60)} min` : `${Math.max(5, Math.ceil(left_s / 5) * 5)} s`;
  const stage = step === 0 ? "loading the video model" : step < steps ? `step ${step} of ${steps}` : "finishing";
  return `${stage}, about ${left} left`;
}

/** What the model reads: short, because it stays in the context. */
export function formatClip(clip: Clip): string {
  const seconds = (clip.frames / clip.fps).toFixed(1);
  return [
    `Made ${clip.quality} clip ${clip.id} (${clip.width}x${clip.height}, ${seconds} s with sound, seed ${clip.seed}): ${clip.path}`,
    ...(clip.note ? [clip.note] : []),
    `You cannot see it. Give the user the path and ask what to change; for a change, call make_video with from "${clip.id}".`,
  ].join("\n");
}

/** Resolves with the clip; rejects with a message for the model. */
export function makeClip(
  request: Record<string, unknown>,
  { signal, onProgress, command = "local-video" }: { signal?: AbortSignal; onProgress?: (progress: Progress) => void; command?: string } = {},
): Promise<Clip> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) return reject(new Error("Cancelled before it started."));

    const child = spawn(command, ["make", "--json"], { stdio: ["pipe", "pipe", "pipe"] });
    let clip: Clip | undefined;
    let error: string | undefined;
    let rest = "";
    let stderr = "";
    let killTimer: NodeJS.Timeout | undefined;

    const readLine = (line: string) => {
      let event;
      try {
        event = JSON.parse(line);
      } catch {
        return;
      }
      if (event.clip) clip = event.clip;
      else if (event.error) error = event.error;
      else if (typeof event.step === "number") onProgress?.(event);
    };
    const stop = () => {
      child.kill("SIGTERM");
      killTimer = setTimeout(() => child.kill("SIGKILL"), KILL_DELAY_MS);
    };
    signal?.addEventListener("abort", stop, { once: true });

    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk) => {
      const lines = (rest + chunk).split("\n");
      rest = lines.pop() ?? "";
      lines.forEach(readLine);
    });
    child.stderr.setEncoding("utf8");
    child.stderr.on("data", (chunk) => {
      stderr = (stderr + chunk).slice(-500);
    });
    // The command may refuse the request before it has read it.
    child.stdin.on("error", () => {});
    child.stdin.end(JSON.stringify(request));

    const finish = (failure?: string) => {
      clearTimeout(killTimer);
      signal?.removeEventListener("abort", stop);
      if (clip) resolve(clip);
      else if (signal?.aborted) reject(new Error("Cancelled. No clip was made."));
      else reject(new Error(`No clip was made: ${error ?? failure}`));
    };
    child.on("error", (cause) => finish(`cannot run ${command} (${cause.message})`));
    child.on("close", (code) => finish(stderr.trim() || `${command} ended with exit code ${code}`));
  });
}
