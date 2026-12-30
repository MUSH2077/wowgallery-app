part of 'plugin_manager.dart';

const _fileChannel = MethodChannel('io.wowgallery.wowgallery/local_storage');

extension _LocalInstall on _PluginManagerState {
  Future<void> _importLocal() async {
    final registry = _registry!;
    final zh = HostStrings.locale.languageCode == 'zh';
    final afterActivation = ref.read(_afterActivationProvider);
    String? raw;
    try {
      raw = await _fileChannel.invokeMethod<String>('importLocalPlugins');
    } on PlatformException {
      throw FormatException(
        zh ? '插件文件无法读取或超过 8 MiB' : 'Cannot read file or file exceeds 8 MiB',
      );
    }
    if (!mounted || raw == null) return;
    late final LocalPluginReview review;
    try {
      final file = await LocalPluginFile.parse(raw);
      review = file.review(registry.packages);
    } on FormatException {
      throw FormatException(
        zh
            ? '无法验证本地插件。请核对文件、签名和发布者指纹。'
            : 'Check the plugin file, signatures and publisher fingerprint.',
      );
    }
    if (!mounted) return;
    final available = review.available.toList();
    if (available.isEmpty) {
      if (!review.trusted && review.current.isNotEmpty) {
        final accepted = await _confirm(
          zh ? '重新信任本地发布者？' : 'Trust this local publisher again?',
          [
            review.file.publisher,
            review.file.fingerprint,
            review.current.join(', '),
            zh ? '已停用的插件仍需手动打开。' : 'Disabled plugins stay off.',
          ].join('\n'),
        );
        if (accepted && mounted) {
          await review.restoreTrust();
          await afterActivation(registry, _repositories!);
        }
        return;
      }
      if (review.blocked.isNotEmpty) {
        throw FormatException(
          zh
              ? '版本或发布者冲突，无法覆盖已安装插件。'
              : 'Cannot replace a different publisher or newer version.',
        );
      }
      showWowToast(
        context,
        zh ? '已安装相同版本' : 'These versions are already installed',
      );
      return;
    }
    List<(String, String, SourcePluginRole, bool)> instances(String id) => [
      for (final s in registry.store.instances)
        if (s.pluginId == id) (s.id, s.name, s.role, s.enabled),
    ];
    final original = {for (final m in available) m.id: instances(m.id)};
    final selected = {for (final m in available) m.id};
    var create = false;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          return WowConfirmDialog(
            title: zh ? '安装本地插件' : 'Install local plugins',
            confirmEnabled: selected.isNotEmpty,
            confirmLabel: zh
                ? '安装（${selected.length}）'
                : 'Install (${selected.length})',
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  review.file.publisher,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SelectableText('SHA-256\n${review.file.fingerprint}'),
                const SizedBox(height: WowDesignTokens.space12),
                Text(
                  zh
                      ? '请核对发布者指纹。安装将信任该密钥，所选插件可按下列权限使用已有来源的数据及登录状态。不会订阅仓库。'
                      : 'Verify the fingerprint. Installation trusts this key. Selected plugins can use existing source data and sessions under the access listed below. No subscription is added.',
                ),
                if (review.blocked.isNotEmpty)
                  Text(
                    zh
                        ? '版本或发布者冲突，跳过 ${review.blocked.join(', ')}'
                        : 'Skipped due to version or publisher conflicts: ${review.blocked.join(', ')}',
                  ),
                if (review.current.isNotEmpty)
                  Text(
                    zh
                        ? '已安装相同版本，跳过 ${review.current.join(', ')}'
                        : 'Already installed: ${review.current.join(', ')}',
                  ),
                CheckboxListTile(
                  key: const ValueKey('local-create-instances'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    zh
                        ? '为还没有实例的插件添加来源或搜图服务'
                        : 'Add missing sources or image search services',
                  ),
                  value: create,
                  onChanged: (v) => update(() => create = v == true),
                ),
                for (final m in available)
                  CheckboxListTile(
                    key: ValueKey('local-plugin-${m.id}'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: selected.contains(m.id),
                    onChanged: (v) => update(() {
                      if (v == true) {
                        selected.add(m.id);
                      } else {
                        selected.remove(m.id);
                      }
                    }),
                    title: Text('${m.id} · ${m.version}'),
                    subtitle: Text(
                      [
                        if (original[m.id]!.any((s) => s.$3 == m.role))
                          zh ? '沿用已有实例' : 'Reuse existing instances',
                        if (m.permissions.isNotEmpty)
                          '${ht('hAllowedPermissions')}  ${m.permissions.join(', ')}',
                        if (m.domains.isNotEmpty)
                          '${ht('hAllowedDomains')}  ${m.domains.join(', ')}',
                        if (m.domainSlots.isNotEmpty)
                          zh
                              ? '包含可选的用户配置域名'
                              : 'Optional user-configured domains',
                      ].join('\n'),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (accepted != true || !mounted) return;
    final done = <String>[];
    try {
      await review.install(
        selected,
        checkSources: (id) {
          final prior = original[id]!;
          final current = instances(id);
          if (!mounted ||
              current.length != prior.length ||
              !prior.every(current.contains)) {
            throw StateError('Source selection changed');
          }
        },
        onInstalled: (m) async {
          done.add(m.id);
          if (create &&
              registry.packages.isEnabled(m.id) &&
              !instances(m.id).any((s) => s.$3 == m.role)) {
            await registry.store.add(
              m.id,
              m.nameFor(uiLocaleCode(HostStrings.locale)),
              role: m.role,
            );
          }
        },
      );
    } on Object {
      final remaining = selected.difference(done.toSet());
      throw FormatException(
        zh
            ? '已安装 ${done.length} 个。请核对插件与来源设置后重试。${remaining.join(', ')}'
            : 'Installed ${done.length}. Check plugins and source settings before retrying. ${remaining.join(', ')}',
      );
    } finally {
      if (done.isNotEmpty) await afterActivation(registry, _repositories!);
    }
    if (mounted) {
      showWowToast(
        context,
        zh
            ? '已安装 ${done.length} 个本地插件'
            : 'Installed ${done.length} local plugins',
        tone: WowToastTone.success,
      );
    }
  }
}
