import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { projectSkillDirs, selectGlobalSkills, skillName } from "./core.ts";

const tempDir = () => mkdtempSync(join(tmpdir(), "pi-agent-compat-test-"));

function addSkill(root: string, path: string, name = path): string {
  const dir = join(root, path);
  mkdirSync(dir, { recursive: true });
  const file = join(dir, "SKILL.md");
  writeFileSync(file, `---\nname: ${name}\ndescription: A skill.\n---\n`);
  return file;
}

test("selects listed skills only, including nested ones", () => {
  const root = tempDir();
  const jj = addSkill(root, "jj");
  const nested = addSkill(root, "synced/account/treg", "treg");
  addSkill(root, "pdf");

  assert.deepEqual(selectGlobalSkills([root], ["jj", "treg"]).sort(), [jj, nested].sort());
});

test("skips a listed skill that is not installed and a directory that does not exist", () => {
  const root = tempDir();
  const jj = addSkill(root, "jj");

  assert.deepEqual(selectGlobalSkills([join(root, "absent"), root], ["jj", "not-installed"]), [jj]);
});

test("loads a skill once when several directories have it", () => {
  const first = tempDir();
  const second = tempDir();
  const winner = addSkill(first, "jj");
  addSkill(second, "jj");

  assert.deepEqual(selectGlobalSkills([first, second], ["jj"]), [winner]);
});

test("matches the frontmatter name, falling back to the directory name", () => {
  const root = tempDir();
  const renamed = addSkill(root, "some-dir", '"jj"');
  assert.equal(skillName(renamed, "some-dir"), "jj");
  assert.deepEqual(selectGlobalSkills([root], ["jj"]), [renamed]);

  writeFileSync(renamed, "---\ndescription: No name.\n---\nname: not-frontmatter\n");
  assert.equal(skillName(renamed, "some-dir"), "some-dir");
});

test("ends on a symlink loop", () => {
  const root = tempDir();
  const jj = addSkill(root, "jj");
  symlinkSync(root, join(root, "loop"));

  assert.deepEqual(selectGlobalSkills([root], ["jj"]), [jj]);
});

test("keeps project skill directories and drops a link to a global one", () => {
  const global = tempDir();
  const project = tempDir();
  const link = join(tempDir(), "skills");
  symlinkSync(global, link);

  assert.deepEqual(projectSkillDirs([project, global, link], [global]), [project]);
});
