import { existsSync, lstatSync, readdirSync, readFileSync, realpathSync } from "node:fs";
import { isAbsolute, join, relative, resolve } from "node:path";
import { tool } from "./types.ts";
import type { SkillMeta, Tool } from "./types.ts";

const maxSkillBytes = 64 << 10;

// Parses YAML frontmatter (`--- ... ---`) at the top of a SKILL.md without external dependencies.
// Handles plain values, single/double-quoted values, and YAML block scalars (`|` / `>`).
export function parseFrontmatter(content: string): Record<string, string> {
  const normalized = content.replace(/\r\n/gu, "\n");
  if (!normalized.startsWith("---\n")) return {};
  const end = normalized.indexOf("\n---", 4);
  if (end < 0) return {};
  const block = normalized.slice(4, end).split("\n");
  const fields: Record<string, string> = {};
  for (let i = 0; i < block.length; i++) {
    const line = block[i]!;
    const match = /^([A-Za-z0-9_-]+)\s*:\s*(.*)$/u.exec(line);
    if (!match) continue;
    const key = match[1]!;
    let value = match[2]!.trim();
    if (value === "|" || value === ">" || value === "|-" || value === ">-") {
      const folded = value.startsWith(">");
      const lines: string[] = [];
      while (i + 1 < block.length && (/^[ \t]+/u.test(block[i + 1]!) || block[i + 1]!.trim() === "")) {
        i++;
        lines.push(block[i]!.trim());
      }
      value = lines.join(folded ? " " : "\n").trim();
    } else if ((value.startsWith("\"") && value.endsWith("\"")) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    fields[key] = value;
  }
  return fields;
}

function readSkillAt(dir: string): SkillMeta | undefined {
  const skillFile = join(dir, "SKILL.md");
  if (!existsSync(skillFile)) return undefined;
  try {
    const realDir = realpathSync(dir);
    const realFile = realpathSync(skillFile);
    const raw = readFileSync(realFile, "utf8");
    const meta = parseFrontmatter(raw);
    const name = (meta.name || dir.split("/").filter(Boolean).at(-1) || "").trim();
    const description = (meta.description || "").replace(/\s+/gu, " ").trim();
    if (!name || !description) return undefined;
    return { name, description, path: realFile, dir: realDir };
  } catch {
    return undefined;
  }
}

/**
 * Discovers `SKILL.md` skills inside one or more root directories (e.g. `~/.agents/skills`, `~/.claude/skills`).
 * Later roots override earlier ones when skill names collide. Supports symlinks and one-level nested category folders.
 */
export function discoverSkills(roots: readonly string[]): SkillMeta[] {
  const byName = new Map<string, SkillMeta>();
  const scan = (root: string, depth: number) => {
    if (!root || !existsSync(root)) return;
    let entries;
    try {
      entries = readdirSync(root, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (entry.name.startsWith(".")) continue;
      const full = join(root, entry.name);
      let isDir = entry.isDirectory();
      if (!isDir && entry.isSymbolicLink()) {
        try {
          isDir = lstatSync(realpathSync(full)).isDirectory();
        } catch {
          continue;
        }
      }
      if (!isDir) continue;
      const skill = readSkillAt(full);
      if (skill) {
        byName.set(skill.name, skill);
      } else if (depth < 1) {
        scan(full, depth + 1);
      }
    }
  };
  for (const root of roots) scan(root, 0);
  return [...byName.values()].sort((a, b) => a.name.localeCompare(b.name));
}

/**
 * Names the discovered skills; what each is for, and its instructions, are loaded on demand via the `skill` tool. Their
 * descriptions were half of what every message carried. What the user asks for again and again is found by its Howto note, whose
 * description holds the user's words for it, not by a skill recognized from half a description (2026-12-23, #508).
 */
export function formatSkillsPrompt(skills: readonly SkillMeta[]): string {
  if (!skills.length) return "";
  return "Skills, by name. When one may fit what is asked, call `skill` with its name; it begins with what it is for: " +
    skills.map(({ name }) => name).join(", ");
}

export const skillToolDefinition: Tool = tool(
  "skill",
  "Load a skill's SKILL.md instructions (or a relative reference file inside that skill's directory) by skill name.",
  ["name"],
  {
    name: { type: "string", description: "Skill name from the available skills list" },
    file: { type: "string", description: "Optional relative path inside the skill directory, e.g. references/api.md" },
  },
);

/** Reads a skill's SKILL.md or a path-checked relative file inside its directory. */
export function loadSkillFile(skills: readonly SkillMeta[], name: string, relFile?: string): { name: string; dir: string; file: string; content: string; truncated?: boolean } {
  const skill = skills.find(item => item.name === name);
  if (!skill) throw new Error(`unknown skill: ${name}`);
  const targetRel = relFile?.trim() || "SKILL.md";
  if (isAbsolute(targetRel)) throw new Error("skill file path must be relative");
  const candidate = resolve(skill.dir, targetRel);
  const rel = relative(skill.dir, candidate);
  if (rel.startsWith("..") || isAbsolute(rel)) throw new Error("skill file escapes the skill directory");
  if (!existsSync(candidate)) throw new Error(`skill file not found: ${targetRel}`);
  const realTarget = realpathSync(candidate);
  const realRel = relative(skill.dir, realTarget);
  if (realRel.startsWith("..") || isAbsolute(realRel)) throw new Error("skill file symlink escapes the skill directory");
  let content = readFileSync(realTarget, "utf8");
  let truncated = false;
  if (Buffer.byteLength(content) > maxSkillBytes) {
    content = content.slice(0, maxSkillBytes) + "\n…（技能文件内容已截断）";
    truncated = true;
  }
  return { name: skill.name, dir: skill.dir, file: realRel, content, ...(truncated ? { truncated } : {}) };
}
