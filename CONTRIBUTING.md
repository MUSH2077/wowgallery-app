# Contributing

Use a short-lived branch from main and a focused pull request. Explain the user-visible change, affected permissions and compatibility. Add a failing regression test for defects, run the checks in the README, and attach a sanitized summary. Use only synthetic data. Never submit private settings, real accounts, extracted tokens, device captures or build caches.

Original contributions are submitted under Apache-2.0. Record provenance, upstream revision, modifications and licensing for third-party material. Keep copyright and license notices. Service-specific changes must identify their permitted use, hosts, authentication method and data flows. Undocumented credentials and bypasses are unacceptable.

Maintainers review SDK, permissions, signing and CI changes separately. Require independent review of release changes. Untrusted PRs must run read-only without publishing credentials. Merge reviewed work by squash. Use the [security reporting process](SECURITY.md) for sensitive issues.

## Review policy

Both source repositories use protected main branches. Use a PR, resolve
conversations, pass the up-to-date `verify` check and squash the reviewed
change. Force pushes and branch deletion are disabled. Do not submit
publisher keys or grant a PR access to release credentials.

While there is one maintainer, required GitHub approvals are zero. CODEOWNERS
routes review requests. The [multi-maintainer template](.github/rulesets/stable-main.json)
requires one independent approval and code-owner review. Apply it only when
a second eligible reviewer can approve the affected paths, including changes
authored by the maintainer. Check the live rules after any visibility change.
A source merge never authorizes a release. A release still needs independent
review, verification of its exact inputs and explicit approval.

For an outside contribution, inspect workflow changes before allowing a run.
Verify that the token is read-only, credentials are not persisted and no
publication step can run on a pull request. A third-party action upgrade must
be reviewed against its upstream commit and allowed by full SHA first.
