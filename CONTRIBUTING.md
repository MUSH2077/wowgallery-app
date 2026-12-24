# Contributing

Use a short-lived branch from main and a focused pull request. Explain the user-visible change, affected permissions and compatibility. Add a failing regression test for defects, run the checks in the README, and attach a sanitized summary. Use only synthetic data. Never submit private settings, real accounts, extracted tokens, device captures or build caches.

Original contributions are submitted under Apache-2.0. Record provenance, upstream revision, modifications and licensing for third-party material. Keep copyright and license notices. Service-specific changes must identify their permitted use, hosts, authentication method and data flows. Undocumented credentials and bypasses are unacceptable.

Maintainers review SDK, permissions, signing and CI changes separately. Use the risk rules below for delivery. Untrusted PRs must run read-only without publishing credentials. Merge reviewed work by squash. Use the [security reporting process](SECURITY.md) for sensitive issues.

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
A source merge never authorizes a release. Each delivery requires verification of its exact inputs and explicit approval.

For an outside contribution, inspect workflow changes before allowing a run.
Verify that the token is read-only, credentials are not persisted and no
publication step can run on a pull request. A third-party action upgrade must
be reviewed against its upstream commit and allowed by full SHA first.

## 开发与发布边界 / Development and release scope

宿主和基础插件在 `wowgallery-app/main` 开发。站点源码在 `wowgallery-plugins/main` 开发。短分支从对应的公开主线创建。私有验证环境只补充受限夹具和复核材料，产品修复回到公开 PR。公开源码、平台接入许可、团队分发、用户启用和每次外发分别决定。源码合并不触发签发、上传、改可见性或自动订阅。

The two public main branches own source development. Work on the host and bundled
plugins in wowgallery-app, and on site plugins in wowgallery-plugins. Apply
restricted fixtures and evidence only to disposable validation checkouts.
Bring product fixes back through a public PR. Source acceptance, platform access,
catalog admission, user activation and delivery each have their own scope.

| 变更 / Change | 所需证据 / Required evidence |
| --- | --- |
| 常规源码 / Routine PR | 单人维护期可自审，检查最终差异、兼容性及持续集成结果。Self-review the final diff, resolve discussions, pass the current verify check and squash. |
| 同权限修复、预览或稳定包 / Routine delivery | 每次单独人工决定，先验证精确输入，再核对输出。One maintainer decision per exact delivery, with automated validation and a receipt. |
| 新站点、上传、账号写入、扩大权限 / New access or data flow | 逐项核对平台依据、数据去向、用户授权、撤回和测试。Review each integration, consent flow, destination and stop condition separately. |
| 发行流程变更 / Release process changes | 所有者明确决定，AI 复审最终差异，自动验证和演练通过。Owner decision, recorded AI technical review and passing automated checks on the exact revision. |
| 换钥、变更信任根、扩大发布权限、不可逆操作 / Keys, trust roots, broader privileges or irreversible actions | 单独决定并专项复核。Require a separate decision and dedicated review. |

发布记录须绑定仓库、提交、渠道、版本、签名身份、输入摘要、预期附件、期限和失败处置。逐项列出允许的签发、标签、草稿、公开与可见性操作，未列出即停止。输入变化须重审。旧请求不能套用新规则，不得用另一账号冒充第二名审核人。旧授权与新申请分离。按[单维护者分级规则](scripts/distribution/POLICY.md)逐步核对，历史约束只用于历史记录。

Record the repository, commit, channel, version, signing identity, input digests,
expected outputs, expiry, approved actions and recovery plan. Recheck signed
outputs and the destination. Stop on drift, missing evidence or unlisted
actions. Follow the [tiered release procedure](scripts/distribution/POLICY.md).
Do not transfer old approvals. Identify AI reviews accurately. Never manufacture a GitHub approval.

## SDK 1.23.0

The host owns the SDK. Run `python -I scripts/check_sdk_snapshot.py` in
either checkout, optionally adding `--peer PATH` for a local comparison.
CI reads the other public repository at a reviewed commit without executing
its code. Review the SDK package, plugin templates and contract together.
Update the minimum version, capability declarations, compatibility tests,
snapshot fingerprint and pinned peer in coordinated PRs. Stage an approved
peer branch for a protocol change before moving the pin to its merged revision.
Retain earlier compatible packages. Reject unknown required capabilities,
a newer minimum SDK or an invalid signature before activation. New domains
require confirmation and publisher trust remains separate.

宿主维护协议，插件仓锁定版本与摘要。两边 CI 读取固定的对方提交，不运行对方代码。变更时同步检查兼容下限和必需能力，先在宿主验证旧包与新能力拒绝路径，再更新插件仓和固定提交。禁止为通过校验而单独刷新摘要。

See [可复现开发与验收 / Reproducible checks](docs/development.md) for the shared resource queue, synthetic tests, isolated smoke and acceptance evidence.
