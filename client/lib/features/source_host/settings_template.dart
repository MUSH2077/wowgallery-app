import '../../core/haptics.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import 'source_branding.dart';
import 'settings_location.dart';
import 'host_action_theme.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_interactive_button.dart';

/// Only plugin configuration fields use these groups. Unknown groups stay editable.
String sourceSettingGroup(Map<String, dynamic> field) =>
    const {
      'account',
      'connection',
      'search',
      'content',
      'download',
    }.contains(field['group'])
    ? '${field['group']}'
    : 'plugin';

class SourceSettingsEntry {
  const SourceSettingsEntry(
    this.id,
    this.title,
    this.hint,
    this.icon, {
    this.sourceSpecific = false,
    this.action,
  });
  final String id, title, hint;
  final IconData icon;
  final bool sourceSpecific;
  final Map<String, dynamic>? action;
}

class SourceSettingsGroup {
  const SourceSettingsGroup(this.title, this.entries);
  final String title;
  final List<SourceSettingsEntry> entries;
}

/// A host menu built from declared fields/capabilities, without site rules.
class SourceSettingsTemplate {
  static Map<String, SourceSettingsEntry> get entries {
    final isZh = HostStrings.locale.languageCode == 'zh';
    return {
      'account': SourceSettingsEntry(
        'account',
        ht('hAccountAndAuthorization644'),
        ht('hSignInAuthorizationRecoveryAndAccountStatus171'),
        Icons.person_outline,
        sourceSpecific: true,
      ),
      'connection': SourceSettingsEntry(
        'connection',
        ht('hConnectionAndDirectory318'),
        ht('hAddressDirectoryAndConnectionOptions169'),
        Icons.link_outlined,
        sourceSpecific: true,
      ),
      'search': SourceSettingsEntry(
        'search',
        ht('hDefaultSearchConditions472'),
        ht('hDefaultQueryForThisSiteExplicitlyEntered62'),
        Icons.search,
        sourceSpecific: true,
      ),
      'content': SourceSettingsEntry(
        'content',
        ht('hContentAndActions355'),
        ht('hContentConditionsAndActionPreferencesDeclaredBy134'),
        Icons.tune_outlined,
        sourceSpecific: true,
      ),
      'download': SourceSettingsEntry(
        'download',
        ht('hDownloadsAndRelatedActions532'),
        ht('hDownloadActionsDeclaredByThisSource135'),
        Icons.download_outlined,
        sourceSpecific: true,
      ),
      'plugin': SourceSettingsEntry(
        'plugin',
        ht('hOtherSiteSettings373'),
        ht('hOtherConfigurationDeclaredByThisPlugin127'),
        Icons.settings_outlined,
        sourceSpecific: true,
      ),
      'display': SourceSettingsEntry(
        'display',
        isZh ? '列表与卡片' : 'Feed & Cards',
        ht('hLayoutColumnsDensityAndCardInformation86'),
        Icons.grid_view_outlined,
      ),
      'image': SourceSettingsEntry(
        'image',
        isZh ? '图片浏览' : 'Image Browsing',
        isZh
            ? '画质选择、查看器背景、双击缩放与长按保存'
            : 'Image quality, viewer background, zoom, and save',
        Icons.photo_outlined,
      ),
      'manga': SourceSettingsEntry(
        'manga',
        isZh ? '漫画浏览' : 'Manga Browsing',
        isZh
            ? '漫画画质、阅读方向、翻页模式与阅读进度'
            : 'Manga quality, direction, paging, and progress',
        Icons.menu_book_outlined,
      ),
      'reader': SourceSettingsEntry(
        'reader',
        ht('hImagesAndReading504'),
        ht('hPreviewQualityReadingDirectionAndHoldTo604'),
        Icons.photo_outlined,
      ),
      'sharing': SourceSettingsEntry(
        'sharing',
        ht('hShareText203'),
        ht('hWorkShareTextTemplate690'),
        Icons.share_outlined,
      ),
      'application-download': SourceSettingsEntry(
        'application-download',
        ht('hAppDownloadSettings597'),
        ht('hConcurrencyNetworkLimitsFoldersAndNaming73'),
        Icons.download_outlined,
      ),
      'history': SourceSettingsEntry(
        'history',
        ht('hBrowsingHistory329'),
        isZh ? '仅管理此来源的浏览记录' : 'Manage browsing history for this source',
        Icons.history_outlined,
      ),
      'local-tags': SourceSettingsEntry(
        'local-tags',
        ht('hLocalTags58'),
        isZh ? '管理此来源本地收藏的标签' : 'Manage locally saved tags for this source',
        Icons.label_outline,
      ),
      'blocking': SourceSettingsEntry(
        'blocking',
        ht('hManageBlocking367'),
        isZh ? '管理此来源的屏蔽规则与 AI 过滤' : 'Manage blocking rules for this source',
        Icons.block_outlined,
      ),
      'user-backup': SourceSettingsEntry(
        'user-backup',
        ht('hSourceUserBackup'),
        ht('hSourceUserBackupPageHint'),
        Icons.backup_outlined,
      ),
      'capabilities': SourceSettingsEntry(
        'capabilities',
        isZh ? '能力与只读模式' : 'Capabilities & Read-Only',
        isZh
            ? '按实例开关只读模式、写入交互、搜索、作者映射与下载'
            : 'Per-instance read-only mode, writes, search, mapping, and download switches',
        Icons.checklist_outlined,
        sourceSpecific: true,
      ),
      'start-page': SourceSettingsEntry(
        'start-page',
        isZh ? '默认首页' : 'Default Home Page',
        isZh
            ? '设置进入此来源时默认打开的栏目、入口或声明式页面'
            : 'Choose the default tab, entry, or declarative page when opening this source',
        Icons.home_outlined,
        sourceSpecific: true,
      ),
      'bottom-bar': SourceSettingsEntry(
        'bottom-bar',
        isZh ? '内部底栏编排' : 'Source Bottom Bar',
        isZh
            ? '拖拽调整此来源内部底栏标签、提权常用分区或隐藏多余入口'
            : 'Customize, reorder, or pin entries on this source bottom bar',
        Icons.view_carousel_outlined,
        sourceSpecific: true,
      ),
      'appearance': SourceSettingsEntry(
        'appearance',
        ht('hSourceAppearance'),
        ht('hSourceAppearanceHint'),
        Icons.palette_outlined,
        sourceSpecific: true,
      ),
      'advanced': SourceSettingsEntry(
        'advanced',
        ht('hInstancesAndPlugins442'),
        ht('hNameEnabledStateVersionAndPermissions349'),
        Icons.extension_outlined,
      ),
    };
  }

  static String sectionTitle(String id, SourceDescription? description) =>
      id == 'account' && description?.auth.kind == 'permission'
      ? ht('hPermissionsAndAuthorization414')
      : entries[id]?.title ?? ht('hSourceSettings310');

  static List<SourceSettingsGroup> groups(SourceDescription description) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final declared = description.settings.fields
        .map(sourceSettingGroup)
        .toSet();
    final account = <SourceSettingsEntry>[
      if (description.auth.kind != 'none' || declared.contains('account'))
        description.auth.kind == 'permission'
            ? SourceSettingsEntry(
                'account',
                ht('hPermissionsAndAuthorization414'),
                ht('hAuthorizationForDeviceContent431'),
                Icons.person_outline,
                sourceSpecific: true,
              )
            : entries['account']!,
    ];
    final connection = <SourceSettingsEntry>[
      if (declared.contains('connection')) entries['connection']!,
    ];
    final search = <SourceSettingsEntry>[
      if (declared.contains('search')) entries['search']!,
    ];
    final site = <SourceSettingsEntry>[
      for (final id in ['content', 'download', 'plugin'])
        if (declared.contains(id)) entries[id]!,
      for (final action in description.actions)
        if (action['settingsPage'] == true &&
            sourceActionAvailable(description, action))
          SourceSettingsEntry(
            'action:${SourceActionBinding(action).operation}',
            '${action['label']}',
            '${action['hint'] ?? ht('rExtraManageAccountRulesForThisSource17')}',
            Icons.rule,
            sourceSpecific: true,
            action: action,
          ),
    ];
    return [
      if (account.isNotEmpty)
        SourceSettingsGroup(ht('hAccountAndAuthorization644'), account),
      if (search.isNotEmpty)
        SourceSettingsGroup(ht('hCapabilitySearch'), search),
      if (connection.isNotEmpty)
        SourceSettingsGroup(
          isZh ? '网络与连接' : 'Network & Connection',
          connection,
        ),
      if (site.isNotEmpty)
        SourceSettingsGroup(ht('hSiteCapabilities625'), site),
      SourceSettingsGroup(ht('hBrowsingAndReading333'), [
        entries['display']!,
        entries['image']!,
        if (description.playback.supported)
          SourceSettingsEntry(
            'video',
            ht('hVideoBrowsing448'),
            ht('hMuteSpeedVersionsAndPlaybackPosition289'),
            Icons.play_circle_outline,
          ),
        entries['manga']!,
        entries['sharing']!,
      ]),
      SourceSettingsGroup(ht('hLocalManagement60'), [
        entries['application-download']!,
        entries['history']!,
        entries['local-tags']!,
        entries['blocking']!,
        entries['user-backup']!,
      ]),
      SourceSettingsGroup(ht('hInstancesAndPlugins442'), [
        entries['capabilities']!,
        entries['start-page']!,
        entries['bottom-bar']!,
        entries['appearance']!,
        entries['advanced']!,
      ]),
    ];
  }
}

class SettingsGroup extends StatelessWidget {
  const SettingsGroup(
    this.title, {
    required this.children,
    this.trailing,
    this.footer,
    this.dividerIndent,
    this.destructive = false,
    super.key,
  });
  final String title;
  final List<Widget> children;
  final Widget? trailing;
  final String? footer;
  final double? dividerIndent;
  final bool destructive;

  double _indentFor(Widget child) {
    if (dividerIndent != null) return dividerIndent!;
    if (child is SettingsMenuTile) return 68;
    return WowDesignTokens.space16;
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (children.isEmpty) return const SizedBox.shrink();
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final hasHeader = title.trim().isNotEmpty || trailing != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasHeader)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WowDesignTokens.space12,
                WowDesignTokens.space4,
                WowDesignTokens.space8,
                WowDesignTokens.space8,
              ),
              child: Row(
                children: [
                  if (title.trim().isNotEmpty)
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: destructive ? tokens.danger : tokens.muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (trailing != null) ...[
                    const SizedBox(width: WowDesignTokens.space8),
                    trailing!,
                  ],
                ],
              ),
            ),
          Material(
            color: tokens.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
              side: BorderSide(
                color: destructive
                    ? tokens.danger.withValues(alpha: 0.32)
                    : tokens.border.withValues(alpha: 0.5),
                width: 0.5,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 0.5,
                        thickness: 0.5,
                        indent: _indentFor(children[i]),
                        endIndent: WowDesignTokens.space16,
                        color: tokens.border.withValues(alpha: 0.5),
                      ),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
          if (footer != null && footer!.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WowDesignTokens.space12,
                WowDesignTokens.space8,
                WowDesignTokens.space12,
                0,
              ),
              child: Text(
                footer!,
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
        ],
      ),
    );
  }
}

/// Quiet section/page footnote replacing passive non-interactive ListTiles.
class SettingsFootnote extends StatelessWidget {
  const SettingsFootnote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WowDesignTokens.space12,
        0,
        WowDesignTokens.space12,
        WowDesignTokens.space16,
      ),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: tokens.muted),
      ),
    );
  }
}

enum SettingsBannerTone { info, success, warning, danger }

/// Unified tonal status banner for settings/backup/diagnostics/plugin feedback.
class SettingsStatusBanner extends StatelessWidget {
  const SettingsStatusBanner({
    required this.message,
    this.title,
    this.tone = SettingsBannerTone.info,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.margin = const EdgeInsets.only(bottom: WowDesignTokens.space12),
    super.key,
  });

  final String? title;
  final String message;
  final SettingsBannerTone tone;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final (accent, defaultIcon) = switch (tone) {
      SettingsBannerTone.info => (tokens.accent, Icons.info_outline_rounded),
      SettingsBannerTone.success => (
        tokens.success,
        Icons.check_circle_outline_rounded,
      ),
      SettingsBannerTone.warning => (
        tokens.warning,
        Icons.warning_amber_rounded,
      ),
      SettingsBannerTone.danger => (tokens.danger, Icons.error_outline_rounded),
    };
    return Padding(
      padding: margin,
      child: Material(
        color: Color.alphaBlend(
          accent.withValues(alpha: isDark ? 0.14 : 0.08),
          tokens.surface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
          side: BorderSide(
            color: accent.withValues(alpha: isDark ? 0.42 : 0.30),
            width: 0.75,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WowDesignTokens.space16,
            vertical: WowDesignTokens.space12,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon ?? defaultIcon, size: 20, color: accent),
              ),
              const SizedBox(width: WowDesignTokens.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null && title!.trim().isNotEmpty) ...[
                      Text(
                        title!,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: WowDesignTokens.space2),
                    ],
                    Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.text,
                      ),
                    ),
                    if (actionLabel != null && onAction != null) ...[
                      const SizedBox(height: WowDesignTokens.space8),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: accent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: WowDesignTokens.space12,
                          ),
                          minimumSize: const Size(48, 36),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        onPressed: onAction,
                        child: Text(actionLabel!),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unified single-select settings row backed by [showWowActionSheet].
/// Tapping an option commits immediately and dismisses without a redundant "×".
class SettingsChoiceTile<T> extends StatelessWidget {
  const SettingsChoiceTile({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.leading,
    this.subtitle,
    this.enabled = true,
    super.key,
  });

  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final Widget? leading;
  final String? subtitle;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final currentLabel = options[value] ?? '$value';
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
    final canTap = enabled && onChanged != null;
    Future<void> open() async {
      WowHaptics.selectionClick();
      final picked = await showWowActionSheet<T>(
        context: context,
        builder: (sheet) => WowActionSheet(
          title: title,
          sections: [
            WowActionSection(
              children: [
                for (final option in options.entries)
                  ListTile(
                    title: Text(option.value),
                    selected: option.key == value,
                    trailing: option.key == value
                        ? Icon(Icons.check_rounded, color: tokens.accent)
                        : null,
                    onTap: () => Navigator.pop(sheet, option.key),
                  ),
              ],
            ),
          ],
        ),
      );
      if (picked != null && picked != value) {
        onChanged?.call(picked);
      }
    }

    return ListTile(
      enabled: canTap,
      minTileHeight: 52,
      leading: leading,
      title: Text(title),
      subtitle: largeText
          ? Text(
              subtitle == null ? currentLabel : '$currentLabel · $subtitle',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            )
          : subtitle == null
          ? null
          : Text(subtitle!),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!largeText)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(
                currentLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          const SizedBox(width: WowDesignTokens.space4),
          Icon(Icons.chevron_right_rounded, color: tokens.muted, size: 20),
        ],
      ),
      onTap: canTap ? open : null,
    );
  }
}

SwitchListTile settingsSwitchTile({
  Key? key,
  required Widget title,
  Widget? subtitle,
  Widget? secondary,
  required bool value,
  required ValueChanged<bool>? onChanged,
  EdgeInsetsGeometry? contentPadding,
}) => SwitchListTile(
  key: key,
  title: title,
  subtitle: subtitle,
  secondary: secondary,
  value: value,
  onChanged: onChanged,
  materialTapTargetSize: MaterialTapTargetSize.padded,
  contentPadding:
      contentPadding ?? const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
);

class SettingsMenuTile extends StatelessWidget {
  const SettingsMenuTile({
    required this.title,
    required this.icon,
    required this.onTap,
    this.subtitle,
    this.trailingValue,
    this.badge,
    this.sourceInstanceId,
    super.key,
  });
  final String title;
  final String? subtitle;
  final String? trailingValue;
  final Widget? badge;
  final IconData icon;
  final String? sourceInstanceId;
  final VoidCallback? onTap;

  void _handleTap() {
    WowHaptics.selectionClick();
    onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
        if (largeText && constraints.maxWidth < 400) {
          return WowPressScale(
            enabled: onTap != null,
            child: MergeSemantics(
              child: Semantics(
                button: true,
                enabled: onTap != null,
                child: InkWell(
                  onTap: onTap == null ? null : _handleTap,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            SettingsIcon(
                              icon,
                              sourceInstanceId: sourceInstanceId,
                            ),
                            const Spacer(),
                            if (badge != null) ...[
                              badge!,
                              const SizedBox(width: WowDesignTokens.space4),
                            ],
                            Icon(
                              Icons.chevron_right_rounded,
                              color: tokens.muted,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(title, style: theme.textTheme.bodyLarge),
                        if (trailingValue != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            trailingValue!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.accent,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                        if (subtitle != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            subtitle!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return WowPressScale(
          enabled: onTap != null,
          child: ListTile(
            minTileHeight: subtitle == null ? 56 : 64,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 4,
            ),
            leading: SettingsIcon(icon, sourceInstanceId: sourceInstanceId),
            title: Text(title),
            subtitle: subtitle == null
                ? null
                : Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (badge != null) ...[
                  badge!,
                  const SizedBox(width: WowDesignTokens.space4),
                ],
                if (trailingValue != null) ...[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: Text(
                      trailingValue!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: WowDesignTokens.space4),
                ],
                Icon(
                  Icons.chevron_right_rounded,
                  color: tokens.muted,
                  size: 20,
                ),
              ],
            ),
            onTap: onTap == null ? null : _handleTap,
          ),
        );
      },
    );
  }
}

/// Site settings use their declared palette; shared settings use the app theme.
class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.icon, {this.sourceInstanceId, super.key});
  final IconData icon;
  final String? sourceInstanceId;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (sourceInstanceId != null) {
      return SourceBrandMark(sourceInstanceId!, icon: icon);
    }
    final scheme = HostTheme.of(context).colorScheme;
    final background = scheme.primaryContainer;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        icon,
        size: 22,
        color: sourceContrast(background, preferred: scheme.primary),
      ),
    );
  }
}

class SettingsPageBody extends StatelessWidget {
  const SettingsPageBody({
    required this.children,
    this.controller,
    this.onRefresh,
    super.key,
  });
  final List<Widget> children;
  final ScrollController? controller;
  final Future<void> Function()? onRefresh;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final scrollPadding = wowScrollPadding(
      context,
      const EdgeInsets.all(WowDesignTokens.space16),
    );
    final physics = onRefresh == null
        ? null
        : const AlwaysScrollableScrollPhysics();
    Widget scrollable = SettingsLocation.of(context) != null
        ? SingleChildScrollView(
            controller: controller,
            physics: physics,
            padding: scrollPadding,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          )
        : ListView(
            controller: controller,
            physics: physics,
            padding: scrollPadding,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: children,
          );
    if (onRefresh != null) {
      scrollable = RefreshIndicator(onRefresh: onRefresh!, child: scrollable);
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: scrollable,
      ),
    );
  }
}

/// Presents a form using the unified responsive [WowFormSheet] container.
Future<Map<String, String>?> showSettingsFormSheet({
  required BuildContext context,
  required String title,
  required List<Map<String, dynamic>> fields,
  required String submitLabel,
  Map<String, dynamic> Function()? present,
}) => showWowFormSheet<Map<String, String>>(
  context: context,
  builder: (_) => _SettingsFormSheetBody(
    title: title,
    fields: fields,
    submitLabel: submitLabel,
    present: present,
  ),
);

class _SettingsFormSheetBody extends StatefulWidget {
  const _SettingsFormSheetBody({
    required this.title,
    required this.fields,
    required this.submitLabel,
    this.present,
  });
  final String title, submitLabel;
  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> Function()? present;
  @override
  State<_SettingsFormSheetBody> createState() => _SettingsFormSheetBodyState();
}

mixin _SettingsFormFields<T extends StatefulWidget> on State<T> {
  List<Map<String, dynamic>> get fields;
  final _controllers = <String, TextEditingController>{};
  final _invalid = <String>{};
  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final active = fields;
    _invalid.clear();
    final values = <String, String>{};
    for (final field in active) {
      final key = field['key'] as String;
      final text = _controllers[key]?.text ?? '';
      if (field['required'] == true && text.trim().isEmpty) _invalid.add(key);
      values[key] = text;
    }
    if (_invalid.isNotEmpty) {
      setState(() {});
      return;
    }
    Navigator.pop(context, values);
  }

  List<Widget> _inputs() {
    final active = fields;
    return [
      for (final field in active) _input(field, identical(field, active.last)),
    ];
  }

  Widget _input(Map<String, dynamic> field, bool last) {
    final key = field['key'] as String;
    final secret = field['secret'] == true;
    final label = '${field['label']}';
    return Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space12),
      child: TextField(
        controller: _controllers.putIfAbsent(key, TextEditingController.new),
        obscureText: secret,
        autocorrect: !secret,
        enableSuggestions: !secret,
        enableIMEPersonalizedLearning: !secret,
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        onSubmitted: last ? (_) => _submit() : null,
        onChanged: (text) {
          if (_invalid.contains(key) && text.trim().isNotEmpty) {
            setState(() => _invalid.remove(key));
          }
        },
        decoration: InputDecoration(
          labelText: label,
          errorText: _invalid.contains(key) ? ht('hEnter388', [label]) : null,
        ),
      ),
    );
  }
}

class _SettingsFormSheetBodyState extends State<_SettingsFormSheetBody>
    with _SettingsFormFields<_SettingsFormSheetBody> {
  @override
  List<Map<String, dynamic>> get fields =>
      jsonMaps(widget.present?.call()['fields'] ?? widget.fields);

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final presented = widget.present?.call();
    return WowFormSheet.fields(
      title: '${presented?['label'] ?? widget.title}',
      content: Column(mainAxisSize: MainAxisSize.min, children: _inputs()),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(ht('hCancel393')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(hostLabel(widget.submitLabel)),
        ),
      ],
    );
  }
}

/// Controllers belong to the dialog route, including its closing animation.
class SettingsFormDialog extends StatefulWidget {
  const SettingsFormDialog({
    required this.title,
    required this.fields,
    required this.submitLabel,
    this.present,
    super.key,
  });
  final String title, submitLabel;
  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> Function()? present;
  @override
  State<SettingsFormDialog> createState() => _SettingsFormDialogState();
}

class _SettingsFormDialogState extends State<SettingsFormDialog>
    with _SettingsFormFields<SettingsFormDialog> {
  @override
  List<Map<String, dynamic>> get fields =>
      jsonMaps(widget.present?.call()['fields'] ?? widget.fields);

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WowDesignTokens.dialogRadius),
      ),
      title: Text('${widget.present?.call()['label'] ?? widget.title}'),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, children: _inputs()),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(ht('hCancel393')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(hostLabel(widget.submitLabel)),
        ),
      ],
    );
  }
}
