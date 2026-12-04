import MarkdownIt from "markdown-it";

const md = new MarkdownIt({ html: false });

// Build-time fetch timeout — a hung GitHub endpoint otherwise stalls the
// full Eleventy build. Manual AbortController per cq-abort-signal-timeout-vs-fake-timers.
const FETCH_TIMEOUT_MS = 5000;

function resolveRepo() {
  return process.env.GITHUB_REPOSITORY === "jikig-ai/soleur"
    ? "jikig-ai/soleur"
    : "soleur-ai/soleur";
}

let cached;

function __resetCache() {
  cached = undefined;
}

async function fetchGithub() {
  if (cached) return cached;

  // Hermetic-build hatch (SOLEUR_DOCS_OFFLINE=1): skip the live GitHub fetch
  // and return the deterministic empty fallback. Set by the drift-guard tests
  // that spawn a full Eleventy build in beforeAll (seo-aeo-drift-guard,
  // marketing-content-drift) so a transient GitHub API rate-limit/5xx/abort in
  // CI cannot fail the build via the throw-in-CI branch below and surface as a
  // flaky "(unnamed)" test. Production/deploy builds never set it, so the
  // fail-loud-in-CI contract is preserved for the real docs deploy.
  if (process.env.SOLEUR_DOCS_OFFLINE === "1") {
    cached = { version: null, changelog: { html: "" } };
    return cached;
  }

  const headers = { Accept: "application/vnd.github+json" };
  if (process.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), FETCH_TIMEOUT_MS);

  const releasesUrl = `https://api.github.com/repos/${resolveRepo()}/releases?per_page=30`;

  let releases;
  try {
    const res = await fetch(releasesUrl, { headers, signal: controller.signal });
    if (!res.ok) throw new Error(`GitHub API ${res.status}: ${res.statusText}`);
    const json = await res.json();
    if (!Array.isArray(json)) {
      throw new Error(`Expected array from GitHub API, got ${typeof json}`);
    }
    releases = json;
  } catch (err) {
    if (process.env.CI) {
      throw new Error(`GitHub API unreachable in CI: ${err.message}`);
    }
    console.warn(`[github.js] GitHub API failed, using fallback: ${err.message}`);
    cached = { version: null, changelog: { html: "" } };
    return cached;
  } finally {
    clearTimeout(timer);
  }

  // Prereleases are excluded too (#8714): this repo publishes infrastructure mirror artifacts
  // (e.g. `zot-image-<ver>`, the registry host's boot image) as prereleases, and they are not
  // Soleur releases — neither the docs version nor the changelog may show them.
  releases = releases.filter((r) => !r.draft && !r.prerelease);

  const version = releases[0]?.tag_name?.replace(/^v/, "") ?? null;

  const changelogMd = releases
    .map((r) => {
      const date = r.published_at?.slice(0, 10) ?? "";
      const tag = r.tag_name ?? "";
      const body = r.body ?? "";
      return `## ${tag} — ${date}\n\n${body}`;
    })
    .join("\n\n");

  cached = { version, changelog: { html: md.render(changelogMd) } };
  return cached;
}

// Exported for test isolation: sibling _data modules (plugin.js, changelog.js)
// statically import this file, so the module-scope `cached` persists across
// test reloads of the importer — and across test *files*, since bun test runs
// them in one process. Tests call `default.__resetCache()` in beforeEach to
// guarantee a fresh resolution per scenario. Mirrors githubStats.js.
fetchGithub.__resetCache = __resetCache;

export default fetchGithub;
