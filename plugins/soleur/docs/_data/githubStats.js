// Build-time fetch timeout — a hung GitHub endpoint otherwise stalls the
// full Eleventy build. Manual AbortController per cq-abort-signal-timeout-vs-fake-timers.
const FETCH_TIMEOUT_MS = 5000;

function resolveRepo() {
  return process.env.GITHUB_REPOSITORY === "jikig-ai/soleur"
    ? "jikig-ai/soleur"
    : "soleur-ai/soleur";
}

let cached;

function parseLastPage(linkHeader) {
  if (!linkHeader) return null;
  const match = linkHeader.match(
    /<[^>]*[?&]page=(\d+)[^>]*>;\s*rel="last"/,
  );
  return match ? Number.parseInt(match[1], 10) : null;
}

function __resetCache() {
  cached = undefined;
}

async function fetchGithubStats() {
  if (cached) return cached;

  // Hermetic-build hatch (SOLEUR_DOCS_OFFLINE=1): skip the live GitHub fetch
  // and return the deterministic null fallback so a transient GitHub API
  // failure in CI cannot fail a test-spawned build via the throw-in-CI branch
  // below. See _data/github.js for the full rationale; the deploy build never
  // sets it, preserving fail-loud behavior.
  if (process.env.SOLEUR_DOCS_OFFLINE === "1") {
    cached = { stars: null, forks: null, openIssues: null, contributors: null };
    return cached;
  }

  const headers = { Accept: "application/vnd.github+json" };
  if (process.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), FETCH_TIMEOUT_MS);

  const repoUrl = `https://api.github.com/repos/${resolveRepo()}`;
  const contributorsUrl = `${repoUrl}/contributors?per_page=1&anon=1`;

  try {
    const [repoRes, contribRes] = await Promise.all([
      fetch(repoUrl, { headers, signal: controller.signal }),
      fetch(contributorsUrl, { headers, signal: controller.signal }),
    ]);
    if (!repoRes.ok) {
      throw new Error(`GitHub API ${repoRes.status}: ${repoRes.statusText}`);
    }
    const repo = await repoRes.json();
    const linkHeader = contribRes.headers.get("link") ?? "";
    const contributorCount = parseLastPage(linkHeader) ?? 1;
    cached = {
      stars: repo.stargazers_count ?? null,
      forks: repo.forks_count ?? null,
      openIssues: repo.open_issues_count ?? null,
      contributors: contributorCount,
    };
    return cached;
  } catch (err) {
    if (process.env.CI) {
      throw new Error(`GitHub stats unreachable in CI: ${err.message}`);
    }
    console.warn(
      `[githubStats.js] GitHub API failed, using fallback: ${err.message}`,
    );
    cached = {
      stars: null,
      forks: null,
      openIssues: null,
      contributors: null,
    };
    return cached;
  } finally {
    clearTimeout(timer);
  }
}

// Exported for test isolation: sibling _data modules (e.g. communityStats.js)
// statically import this file, so the module-scope `cached` persists across
// test reloads of the importer. Tests call `default.__resetCache()` in
// beforeEach to guarantee a fresh fetch per scenario.
fetchGithubStats.__resetCache = __resetCache;

export default fetchGithubStats;
