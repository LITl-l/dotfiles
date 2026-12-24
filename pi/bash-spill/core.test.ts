import test, { after } from "node:test";
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import {
  HEAD_CHARS,
  MAX_AGE_MS,
  MAX_FILES,
  SPILL_THRESHOLD,
  TAIL_CHARS,
  cleanUp,
  spillBashResult,
  takeHead,
  takeTail,
} from "./core.ts";

const tempDir = () => mkdtempSync(join(tmpdir(), "pi-bash-spill-test-"));
const textResult = (text: string, rest = {}) => ({ content: [{ type: "text", text }], ...rest });
const numberedLines = (count: number) => Array.from({ length: count }, (_, i) => `line ${i + 1}`).join("\n");
const savedPath = (text: string) => text.match(/(?:Full output|is lost): (\S+)/)![1]!;

/** A file named and placed like the ones pi's bash tool writes, so outside a test directory. */
function piOutputFile(content: string): string {
  const path = join(tmpdir(), `pi-bash-${randomBytes(8).toString("hex")}.log`);
  writeFileSync(path, content, { mode: 0o600 });
  after(() => rmSync(path, { force: true }));
  return path;
}

async function spill(result: any, dir = tempDir()) {
  const replacement = await spillBashResult(result, dir);
  assert.ok(replacement, "expected the result to be shortened");
  return { ...replacement, text: replacement.content[0]!.text as string, dir };
}

test("keeps a result at the threshold and shortens one above it", async () => {
  const dir = join(tempDir(), "unused");
  assert.equal(await spillBashResult(textResult("x".repeat(SPILL_THRESHOLD)), dir), undefined);
  assert.equal(existsSync(dir), false);

  await spill(textResult("x".repeat(SPILL_THRESHOLD + 1)));
});

test("leaves both ends, the omitted size and the path of the complete text", async () => {
  const output = numberedLines(5000);
  const { text } = await spill(textResult(output));

  assert.match(text, /^line 1\nline 2\n/);
  assert.match(text, /\nline 4999\nline 5000$/);
  assert.equal(readFileSync(savedPath(text), "utf8"), output);

  const [head, tail] = text.split(/\n\n\[Output shortened:[^\]]*\]\n\n/) as [string, string];
  const omitted = output.length - head.length - tail.length;
  assert.ok(text.includes(`${omitted.toLocaleString("en-US")} of ${output.length.toLocaleString("en-US")} bytes`));
  // Whole lines on both sides of the cut.
  assert.ok(output.startsWith(`${head}\n`) && output.endsWith(`\n${tail}`));
});

test("shortens output that is one huge line", async () => {
  const json = JSON.stringify(Array.from({ length: 5000 }, (_, id) => ({ id })));
  const { text } = await spill(textResult(json));

  assert.ok(text.length < HEAD_CHARS + TAIL_CHARS + 600);
  assert.ok(text.startsWith(json.slice(0, HEAD_CHARS)));
  assert.ok(text.endsWith(json.slice(-TAIL_CHARS)));
  assert.equal(readFileSync(savedPath(text), "utf8"), json);
});

test("does not cut inside a character", async () => {
  // Both offsets, so that a cut falls on each half of the surrogate pair.
  for (const prefix of ["", "a"]) {
    const output = prefix + "😀".repeat(SPILL_THRESHOLD);
    const { text } = await spill(textResult(output));
    assert.ok(text.isWellFormed());
    assert.equal(readFileSync(savedPath(text), "utf8"), output);
  }
  assert.equal(takeHead("a😀", 2), "a");
  assert.equal(takeTail("😀a", 2), "a");
});

test("keeps the exit status visible and out of the saved file", async () => {
  const output = numberedLines(3000);
  for (const status of ["Command exited with code 3", "Command aborted", "Command timed out after 5 seconds"]) {
    const { text } = await spill(textResult(`${output}\n\n${status}`, { isError: true }));
    assert.ok(text.endsWith(`line 3000\n\n${status}`));
    assert.equal(readFileSync(savedPath(text), "utf8"), output);
  }
});

test("points to pi's own file when pi already truncated the result", async () => {
  const full = numberedLines(20_000);
  const path = piOutputFile(full);
  const kept = full.split("\n").slice(-2000).join("\n");
  const notice = `\n\n[Showing lines 18001-20000 of 20000. Full output: ${path}]`;
  const { text, details, dir } = await spill(
    textResult(kept + notice, {
      details: { truncation: { truncated: true, content: kept, totalLines: 20_000 }, fullOutputPath: path },
    }),
  );

  assert.match(text, /^line 1\nline 2\n/, "the beginning comes from the complete file");
  assert.ok(text.endsWith(`line 20000${notice}`));
  assert.ok(text.includes(`of ${full.length.toLocaleString("en-US")} bytes`));
  assert.equal(savedPath(text), path);
  assert.deepEqual(readdirSync(dir), []);
  // The details are saved in the session and held the truncated text again.
  assert.equal(details!.truncation!.content, "");
  assert.equal(details!.truncation!.totalLines, 20_000);
  assert.equal(details!.fullOutputPath, path);
});

test("finds pi's file when a stopped command has it only in the text", async () => {
  const full = numberedLines(20_000);
  const path = piOutputFile(`${full}\n`);
  const kept = full.split("\n").slice(-2000).join("\n");
  const end = `\n\n[Showing lines 18001-20000 of 20000. Full output: ${path}]\n\nCommand timed out after 5 seconds`;
  const { text } = await spill(textResult(kept + end, { details: {}, isError: true }));

  assert.match(text, /^line 1\n/);
  assert.equal(savedPath(text), path);
  assert.ok(text.endsWith(end));
});

test("does not follow a path that a command printed itself", async () => {
  const other = piOutputFile("unrelated".repeat(5000));
  const fake = `${numberedLines(3000)}\n\n[Showing lines 1-2 of 3. Full output: ${other}]`;

  const finished = await spill(textResult(fake));
  assert.equal(readFileSync(savedPath(finished.text), "utf8"), fake);

  const stopped = await spill(textResult(`${fake}\n\nCommand aborted`, { isError: true }));
  assert.notEqual(savedPath(stopped.text), other);
});

test("says so when pi could not save the full output", async () => {
  const kept = numberedLines(2000);
  const notice = "\n\n[Showing lines 1-2000 of 9000. Could not save the full output: ENOSPC]";
  const { text } = await spill(
    textResult(kept + notice, { details: { truncation: { truncated: true, content: kept }, fullOutputError: "ENOSPC" } }),
  );

  assert.match(text, /Only the end of the output could be saved, the beginning is lost/);
  assert.doesNotMatch(text, /\nFull output:/);
  assert.ok(text.endsWith(notice));
  assert.equal(readFileSync(savedPath(text), "utf8"), kept);
});

test("saves files only the user can read, in a directory only the user can open", async () => {
  const dir = join(tempDir(), "state", "pi-bash-spill");
  const { text } = await spill(textResult("x".repeat(20_000)), dir);

  assert.equal(statSync(dir).mode & 0o777, 0o700);
  assert.equal(statSync(savedPath(text)).mode & 0o777, 0o600);
});

test("printing a spilled file again leads back to the same file", async () => {
  const dir = tempDir();
  const output = numberedLines(4000);
  const first = await spill(textResult(output), dir);
  const second = await spill(textResult(readFileSync(savedPath(first.text), "utf8")), dir);

  assert.equal(second.text, first.text);
  assert.equal(readdirSync(dir).length, 1);
});

test("leaves other content alone", async () => {
  const image = { type: "image", data: "x".repeat(20_000), mimeType: "image/png" };
  assert.equal(await spillBashResult({ content: [image] }, tempDir()), undefined);
  assert.equal(await spillBashResult({ content: [] }, tempDir()), undefined);

  const replacement = await spillBashResult(
    { content: [image, { type: "text", text: "y".repeat(20_000) }] },
    tempDir(),
  );
  assert.equal(replacement!.content[0], image);
});

test("rejects when the text cannot be saved", async () => {
  const file = join(tempDir(), "file");
  writeFileSync(file, "");
  await assert.rejects(spillBashResult(textResult("x".repeat(20_000)), join(file, "dir")));
});

test("deletes old files and files over the limit, and nothing else", async () => {
  const dir = tempDir();
  const now = Date.now();
  const add = (name: string, ageMs: number) => {
    writeFileSync(join(dir, name), "");
    utimesSync(join(dir, name), new Date(now - ageMs), new Date(now - ageMs));
    return name;
  };
  const spillName = (i: number) => `bash-${i.toString(16).padStart(32, "0")}.log`;

  for (let i = 0; i < MAX_FILES + 2; i++) add(spillName(i), (i + 1) * 1000);
  add(`${spillName(9999)}.ab12.tmp`, MAX_AGE_MS + 1000);
  add(spillName(9998), MAX_AGE_MS + 1000);
  add("notes.txt", MAX_AGE_MS + 1000);

  await cleanUp(dir, now);
  const left = readdirSync(dir);
  assert.equal(left.length, MAX_FILES + 1);
  assert.ok(left.includes("notes.txt"));
  assert.ok(left.includes(spillName(0)) && !left.includes(spillName(MAX_FILES)));
});
