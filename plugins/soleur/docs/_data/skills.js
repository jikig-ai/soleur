import { readdirSync, readFileSync, statSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

import yaml from "yaml";

const __dirname = dirname(fileURLToPath(import.meta.url));

// Category mapping -- update here when skills are added/reorganized
// Source of truth: plugins/soleur/docs/pages/skills.njk (renders at /skills/)
// Last verified: 2026-09-18 (4 categories, 100 skills)
const SKILL_CATEGORIES = {
  // Content & Release (22)
  "brainstorm-techniques": "Review & Planning",
  "campaign-calendar": "Content & Release",
  changelog: "Content & Release",
  community: "Content & Release",
  compound: "Content & Release",
  "compound-capture": "Content & Release",
  "content-writer": "Content & Release",
  "deploy-docs": "Content & Release",
  "discord-content": "Content & Release",
  "every-style-editor": "Content & Release",
  "feature-tweet": "Content & Release",
  "feature-video": "Content & Release",
  "file-todos": "Content & Release",
  "gemini-imagegen": "Content & Release",
  growth: "Content & Release",
  "legal-audit": "Content & Release",
  "legal-generate": "Content & Release",
  "operator-digest": "Content & Release",
  "operator-rephrase": "Content & Release",
  "release-announce": "Content & Release",
  "release-docs": "Content & Release",
  "seo-aeo": "Content & Release",
  "social-distribute": "Content & Release",
  triage: "Content & Release",

  // Development (17)
  "agent-native-architecture": "Development",
  "agent-native-audit": "Development",
  "andrew-kane-gem-writer": "Development",
  "ai-elements": "Development",
  "atdd-developer": "Development",
  "code-to-prd": "Development",
  "dhh-rails-style": "Development",
  "docs-site": "Development",
  "dspy-ruby": "Development",
  "frontend-design": "Development",
  mastra: "Development",
  "nextjs-react": "Development",
  "pencil-setup": "Development",
  "provider-skills": "Development",
  "skill-creator": "Development",
  "spec-templates": "Development",
  "typescript-node": "Development",
  "user-story-writer": "Development",

  // Review & Planning (16)
  architecture: "Review & Planning",
  brainstorm: "Review & Planning",
  "competitive-analysis": "Review & Planning",
  "deepen-plan": "Review & Planning",
  "eval-harness": "Review & Planning",
  "frontend-anti-slop": "Review & Planning",
  "gdpr-gate": "Review & Planning",
  "heal-skill": "Review & Planning",
  "model-launch-review": "Review & Planning",
  plan: "Review & Planning",
  "plan-review": "Review & Planning",
  "product-roadmap": "Review & Planning",
  review: "Review & Planning",
  "skill-security-scan": "Review & Planning",
  "ux-audit": "Review & Planning",

  // Workflow (41)
  "admin-ip-refresh": "Workflow",
  "agent-browser": "Workflow",
  "fix-issue": "Workflow",
  "archive-kb": "Workflow",
  deploy: "Workflow",
  "drain-labeled-backlog": "Workflow",
  "cve-exposure": "Workflow",
  "flag-create": "Workflow",
  "flag-delete": "Workflow",
  "flag-list": "Workflow",
  "flag-set-role": "Workflow",
  "git-worktree": "Workflow",
  incident: "Workflow",
  invoice: "Workflow",
  "kb-glossary": "Workflow",
  "kb-search": "Workflow",
  "launch-check": "Workflow",
  "linear-fetch": "Workflow",
  "merge-pr": "Workflow",
  "one-shot": "Workflow",
  postmerge: "Workflow",
  preflight: "Workflow",
  "questionnaire-generate": "Workflow",
  "operator-bootstrap": "Workflow",
  "provision-cloudflare": "Workflow",
  "provision-doppler": "Workflow",
  "provision-github": "Workflow",
  "provision-hetzner": "Workflow",
  qa: "Workflow",
  rclone: "Workflow",
  schedule: "Workflow",
  "reproduce-bug": "Workflow",
  "harvest-debt": "Workflow",
  "resolve-debt": "Workflow",
  "resolve-parallel": "Workflow",
  "resolve-pr-parallel": "Workflow",
  "resolve-todo-parallel": "Workflow",
  ship: "Workflow",
  "trigger-cron": "Workflow",
  "cron-list": "Workflow",
  "cron-delete": "Workflow",
  "user-set-role": "Workflow",
  work: "Workflow",
  "test-browser": "Workflow",
  "test-fix-loop": "Workflow",
  "verification-scaffold": "Workflow",
  "xcode-test": "Workflow",
};

// CSS variable for category dot color
const CATEGORY_CSS_VARS = {
  "Content & Release": "var(--cat-content)",
  Development: "var(--cat-tools)",
  "Review & Planning": "var(--cat-review)",
  Workflow: "var(--cat-workflow)",
};

// Slug for anchor IDs
const CATEGORY_SLUGS = {
  "Content & Release": "content-release",
  Development: "development",
  "Review & Planning": "review-planning",
  Workflow: "workflow",
};

function parseFrontmatter(content) {
  const match = content.match(/^---\n([\s\S]*?)\n---/);
  if (!match) return {};
  return yaml.parse(match[1]);
}

function cleanDescription(desc) {
  if (!desc) return "";
  // Remove common skill description prefixes
  let cleaned = desc
    .replace(/^This skill should be used when\s+/i, "")
    .replace(/^This skill should be used before\s+/i, "")
    .replace(/^Use this skill when\s+/i, "")
    .replace(/^Use this when\s+/i, "");
  // Take first sentence
  const sentence = cleaned.split(". ")[0];
  // Capitalize first letter
  return sentence.charAt(0).toUpperCase() + sentence.slice(1);
}

export default function () {
  const skillsDir = join(__dirname, "..", "..", "skills");
  const entries = readdirSync(skillsDir, { withFileTypes: true });

  const skillsByCategory = {};

  for (const entry of entries) {
    if (!entry.isDirectory()) continue;
    const skillPath = join(skillsDir, entry.name, "SKILL.md");
    try {
      statSync(skillPath);
    } catch {
      continue; // No SKILL.md
    }

    const content = readFileSync(skillPath, "utf-8");
    const data = parseFrontmatter(content);
    const name = data.name || entry.name;
    const category = SKILL_CATEGORIES[name] || "Uncategorized";

    const skill = {
      name,
      description: cleanDescription(data.description),
      category,
      cssVar: CATEGORY_CSS_VARS[category] || "var(--accent)",
      slug: CATEGORY_SLUGS[category] || category.toLowerCase().replace(/\s+&\s+/g, "-").replace(/\s+/g, "-"),
    };

    if (!skillsByCategory[category]) {
      skillsByCategory[category] = [];
    }
    skillsByCategory[category].push(skill);
  }

  // Sort skills within each category
  for (const skills of Object.values(skillsByCategory)) {
    skills.sort((a, b) => a.name.localeCompare(b.name));
  }

  // Build ordered output
  const categoryOrder = [
    "Content & Release",
    "Development",
    "Review & Planning",
    "Workflow",
  ];

  const categories = [];
  for (const name of categoryOrder) {
    const skills = skillsByCategory[name] || [];
    categories.push({
      name,
      slug: CATEGORY_SLUGS[name],
      count: skills.length,
      cssVar: CATEGORY_CSS_VARS[name],
      skills,
    });
  }

  // Include any uncategorized skills at the end
  if (skillsByCategory["Uncategorized"]) {
    categories.push({
      name: "Uncategorized",
      slug: "uncategorized",
      count: skillsByCategory["Uncategorized"].length,
      cssVar: "var(--accent)",
      skills: skillsByCategory["Uncategorized"],
    });
  }

  return { categories };
}
