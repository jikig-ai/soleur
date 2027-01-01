/**
 * Limits one installation token to one repository and the permissions one call needs (#14893). Without a scope a token covers every
 * repository of the installation, with every permission the app has. A leaf: the callers that mint share this one translation.
 */
export interface GitHubTokenScope {
  readonly owner: string;
  readonly repo: string;
  readonly permissions: Readonly<Record<string, string>>;
}

/**
 * The mint options of a scope. GitHub is asked by repository NAME within the installation, so `expectRepository` makes
 * `generateInstallationToken` check the owner in the reply and refuse any other repository.
 */
export function tokenScopeOptions(scope: GitHubTokenScope): {
  permissions: Record<string, string>;
  repositories: string[];
  expectRepository: string;
} {
  return {
    permissions: { ...scope.permissions },
    repositories: [scope.repo],
    expectRepository: `${scope.owner}/${scope.repo}`,
  };
}
