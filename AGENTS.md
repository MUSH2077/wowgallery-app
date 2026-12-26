# WowGallery development

- Follow [CONTRIBUTING.md](CONTRIBUTING.md). For development work use a short branch from public `main`, verify the changes, push the branch, open a focused PR, resolve review threads and squash after the required checks pass. Check the merged revision and its CI. Respect narrower task scopes.
- Keep the host version and build number unchanged in routine PRs. Accumulate work on main. Prepare the version and release notes in a focused PR only after an explicit request for that host release.
- Stop after source integration by default. Only an explicit request from the project owner for this specific delivery can start the [release process](docs/release_channels.md). A request to develop, test, build, push or merge grants no signing, tagging, draft, publication or catalog authority. This also applies to previews, urgent fixes and release tooling changes.
- Follow [the delivery policy](scripts/distribution/POLICY.md) for each authorized operation. Never invent approvals, reuse a previous request or bypass a failed check. Keep credentials, private fixtures, release decisions and device evidence outside Git.
