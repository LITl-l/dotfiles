import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

import agentCompatExtension from "./index.ts";

function write(path: string, content: string): string {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content);
  return path;
}

const skill = (dir: string, name: string) =>
  write(join(dir, name, "SKILL.md"), `---\nname: ${name}\ndescription: A skill.\n---\n`);

async function discover(home: string, cwd: string) {
  const handlers = new Map<string, Function>();
  agentCompatExtension({ on: (name: string, handler: Function) => handlers.set(name, handler) } as any);

  const originalHome = process.env.HOME;
  process.env.HOME = home;
  try {
    return await handlers.get("resources_discover")!({ cwd });
  } finally {
    process.env.HOME = originalHome;
  }
}

/** A home with one listed and one unlisted skill, globally and in a plugin, and a project below it. */
function fixture() {
  const home = mkdtempSync(join(tmpdir(), "pi-agent-compat-home-"));
  const plugin = join(home, ".claude/plugins/cache/market/super/1.0.0");
  const project = join(home, "work/project");
  const cwd = join(project, "src");
  mkdirSync(cwd, { recursive: true });
  write(
    join(home, ".claude/plugins/installed_plugins.json"),
    JSON.stringify({ plugins: { "super@market": [{ installPath: plugin }] } }),
  );
  skill(join(home, ".claude/skills"), "pdf");
  skill(join(plugin, "skills"), "writing-plans");

  return {
    home,
    cwd,
    treg: skill(join(home, ".claude/skills"), "treg"),
    debugging: skill(join(plugin, "skills"), "systematic-debugging"),
    projectSkills: dirname(dirname(skill(join(project, ".claude/skills"), "deploy"))),
    prompts: [
      join(home, ".claude/commands"),
      join(plugin, "commands"),
      join(project, ".claude/commands"),
    ].map((dir) => dirname(write(join(dir, "do.md"), "Do it."))),
  };
}

test("passes listed global skills and all project skills, without the $HOME ancestor", async () => {
  const { home, cwd, treg, debugging, projectSkills } = fixture();
  const { skillPaths } = await discover(home, cwd);

  assert.deepEqual(skillPaths, [treg, debugging, projectSkills]);
});

test("filters global skills when the cwd is $HOME itself", async () => {
  const { home, treg, debugging } = fixture();
  const { skillPaths } = await discover(home, home);

  assert.deepEqual(skillPaths, [treg, debugging]);
});

test("leaves prompt templates unfiltered", async () => {
  const { home, cwd, prompts } = fixture();
  const { promptPaths } = await discover(home, cwd);

  assert.deepEqual(promptPaths, prompts);
});

test("finds a listed skill of a directory-marketplace plugin that is missing from the cache", async () => {
  const { home, cwd } = fixture();
  const market = join(home, "dotfiles/marketplace");
  write(
    join(home, ".claude/plugins/installed_plugins.json"),
    JSON.stringify({ plugins: { "jj-master@local": [{ installPath: join(home, "gone") }] } }),
  );
  write(
    join(home, ".claude/plugins/known_marketplaces.json"),
    JSON.stringify({ local: { installLocation: market } }),
  );
  write(
    join(market, ".claude-plugin/marketplace.json"),
    JSON.stringify({ plugins: [{ name: "jj-master", source: "./plugins/jj-master" }] }),
  );
  const jj = skill(join(market, "plugins/jj-master/skills"), "jj");
  skill(join(market, "plugins/jj-master/skills"), "jj-pr");

  const { skillPaths } = await discover(home, cwd);
  assert.ok(skillPaths.includes(jj));
  assert.ok(!skillPaths.some((path: string) => path.includes("jj-pr")));
});

test("works in a home with no Claude Code files", async () => {
  const home = mkdtempSync(join(tmpdir(), "pi-agent-compat-empty-"));
  assert.deepEqual(await discover(home, home), { skillPaths: [], promptPaths: [] });
});
