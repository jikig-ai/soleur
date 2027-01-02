/** What a pull request touches, guessed from its file names and folders (#14893). It can miss something, and the card says so. */
import { MERGE_AREAS, type MergeArea } from "@/lib/approval-merge";

const words = (list: string): ReadonlySet<string> => new Set(list.split(" "));

const WORDS: Readonly<Record<Exclude<MergeArea, "dependencies">, ReadonlySet<string>>> = {
  sign_in: words(
    "auth authentication authorization login logins logout signin signup signout session sessions password passwords passkey passkeys oauth oauth2 oidc sso saml jwt mfa totp 2fa permission permissions role roles rbac acl",
  ),
  payments: words(
    "payment payments pay billing checkout stripe paypal invoice invoices invoicing subscription subscriptions price prices pricing refund refunds",
  ),
  data: words("migration migrations schema schemas sql database databases db prisma supabase drizzle model models seed seeds rls"),
  deployment: words("deploy deploys deployment deployments infra infrastructure terraform k8s kubernetes helm ansible dockerfile"),
};

const DEPENDENCY_FILES = words(
  "package.json package-lock.json npm-shrinkwrap.json yarn.lock pnpm-lock.yaml pnpm-workspace.yaml bun.lock bun.lockb deno.json deno.lock .npmrc " +
    "pyproject.toml poetry.lock uv.lock pdm.lock pipfile pipfile.lock setup.py environment.yml gemfile gemfile.lock go.mod go.sum cargo.toml cargo.lock " +
    "composer.json composer.lock pom.xml build.gradle build.gradle.kts gradle.lockfile mix.exs mix.lock pubspec.yaml pubspec.lock package.swift " +
    "package.resolved podfile podfile.lock .gitmodules",
);
const DEPLOY_FILES = words(
  "vercel.json netlify.toml fly.toml render.yaml wrangler.toml wrangler.json wrangler.jsonc procfile jenkinsfile .gitlab-ci.yml app.yaml cloudbuild.yaml serverless.yml",
);

/** Automatic steps on GitHub: what K1 of the CLO's ruling names on the card. */
export const isWorkflowFile = (path: string): boolean => /^\.github\/(?:workflows|actions)\//i.test(path);

/** The words of a path: split at every mark and at a capital inside a word, plus each pair of neighbours ("sign-in", "signIn"). */
function wordsOf(path: string): string[] {
  const parts = path
    .replace(/([a-z0-9])([A-Z])/g, "$1 $2")
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .filter(Boolean);
  return [...parts, ...parts.slice(1).map((w, i) => parts[i] + w)];
}

export function areasOf(path: string): MergeArea[] {
  const base = (path.split("/").at(-1) ?? "").toLowerCase();
  const inPath = wordsOf(path);
  const named = (area: keyof typeof WORDS): boolean => inPath.some((w) => WORDS[area].has(w));
  const touched: Readonly<Record<MergeArea, boolean>> = {
    sign_in: named("sign_in"),
    payments: named("payments"),
    data: named("data"),
    dependencies: DEPENDENCY_FILES.has(base) || /^requirements.*\.txt$/.test(base) || /\.(?:csproj|gemspec)$/.test(base),
    deployment:
      isWorkflowFile(path) ||
      named("deployment") ||
      DEPLOY_FILES.has(base) ||
      /^(?:docker-)?compose.*\.ya?ml$/.test(base) ||
      /\.(?:tf|tfvars)$/.test(base) ||
      /^\.circleci\//i.test(path),
  };
  return MERGE_AREAS.filter((a) => touched[a]);
}
