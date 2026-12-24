/**
 * Skill selection for the agent-compat extension.
 */

import { readdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import { join } from "node:path";

/**
 * The only global and plugin skills pi loads. Every loaded skill puts its name,
 * description and path into the system prompt, and passing all of them on cost
 * about 30K characters of a small local context window.
 *
 * Skills of the project being worked on are not filtered.
 */
export const GLOBAL_SKILL_ALLOWLIST = [
  "jj",
  "treg",
  "systematic-debugging",
  "test-driven-development",
  "verification-before-completion",
];

function realPath(path: string): string {
  try {
    return realpathSync(path);
  } catch {
    return path;
  }
}

/** The name pi gives a skill: frontmatter `name`, else the directory name. */
export function skillName(skillFile: string, dirName: string): string {
  try {
    const frontmatter = readFileSync(skillFile, "utf8").match(/^\uFEFF?---\r?\n([\s\S]*?)\r?\n---/)?.[1] ?? "";
    const name = frontmatter.match(/^name:[ \t]*(["']?)(.*?)\1[ \t]*$/m)?.[2];
    return name || dirName;
  } catch {
    return dirName;
  }
}

/** Every SKILL.md below `dir`, found the way pi does: a skill's own subdirectories are not searched. */
function findSkillFiles(dir: string, dirName: string, seen: Set<string>): Array<{ name: string; file: string }> {
  // A symlink loop would otherwise recurse until the path is too long.
  const real = realPath(dir);
  if (seen.has(real)) return [];
  seen.add(real);

  let entries: string[];
  try {
    entries = readdirSync(dir).sort();
  } catch {
    return [];
  }

  if (entries.includes("SKILL.md")) {
    const file = join(dir, "SKILL.md");
    return [{ name: skillName(file, dirName), file }];
  }

  return entries.flatMap((entry) => {
    if (entry.startsWith(".") || entry === "node_modules") return [];
    const path = join(dir, entry);
    try {
      if (!statSync(path).isDirectory()) return [];
    } catch {
      return [];
    }
    return findSkillFiles(path, entry, seen);
  });
}

/**
 * SKILL.md paths of the allowlisted skills in `dirs`. The first directory that
 * has a skill wins, and a skill that is not installed is simply absent.
 */
export function selectGlobalSkills(dirs: string[], allowlist: string[] = GLOBAL_SKILL_ALLOWLIST): string[] {
  const seen = new Set<string>();
  const selected = new Map<string, string>();
  for (const dir of dirs) {
    for (const { name, file } of findSkillFiles(dir, "", seen)) {
      if (allowlist.includes(name) && !selected.has(name)) selected.set(name, file);
    }
  }
  return [...selected.values()];
}

/**
 * Drops the global directories from the ones found walking up from the cwd: for
 * a cwd below $HOME that walk ends in ~/.claude/skills, which would bring every
 * filtered skill back.
 */
export function projectSkillDirs(ancestorSkillDirs: string[], globalDirs: string[]): string[] {
  const global = new Set(globalDirs.map(realPath));
  return ancestorSkillDirs.filter((dir) => !global.has(realPath(dir)));
}
