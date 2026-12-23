# 单维护者发行审核 / Single-maintainer delivery

本规则同时适用于宿主和官方插件。开发 PR、平台接入、技术选择、签名、投放及用户授权各有边界。一个人可以承担日常维护与执行。CI 只读取公开源码，使用合成样例，不持有发布凭据。

| 级别 | 范围 | 最低要求 |
| --- | --- | --- |
| L1 | 文档、开发与修复 | 人工看最终差异、受保护 PR、检查通过、讨论已解决。无签发或投放权限 |
| L2 | 常规 Beta、正式版和同权限修复 | 一次明确的维护者决定对应一次列明的操作，绑定版本、来源、目标、输入、时限及验收证据 |
| L3 | 首次官方分发、新插件、目录缩减、上传、账号写入、付费、权限或域名变化 | 在 L2 基础上逐项复核平台依据、数据流、用户确认和撤回。一次维护者决定即可。迁移另行核对旧渠道与历史下限 |
| L4 | 更换密钥或信任根、扩大发布权限、调整保护机制、不可逆数据操作 | 独立人员复核准确差异与演练，所有者决定。缺一暂停。普通操作入口拒绝 L4，不能用 L2 或 L3 代替 |

L4 评审人必须是另一名有能力复核的人，不固定账号。核对可信身份、最终提交、实际批准、撤回状态和演练结果，记录于私有变更单。提交有变化就重新复核。一个人控制的第二个账号、AI 和 CI 不能代替独立复核。单人期的普通 PR 规则不会替维护者强制这个要求。修改本规则及其工具本身属于 L4。

## 操作与证据

1. 使用已审核的干净检出，Python 3.11+ 和 PowerShell 7。在仓库之外建立仅本机维护者可读写的独立目录。每次操作单独准备 `review.json`。时间为 UTC，最长 24 小时，不能超出任何技术凭证的有效期。以下为过期示例。
2. 直接放入非空的 `scope.md`、`validation.md`、`recovery.md`。分别写清操作与排除项、精确版本和签名身份与兼容矩阵、验收结果与原件摘要、失败负责人和恢复办法。L3 加入 `platform.md`、`privacy.md`、`consent.md`、`withdrawal.md`。首次目录和迁移还需 `continuity.md`，包含历史接收人、公告判断、版本下限和双地址演练。内容必须逐项人工确认，不适用时记录理由。
3. 只传审核目录，先看请求及摘要。脚本计算最低级别，新增行为即使没有改变权限字段也必须人工提高级别。工具检查文件存在、摘要和结构，不能判断平台条款、事实真伪或人是否独立。
4. 取得维护者对本操作的明确确认后，在同目录保存原始决定及一份 `decision.json`，传入同一摘要。禁止工具自动批准。决定文件只记录人工作出的决定，由受信工作站的系统账号和目录权限保护。摘要防误选，不能证明批准人身份。不要将决定文件、日志或正式密钥放进 Git、构建产物或 PR。
5. 首次写入前，工具在固定工作站的 `~/.wowgallery/delivery-v3/` 以请求摘要独占创建尝试记录。操作完成后保存结果。输入变更、到期、决定失效或目录中出现 `STOP`，后续受控步骤停止。不能保证中断已发出的请求。异常时先核查实际签名件、远端和记录，禁止删除尝试记录或盲目重试。新窗口必须重新决定。不同设备不共享本地锁。
6. 旧的授权、审批评论、执行记录和人工指令不能迁移到新请求。项目密钥和历史下限继续沿用。第三方插件作者自行托管、签名和维护，不得借用团队身份。用户是否订阅、安装、信任和发送信息仍分别决定。

```json
{"tier":"L3","from":"2024-01-01T00:00:00Z","until":"2024-01-01T04:00:00Z"}
```

```json
{"schema":3,"operation":"sign-apk","requestSha256":"<reviewed SHA-256>","decision":"approve"}
```

## Maintainer checklist

- L1 covers source review only. L2 binds one explicit maintainer decision to one operation. L3 adds service, privacy, consent, withdrawal and applicable continuity evidence. The signers compare the selected IDs, permissions, domains, role and required capabilities against the predecessor. Escalate changed behavior even if the manifest looks unchanged.
- L4 changes to protection, trust, release privileges or irreversible data handling require a separate independent human review of the exact revision and a rehearsal before the owner can proceed. Do not use these routine commands for L4. There is no permanently assigned reviewer.
- On the trusted station, prepare the private review directory above. Inspect the preview first. Only after the owner confirms the exact request, record the decision locally and supply its digest. Keep original evidence private. A local decision file is an operator record, not an authentication service. CI must never sign or publish.
- Keep attempts and results outside Git. A missing result requires reconciliation. Recheck remote bytes and signatures independently of the local receipt. Do not assume that a signing decision allows an upload or that a draft allows publication. Retired approvals are invalid.
