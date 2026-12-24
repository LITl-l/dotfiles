import { createHash, randomBytes } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, isAbsolute, join } from "node:path";

import type { Carried, Status } from "./core.ts";

export const HISTORY_LIMIT = 20;

const STATE_FILE = "current.json";

/**
 * Bookkeeping for the project's current handoff. The handoff itself is a
 * Markdown file that never changes once written, so a path seen in an old
 * session stays valid for as long as the history keeps it.
 */
export interface HandoffState {
  id: string;
  file: string;
  status: Status;
  created: string;
  goal: string;
  /** Entries that put other extensions' session settings back in place. */
  settings: Array<{ customType: string; data: any }>;
  /** The session that took the handoff up. */
  successor?: string;
  carried: Carried;
}

export function projectDir(cwd: string, env: Record<string, string | undefined> = process.env): string {
  const stateHome = env.XDG_STATE_HOME && isAbsolute(env.XDG_STATE_HOME) ? env.XDG_STATE_HOME : join(homedir(), ".local", "state");
  let project = cwd;
  try {
    project = realpathSync(cwd);
  } catch {
    // A deleted directory still has handoffs under the name it had.
  }
  const name = basename(project).replace(/[^\w.-]/g, "_") || "root";
  const hash = createHash("sha256").update(project).digest("hex").slice(0, 12);
  return join(stateHome, "pi-handoff", `${name}-${hash}`);
}

export function readCurrent(dir: string): HandoffState | undefined {
  try {
    const state = JSON.parse(readFileSync(join(dir, STATE_FILE), "utf8"));
    return typeof state?.id === "string" && existsSync(state.file) ? state : undefined;
  } catch {
    return undefined;
  }
}

/** Writes a handoff and makes it the current one. The result takes both back. */
export function writeHandoff(
  dir: string,
  content: string,
  state: Omit<HandoffState, "id" | "file">,
): { state: HandoffState; rollback: () => void } {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  // The mode above does not apply to directories that already exist.
  chmodSync(join(dir, ".."), 0o700);
  chmodSync(dir, 0o700);

  const id = `${state.created.replace(/[-:]|\.\d+Z$/g, "")}-${randomBytes(3).toString("hex")}`;
  const file = join(dir, `${id}.md`);
  const current: HandoffState = { ...state, id, file };
  const previous = readCurrent(dir);
  const rollback = () => {
    rmSync(file, { force: true });
    if (previous) saveState(dir, previous);
    else rmSync(join(dir, STATE_FILE), { force: true });
  };

  try {
    writeFileSync(file, content, { mode: 0o600, flag: "wx" });
    saveState(dir, current);
  } catch (error) {
    rmSync(file, { force: true });
    throw error;
  }
  return { state: current, rollback };
}

/** Changes the current handoff, unless another session has written a newer one. */
export function updateCurrent(dir: string, id: string, change: Partial<HandoffState>): void {
  const current = readCurrent(dir);
  if (current?.id === id) saveState(dir, { ...current, ...change });
}

export function pruneHistory(dir: string): void {
  // Names start with the time of creation, so they sort by age.
  const files = readdirSync(dir).filter((name) => name.endsWith(".md")).sort();
  for (const name of files.slice(0, -HISTORY_LIMIT)) rmSync(join(dir, name), { force: true });
}

function saveState(dir: string, state: HandoffState): void {
  const temporary = join(dir, `${STATE_FILE}.${process.pid}.tmp`);
  try {
    writeFileSync(temporary, `${JSON.stringify(state, null, 2)}\n`, { mode: 0o600 });
    renameSync(temporary, join(dir, STATE_FILE));
  } catch (error) {
    rmSync(temporary, { force: true });
    throw error;
  }
}
