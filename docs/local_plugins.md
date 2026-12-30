# 从本地文件安装插件

在 **设置 → 插件与仓库 → 从文件安装插件** 选择一个签名插件 JSON 文件。先从发布者提供的独立渠道核对 SHA-256 公钥指纹。检查各插件的 ID、版本、权限、访问域名和原实例复用范围，取消不需要的项目，再确认安装。安装后可以在插件菜单撤销发布者信任。此操作停用该发布者的插件。重新信任同一文件后仍须手动打开已停用的插件。

- 这条路径适用于个人和第三方开发者。不会添加订阅或自动查询更新。内置源和团队发布者仍使用原来的签名渠道与代数检查。
- 有相同插件 ID 和角色的旧来源会保留原实例，关联的作品、作者和配置仍可使用。确认安装也允许该插件在获批权限内访问这些实例及会话。请仅信任能核对来源的文件。切换设备后可能需要重新登录。
- 勾选创建缺失实例可以同时添加尚未配置的来源或搜图服务。创建实例不执行登录、媒体上传或自动下载。来源角色不同时保留旧配置，分别管理。
- 安装逐个提交。后续失败会显示已安装数量和待处理项，重新打开文件可跳过已安装的相同版本。已删除的来源需确认恢复。改签、降级及同版本换包不能覆盖现有安装，首次绑定的发布者也会约束后续仓库更新。开发者希望与另一个发布者的插件共存时应使用单独 ID。

## 文件约定

UTF-8 JSON 文件至多 8 MiB，包含同一发布者的 1 至 32 个插件。示意结构如下。

```json
{
  "format": "wowgallery-local-plugins",
  "version": 1,
  "publicKey": "<base64 Ed25519 public key>",
  "packages": [
    {"package": "<base64 WGP bytes>", "signature": "<base64 signature of those bytes>"}
  ]
}
```

每个 WGP 均按[插件契约](../PLUGIN_CONTRACT.md)打包。使用自己控制的独立发布者名和密钥。对每个文件的原始字节分别做 Ed25519 签名，公钥 32 字节，签名 64 字节。外层只负责运输。宿主从签名内的清单读取身份与访问范围，检查 SDK 兼容性，再经现有安装器验证声明。不得将密钥、账号、凭据或登录样本置于文件中。裸脚本、无签名 WGP 与仓库索引均不能当作本地安装文件。

## Install from a local file

Open **Settings → Plugins and repositories → Install plugins from file**. Verify the publisher fingerprint independently. Review selected IDs and access before installing. Existing sources of the same ID and role may expose their data and sessions to the approved plugin. Adding missing instances is optional. Each plugin commits separately. Retry with the original file if interrupted. No repository subscription is created. Publisher identity and version checks continue to apply. Team packages use the existing distribution channels.
