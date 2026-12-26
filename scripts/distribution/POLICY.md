# 单维护者发行审核 / Single-maintainer delivery

本规则同时适用于宿主和官方插件。开发 PR、平台接入、技术选择、签名、投放及用户授权各有边界。一个人可以承担日常维护与执行。CI 只读取公开源码，使用合成样例，不持有发布凭据。

| 级别 | 范围 | 最低要求 |
| --- | --- | --- |
| L1 | 文档、开发与修复 | 人工看最终差异、受保护 PR、检查通过、讨论已解决。无签发或投放权限 |
| L2 | 常规 Beta、正式版和同权限修复 | 一次明确的所有者决定对应一次列明的操作，绑定版本、来源、目标、输入、时限及验收证据 |
| L3 | 首次官方分发、新插件、目录缩减、上传、账号写入、付费、权限或域名变化 | 在 L2 基础上逐项复核平台依据、数据流、用户确认和撤回。所有者须明确决定。迁移另行核对旧渠道与历史下限 |
| L4 | 发行流程、保护规则及工具的修改 | 个人项目由所有者决定，AI 技术复审，自动验证与适用的演练通过。无需第二人投票 |
| L4 专项 | 更换密钥或信任根、扩大发布权限、不可逆数据操作 | 按风险单独决定、复核和演练，未获专项授权即暂停。不得通过流程修改隐含授权 |

L4 流程变更在私有记录中列明所有者决定的范围、仓库、PR、基线与最终提交、AI 复审结论、问题处置、自动验证和演练证据。核对 CI、未决异议及撤回状态，提交变化后重新复审。合入后检查实际主线、文件树与 CI。AI 不代表所有者，不冒充 GitHub 人工批准。普通发行入口不接受 L4 操作。流程合入不授权使用密钥或对外投放。

## 发行前提 / Owner request

默认止于源码合并和主线验证。只有项目所有者明确要求本次发行，才可开始相应的 Beta、正式版、紧急补丁或插件投放流程。日常推送、通过验证、合并、等待期结束、发布工具变更及历史授权均不授予发行权限。宿主与站点、预览与正式版分别决定。任何阶段都不得根据日程自动发行。

将本次要求的来源、时间、目标、渠道、版本或插件范围及允许操作记录在私有 `owner-request.md`。每步提案都绑定该文件的摘要，确认记录必须含 `"intent":"owner-requested-release"`。缺少要求或范围不清时停在源码阶段。不得由工具或代理自授权限。记录只能辅助人工核实，不能证明身份。

Only the owner's explicit request for this delivery starts release work. Keep its source, date, target, channel, scope and allowed operations in a private `owner-request.md`. The tool binds its digest and requires the intent field in each decision. A merge, deadline, hotfix or prior approval cannot start a release.

签名保持离线。远端操作使用 GitHub CLI 只读核对公开仓库指定提交的 `verify.yml` 推送记录和 `verify` 作业。宿主交接标签前核对 main。插件投放按准入记录中每项公开 `sourceCommit` 核对 main。

宿主 Beta、正式版和紧急修复在上传草稿和交接公开操作前，均须核对同一版本标签、同一提交的全部 push 工作流。每次运行、每个作业及步骤都须完成且成功，包括版本身份、Flutter 测试、Android 构建与回归、APK 检查和标签专属的未签名附件上传。记录不完整、跳过、等待中、失败、取消、网络异常或状态不明均停止。请求绑定运行、尝试和作业编号，重跑后须重新核查并决定。公开前再次核对目标草稿和检查结果，不得绕过工具直接公开。

Signing stays offline. Use read-only GitHub CLI checks for the exact main push. Before a host draft upload or publication handoff, require all push workflows at the same tag and commit, including every job and step, to finish successfully. Stop on missing, partial, skipped, pending, failed or unavailable checks. Recheck the draft and CI before manual publication. A rerun changes the bound evidence and requires a fresh decision. Verify the release entry, downloads and catalog after publication.

## 操作与证据

1. 使用已审核的干净检出，Python 3.11+ 和 PowerShell 7。在仓库之外建立仅本机维护者可读写的独立目录。每次操作单独准备 `review.json`。时间为 UTC，最长 24 小时，不能超出任何技术凭证的有效期。以下为过期示例。
2. 直接放入非空的 `owner-request.md`、`scope.md`、`validation.md`、`recovery.md`。分别写清本次所有者要求、操作与排除项、精确版本和签名身份与兼容矩阵、验收结果与原件摘要、失败负责人和恢复办法。宿主 `sign-apk` 还须通过 `-DeviceQaDir` 提供绑定当前精确 `revision` 的隔离真机 QA 通过回执（`smoke`、`download-commit` 及与正式包等价 R8 裁剪的 `release-smoke` 含 `d4rt` 桥接/安全存储/WebView/WorkManager，且正式包保护回执 `unchanged=true`），缺项即由工具硬拦截。L3 加入 `platform.md`、`privacy.md`、`consent.md`、`withdrawal.md`。首次目录和迁移还需 `continuity.md`，包含历史接收人、公告判断、版本下限和双地址演练。内容必须逐项人工确认，不适用时记录理由。
3. 只传审核目录，先看请求及摘要。脚本计算最低级别，新增行为即使没有改变权限字段也必须人工提高级别。工具检查文件存在、摘要和结构，不能判断平台条款、事实真伪或人是否独立。
4. 取得所有者对本操作的明确确认后，在同目录保存原始决定及一份 `decision.json`，传入同一摘要。禁止工具自动批准。决定文件只记录人工作出的决定，由受信工作站的系统账号和目录权限保护。摘要防误选，不能证明批准人身份。不要将决定文件、日志或正式密钥放进 Git、构建产物或 PR。
5. 首次写入前，工具在固定工作站的 `~/.wowgallery/delivery-v3/` 以请求摘要独占创建尝试记录。操作完成后保存结果。输入变更、到期、决定失效或目录中出现 `STOP`，后续受控步骤停止。不能保证中断已发出的请求。异常时先核查实际签名件、远端和记录，禁止删除尝试记录或盲目重试。新窗口必须重新决定。检出和审核目录路径参与请求摘要，移动文件后须重新确认。也可在工作站记录目录创建对应的 `<摘要>.STOP` 停止该请求。不同设备不共享本地锁。
6. 旧的授权、审批评论、执行记录和人工指令不能迁移到新请求。项目密钥和历史下限继续沿用。第三方插件作者自行托管、签名和维护，不得借用团队身份。用户是否订阅、安装、信任和发送信息仍分别决定。

```json
{"tier":"L3","from":"2024-01-01T00:00:00Z","until":"2024-01-01T04:00:00Z"}
```

```json
{"schema":3,"intent":"owner-requested-release","operation":"sign-apk","requestSha256":"<reviewed SHA-256>","decision":"approve"}
```

## Maintainer checklist

- L1 covers source review only. L2 binds one explicit maintainer decision to one operation. L3 adds service, privacy, consent, withdrawal and applicable continuity evidence. The signers compare the selected IDs, permissions, domains, role and required capabilities against the predecessor. Escalate changed behavior even if the manifest looks unchanged.
- For L4 release-process changes in this personal project, record the owner's decision, AI technical review of the final diff, resolution of findings, automated verification and rehearsal. Recheck the merged tree and CI. No second human vote is required. Never represent AI review as a GitHub approval. Key or trust changes, expanded privileges and irreversible operations still require separate decisions and dedicated review. Routine commands cannot authorize L4 actions.
- On the trusted station, prepare the private review directory above. Inspect the preview first. Only after the owner confirms the exact request, record the decision locally and supply its digest. Keep original evidence private. A local decision file is an operator record, not an authentication service. CI must never sign or publish.
- Keep attempts and results outside Git. A missing result requires reconciliation. Recheck remote bytes and signatures independently of the local receipt. Do not assume that a signing decision allows an upload or that a draft allows publication. Retired approvals are invalid.
