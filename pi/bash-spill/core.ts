/**
 * Shortens large bash output and keeps the full text in a file.
 */

import { createHash, randomBytes } from "node:crypto";
import { chmod, mkdir, open, readdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";

/** Results with more characters than this are shortened. */
export const SPILL_THRESHOLD = 10_000;
/** Characters kept from the beginning and the end. */
export const HEAD_CHARS = 2_000;
export const TAIL_CHARS = 3_000;

/** Spill files older than this, or beyond this many, are deleted. */
export const MAX_AGE_MS = 7 * 24 * 60 * 60 * 1000;
export const MAX_FILES = 500;

const SPILL_FILE = /^bash-[0-9a-f]{32}\.log(\.[0-9a-f]+\.tmp)?$/;

// What pi's bash tool appends to the output, always at the very end. Bounded, so
// that output which looks like a status cannot pass a long line off as one.
const STATUS =
  /(?:^|\n\n)Command (?:aborted|exited with code \d+|terminated without an exit code|timed out after [^\n]{1,300})$/;
const TRUNCATION_NOTICE =
  /\n\n\[Showing (?:lines|last) [^\n]{1,300}\. (?:Full output: ([^\n]{1,500})|Could not save the full output: [^\n]{1,500})\]$/;

export type BashResult = {
  content: Array<{ type: string; text?: string; [key: string]: unknown }>;
  details?: { truncation?: Record<string, unknown>; fullOutputPath?: string; [key: string]: unknown };
  isError?: boolean;
};

const isHighSurrogate = (code: number) => code >= 0xd800 && code <= 0xdbff;
const isLowSurrogate = (code: number) => code >= 0xdc00 && code <= 0xdfff;

/** First `max` characters, ending at a line break when one is in the second half. */
export function takeHead(text: string, max: number): string {
  if (text.length <= max) return text;
  const end = isHighSurrogate(text.charCodeAt(max - 1)) ? max - 1 : max;
  const head = text.slice(0, end);
  const newline = head.lastIndexOf("\n");
  return newline >= max / 2 ? head.slice(0, newline) : head;
}

/** Last `max` characters, starting after a line break when one is in the first half. */
export function takeTail(text: string, max: number): string {
  if (text.length <= max) return text;
  const start = text.length - max;
  const tail = text.slice(isLowSurrogate(text.charCodeAt(start)) ? start + 1 : start);
  const newline = tail.indexOf("\n");
  return newline !== -1 && newline < max / 2 ? tail.slice(newline + 1) : tail;
}

/** Splits pi's own notice and the exit status off the command's output. */
export function splitOutput(text: string, isError: boolean, truncatedByPi: boolean) {
  const status = isError ? (text.match(STATUS)?.[0] ?? "") : "";
  const beforeStatus = text.slice(0, text.length - status.length);
  // A stopped command loses its details, so only its text can tell that pi
  // truncated it. Elsewhere a notice without details is the command's own output.
  const stopped = status !== "" && !status.includes("Command exited with code");
  const notice = truncatedByPi || stopped ? beforeStatus.match(TRUNCATION_NOTICE) : null;
  const body = notice ? beforeStatus.slice(0, notice.index) : beforeStatus;
  return { body, suffix: (notice?.[0] ?? "") + status, hasNotice: notice !== null, noticePath: notice?.[1] };
}

async function readRange(path: string, position: number, length: number): Promise<Buffer> {
  const file = await open(path, "r");
  try {
    const buffer = Buffer.alloc(length);
    const { bytesRead } = await file.read(buffer, 0, length, position);
    return buffer.subarray(0, bytesRead);
  } finally {
    await file.close();
  }
}

/**
 * Whether the path in a truncation notice is pi's file for this very output. A
 * stopped command carries the path only in its text, where the command itself
 * could have printed a line of the same form.
 */
async function isOwnOutputFile(path: string, body: string): Promise<boolean> {
  if (dirname(path) !== tmpdir() || !/^pi-bash-[0-9a-f]+\.log$/.test(basename(path))) return false;
  const { size } = await stat(path);
  const start = Math.max(0, size - 8192);
  const end = new TextDecoder().decode(await readRange(path, start, size - start));
  return end.trimEnd().endsWith(body.trimEnd().slice(-1000));
}

/** pi's complete copy of output that it truncated itself, if it is there. */
async function findPiOutputFile(result: BashResult, body: string, noticePath: string | undefined) {
  const detailsPath = result.details?.fullOutputPath;
  const path = detailsPath ?? noticePath;
  if (!path) return undefined;
  try {
    const info = await stat(path);
    if (!info.isFile()) return undefined;
    if (!detailsPath && !(await isOwnOutputFile(path, body))) return undefined;
    // Four bytes are the longest UTF-8 character, and `stream` holds back one cut at the end.
    const start = new TextDecoder().decode(await readRange(path, 0, HEAD_CHARS * 4), { stream: true });
    return { path, bytes: info.size, start };
  } catch {
    return undefined;
  }
}

/** Saves `text` readable by the user only, and returns the path. */
export async function saveOutput(dir: string, text: string): Promise<string> {
  await mkdir(dir, { recursive: true, mode: 0o700 });
  await chmod(dir, 0o700);
  // Named by content: printing a spilled file again leads back to that file
  // instead of a new copy each time.
  const path = join(dir, `bash-${createHash("sha256").update(text).digest("hex").slice(0, 32)}.log`);
  const temporary = `${path}.${randomBytes(4).toString("hex")}.tmp`;
  try {
    await writeFile(temporary, text, { mode: 0o600, flag: "wx" });
    await rename(temporary, path);
  } catch (error) {
    await rm(temporary, { force: true }).catch(() => {});
    throw error;
  }
  return path;
}

/** Deletes old spill files. Other files in the directory are left alone. */
export async function cleanUp(dir: string, now = Date.now()): Promise<void> {
  const files: Array<{ path: string; mtimeMs: number }> = [];
  for (const name of await readdir(dir)) {
    if (!SPILL_FILE.test(name)) continue;
    const path = join(dir, name);
    // Another pi process may be cleaning up at the same time.
    const info = await stat(path).catch(() => undefined);
    if (info) files.push({ path, mtimeMs: info.mtimeMs });
  }
  files.sort((a, b) => b.mtimeMs - a.mtimeMs);
  await Promise.all(
    files
      .filter((file, index) => index >= MAX_FILES || now - file.mtimeMs > MAX_AGE_MS)
      .map((file) => rm(file.path, { force: true })),
  );
}

const formatNumber = (value: number) => value.toLocaleString("en-US");

/**
 * The replacement for a large bash result, or undefined to keep the original.
 * Throws when the full text cannot be saved.
 */
export async function spillBashResult(result: BashResult, dir: string) {
  const index = result.content.findIndex((block) => block.type === "text");
  const text = result.content[index]?.text;
  if (typeof text !== "string" || text.length <= SPILL_THRESHOLD) return undefined;

  const flagged = result.details?.truncation?.truncated === true;
  const { body, suffix, hasNotice, noticePath } = splitOutput(text, result.isError === true, flagged);
  const truncatedByPi = flagged || hasNotice;
  const piFile = truncatedByPi ? await findPiOutputFile(result, body, noticePath) : undefined;

  const path = piFile?.path ?? (await saveOutput(dir, body));
  const head = takeHead(piFile?.start ?? body, HEAD_CHARS);
  const tail = takeTail(body, TAIL_CHARS);
  const totalBytes = piFile?.bytes ?? Buffer.byteLength(body);
  const omittedBytes = totalBytes - Buffer.byteLength(head) - Buffer.byteLength(tail);

  const lost = truncatedByPi && !piFile;
  const marker = [
    `[Output shortened: ${formatNumber(omittedBytes)} of ${formatNumber(totalBytes)} bytes omitted here.`,
    lost
      ? `Only the end of the output could be saved, the beginning is lost: ${path}`
      : `Full output: ${path}`,
    `Search it with grep, or read it with offset/limit. If its lines are very long, use grep -o or cut -c. Printing over ${formatNumber(SPILL_THRESHOLD)} characters gets shortened again.]`,
  ].join("\n");
  const shortened = `${head}\n\n${marker}\n\n${tail}${suffix}`;
  if (shortened.length >= text.length) return undefined;

  const content = result.content.map((block, i) => (i === index ? { ...block, text: shortened } : block));
  // pi keeps its truncated text a second time in the details, which are saved in the session.
  const truncation = result.details?.truncation;
  const details = truncation ? { ...result.details, truncation: { ...truncation, content: "" } } : result.details;
  return { content, details };
}
