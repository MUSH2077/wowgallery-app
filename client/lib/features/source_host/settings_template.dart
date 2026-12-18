import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import 'source_branding.dart';
import 'settings_location.dart';
import '../../shared/widgets/host_action_theme.dart';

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
  static Map<String, SourceSettingsEntry> get entries => {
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
      ht('hBrowsingAndCards332'),
      ht('hLayoutColumnsDensityAndCardInformation86'),
      Icons.grid_view_outlined,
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
      ht('hHistoryBlockingAndLocalTags314'),
      ht('hManageOnlyThisSourceSRecordsIn278'),
      Icons.history_outlined,
    ),
    'user-backup': SourceSettingsEntry(
      'user-backup',
      ht('hSourceUserBackup'),
      ht('hSourceUserBackupPageHint'),
      Icons.backup_outlined,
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

  static String sectionTitle(String id, SourceDescription? description) =>
      id == 'account' && description?.auth.kind == 'permission'
      ? ht('hPermissionsAndAuthorization414')
      : entries[id]?.title ?? ht('hSourceSettings310');

  static List<SourceSettingsGroup> groups(SourceDescription description) {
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
      if (declared.contains('connection')) entries['connection']!,
    ];
    final site = <SourceSettingsEntry>[
      for (final id in ['search', 'content', 'download', 'plugin'])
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
        SourceSettingsGroup(ht('hAccountAndConnection643'), account),
      if (site.isNotEmpty)
        SourceSettingsGroup(ht('hSiteCapabilities625'), site),
      SourceSettingsGroup(ht('hBrowsingAndReading333'), [
        for (final id in ['display', 'reader', 'sharing']) entries[id]!,
        if (description.playback.supported)
          SourceSettingsEntry(
            'video',
            ht('hVideoPreferencesForThisSite63'),
            ht('hMuteSpeedVersionsAndPlaybackPosition289'),
            Icons.play_circle_outline,
          ),
      ]),
      SourceSettingsGroup(ht('hLocalManagement60'), [
        entries['application-download']!,
        entries['history']!,
        entries['user-backup']!,
      ]),
      SourceSettingsGroup(ht('hInstancesAndPlugins442'), [
        entries['appearance']!,
        entries['advanced']!,
      ]),
    ];
  }
}

class SettingsGroup extends StatelessWidget {
  const SettingsGroup(this.title, {required this.children, super.key});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (children.isEmpty) return const SizedBox.shrink();
    final tokens = WowDesignTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(color: tokens.muted),
            ),
          ),
          Material(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(WowDesignTokens.sheetRadius),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 68,
                      endIndent: 16,
                      color: tokens.border.withValues(alpha: .5),
                    ),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsMenuTile extends StatelessWidget {
  const SettingsMenuTile({
    required this.title,
    required this.icon,
    required this.onTap,
    this.subtitle,
    this.sourceInstanceId,
    super.key,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final String? sourceInstanceId;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
        if (largeText && constraints.maxWidth < 400) {
          final theme = Theme.of(context);
          return MergeSemantics(
            child: Semantics(
              button: true,
              enabled: onTap != null,
              child: InkWell(
                onTap: onTap,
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
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(title, style: theme.textTheme.bodyLarge),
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
          );
        }
        return ListTile(
          minTileHeight: 64,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
          leading: SettingsIcon(icon, sourceInstanceId: sourceInstanceId),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle!),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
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

class _SettingsFormDialogState extends State<SettingsFormDialog> {
  late final controllers = {
    for (final field in widget.fields)
      '${field['key']}': TextEditingController(),
  };
  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AlertDialog(
      title: Text('${widget.present?.call()['label'] ?? widget.title}'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final field in jsonMaps(
            widget.present?.call()['fields'] ?? widget.fields,
          ))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: controllers[field['key']],
                obscureText: field['secret'] == true,
                autocorrect: field['secret'] != true,
                enableSuggestions: field['secret'] != true,
                decoration: InputDecoration(labelText: '${field['label']}'),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(ht('hCancel393')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, {
            for (final entry in controllers.entries)
              entry.key: entry.value.text,
          }),
          child: Text(hostLabel(widget.submitLabel)),
        ),
      ],
    );
  }
}
