# WowGallery development

## Mandatory Architecture & Reuse Guardrails (Read Before Coding)

- **Check the Canonical UI Registry first**: Before creating or modifying any UI widget (creator rows, work cards, search bars, source icons, settings rows, dialogs, or direct-manipulation gestures), read [docs/architecture/HOST_UI_COMPONENT_CATALOG.md](docs/architecture/HOST_UI_COMPONENT_CATALOG.md). Always reuse or extend the canonical component (e.g. `WowCreatorTile` for every creator surface, `GalleryCardView` for works, `WowJiggleDeleteBadge`/`WowShatterBurst`/`wowBidirectionalRoute` for 2D direct-manipulation & symmetric motion) — **never hand-roll duplicate entity views inside individual screens**.
- **Check the Host Capability & Declarative Spec first**: Before adding plugin capabilities, runtime hooks, navigation tabs, or plugin integrations, read [docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md](docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md) and [PLUGIN_CONTRACT.md](PLUGIN_CONTRACT.md). All frontend controls must project from the capability-filtered `SourceDescription` so per-instance Read-Only Mode, capability toggles, and declarative source bottom bars stay automatically synchronized.
- **Keep SDK 1.24.0 intact** during routine host work (`python -I scripts/check_sdk_snapshot.py --peer ../wowgallery-plugins`).

## Workflow & Release Policy

- Follow [CONTRIBUTING.md](CONTRIBUTING.md). For development work use a short branch from public `main`, verify the changes, push the branch, open a focused PR, resolve review threads and squash after the required checks pass. Check the merged revision and its CI. Respect narrower task scopes.
- Keep the host version and build number unchanged in routine PRs. Accumulate work on main. Prepare the version and release notes in a focused PR only after an explicit request for that host release.
- Stop after source integration by default. Only an explicit request from the project owner for this specific delivery can start the [release process](docs/release_channels.md). A request to develop, test, build, push or merge grants no signing, tagging, draft, publication or catalog authority. This also applies to previews, urgent fixes and release tooling changes.
- Before uploading a host draft or handing it off for publication, wait for **all** push workflows on the exact version tag and commit to finish successfully. Recheck every job and step through the release tool. A green main run alone is insufficient. Stop if an attempt changes.
- Follow [the delivery policy](scripts/distribution/POLICY.md) for each authorized operation. Never invent approvals, reuse a previous request or bypass a failed check. Keep credentials, private fixtures, release decisions and device evidence outside Git.
