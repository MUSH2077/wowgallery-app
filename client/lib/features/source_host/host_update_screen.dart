import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/design_tokens.dart';
import '../../core/host_release.dart';
import '../../core/host_strings.dart';
import '../../core/host_updates.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';
import 'settings_template.dart';

class HostUpdateScreen extends ConsumerStatefulWidget {
  const HostUpdateScreen({super.key});
  @override
  ConsumerState<HostUpdateScreen> createState() => _HostUpdateScreenState();
}

class _HostUpdateScreenState extends ConsumerState<HostUpdateScreen> {
  String? _prompted;
  bool _entered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _entered = true);
      unawaited(ref.read(hostUpdatesProvider).check());
    });
  }

  Future<void> _open(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on Exception {
      /* No browser registered. Report the failure below. */
    }
    if (mounted) {
      showWowToast(
        context,
        ht('hHostUpdateFailedOpen'),
        tone: WowToastTone.error,
      );
    }
  }

  Future<void> _notes(HostRelease release) async {
    final u = ref.read(hostUpdatesProvider);
    final available = u.available;
    final open = await showWowConfirmDialog(
      context: context,
      title:
          '${ht(available ? 'hHostUpdateAvailable' : 'hHostUpdateNotes')} · ${release.tag}',
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(HostStrings.date(release.published.toLocal())),
            const SizedBox(height: 16),
            if (release.notes.isEmpty)
              Text(ht('hHostUpdateNoNotes'))
            else
              MarkdownBody(
                data: release.notes,
                // Never render external tracking pixels or resolve local paths.
                imageBuilder: (_, title, alt) => Text(alt ?? title ?? ''),
                onTapLink: (_, href, _) {
                  final target = href == null ? null : Uri.tryParse(href);
                  if (target != null &&
                      target.scheme == 'https' &&
                      target.host == release.page.host &&
                      target.userInfo.isEmpty &&
                      target.port == 443 &&
                      target.path.startsWith(
                        '/${release.page.pathSegments.take(2).join('/')}/',
                      )) {
                    unawaited(_open(target));
                  } else if (mounted) {
                    showWowToast(
                      context,
                      ht('hHostUpdateFailedOpen'),
                      tone: WowToastTone.warning,
                    );
                  }
                },
              ),
          ],
        ),
      ),
      confirmLabel: ht('hHostUpdateReleasePage'),
      cancelLabel: ht('hHostUpdateNotNow'),
    );
    if (!mounted) return;
    if (u.release == release) await u.markShown();
    if (open && mounted) await _open(release.page);
  }

  Widget _version(HostUpdates u) {
    final current = u.build;
    final latest = u.release;
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Icon(Icons.system_update_rounded, color: color, size: 40),
          const SizedBox(height: 12),
          Text(
            current == null ? 'WowGallery' : 'WowGallery ${current.version}',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          if (current != null)
            Text(
              '${ht(current.official ? 'hHostUpdatePublic' : 'hHostUpdateLocal')} · ${current.abi} · #${current.code}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 12),
          if (u.checking) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(ht('hHostUpdateChecking')),
          ] else if (u.problem != null)
            Text(
              ht(switch (u.problem!) {
                UpdateProblem.rateLimit => 'hHostUpdateLimit',
                UpdateProblem.unavailable => 'hHostUpdateUnavailable',
                UpdateProblem.network => 'hHostUpdateNetwork',
                UpdateProblem.integrity => 'hHostUpdateIntegrity',
                UpdateProblem.storage => 'hHostUpdateStorage',
                UpdateProblem.settings => 'hHostUpdateSettings',
              }),
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.error),
            )
          else if (latest != null)
            Text(
              ht(
                u.available
                    ? 'hHostUpdateAvailable'
                    : current?.version == latest.version.toString()
                    ? 'hHostUpdateCurrent'
                    : 'hHostUpdateAhead',
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(color: color),
            ),
          if (!u.checking) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.refresh),
              label: Text(ht('hHostUpdateCheck')),
              onPressed: u.busy ? null : () => u.check(force: true),
            ),
          ],
          if (u.checked case final time?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${ht('hHostUpdateChecked')} · ${HostStrings.date(time)}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  Widget _release(HostUpdates u, HostRelease latest) {
    final current = u.build!;
    final apk = latest.asset;
    final downloadable = latest.canDownload(current);
    return SettingsGroup(
      ht('hHostUpdateNotes'),
      children: [
        SettingsMenuTile(
          title: latest.tag,
          icon: Icons.new_releases_outlined,
          subtitle: HostStrings.date(latest.published.toLocal()),
          onTap: u.busy ? null : () => _notes(latest),
        ),
        if (u.available && !downloadable && current.official)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(ht('hHostUpdateNoAsset')),
          ),
        if (downloadable && apk != null) ...[
          if (u.progress case final progress?)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  LinearProgressIndicator(value: progress),
                  const SizedBox(height: 8),
                  Text(
                    '${ht('hHostUpdateTransfer')} · ${(progress * 100).floor()}%',
                  ),
                  TextButton(
                    onPressed: u.cancel,
                    child: Text(ht('hHostUpdateCancel')),
                  ),
                ],
              ),
            )
          else if (u.ready)
            SettingsMenuTile(
              icon: Icons.verified_outlined,
              title: ht('hHostUpdateExport'),
              subtitle:
                  '${ht('hHostUpdateReady')} · ${ht('hHostUpdateExportHint')}',
              onTap: u.busy
                  ? null
                  : () async {
                      if (await u.export() && mounted) {
                        showWowToast(context, ht('hHostUpdateSaved'));
                      }
                    },
            )
          else
            SettingsMenuTile(
              icon: Icons.download_outlined,
              title: ht('hHostUpdateDownload'),
              subtitle:
                  '${current.abi} · ${(apk.size / 1048576).toStringAsFixed(1)} MiB',
              onTap: u.busy ? null : () => u.download(),
            ),
        ],
        if (u.available)
          if (u.skipped || u.snoozed)
            SettingsMenuTile(
              icon: Icons.notifications_active_outlined,
              title: ht('hHostUpdateUndo'),
              subtitle: ht(
                u.skipped ? 'hHostUpdateSkipped' : 'hHostUpdateSnoozed',
              ),
              onTap: u.busy ? null : u.remind,
            )
          else
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: u.busy ? null : u.later,
                  child: Text(ht('hHostUpdateLater')),
                ),
                TextButton(
                  onPressed: u.busy ? null : u.skip,
                  child: Text(ht('hHostUpdateSkip')),
                ),
              ],
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final u = ref.watch(hostUpdatesProvider);
    final release = u.release;
    if (_entered &&
        release != null &&
        u.shouldPrompt &&
        _prompted != release.tag &&
        ModalRoute.isCurrentOf(context) != false) {
      _prompted = release.tag;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            ModalRoute.isCurrentOf(context) == false ||
            u.release != release ||
            !u.shouldPrompt) {
          return;
        }
        unawaited(_notes(release));
      });
    }
    return Scaffold(
      appBar: AppBar(title: Text(ht('hHostUpdates'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            _version(u),
            if (u.build?.official == false)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  ht('hHostUpdateLocalHint'),
                  style: TextStyle(color: WowDesignTokens.of(context).accent),
                ),
              ),
            if (release != null) _release(u, release),
            SettingsGroup(
              ht('hHostUpdateChannel'),
              children: [
                SettingsChoiceTile<bool>(
                  title: ht('hHostUpdateChannel'),
                  value: u.previews,
                  options: {
                    false: ht('hHostUpdateStable'),
                    true: ht('hHostUpdatePreview'),
                  },
                  subtitle: ht('hHostUpdatePreviewNote'),
                  onChanged: u.busy ? null : u.setPreviews,
                ),
                SwitchListTile(
                  title: Text(ht('hHostUpdateAuto')),
                  subtitle: Text(ht('hHostUpdateAutoHint')),
                  value: u.autoCheck,
                  onChanged: u.busy ? null : u.setAutomatic,
                ),
                if (u.autoCheck) ...[
                  SettingsChoiceTile<int>(
                    title: ht('hHostUpdateHours'),
                    value: u.interval,
                    options: {
                      6: ht('hHostUpdateSix'),
                      24: ht('hHostUpdateDaily'),
                      72: ht('hHostUpdateThree'),
                    },
                    onChanged: u.busy ? null : u.setHours,
                  ),
                  if (u.build?.official == true && u.build?.canExport == true)
                    SwitchListTile(
                      title: Text(ht('hHostUpdateDownloadAuto')),
                      subtitle: Text(ht('hHostUpdateDownloadHint')),
                      value: u.autoDownload,
                      onChanged: u.busy ? null : u.setDownload,
                    ),
                ],
              ],
            ),
            SettingsGroup(
              ht('hHostUpdateSource'),
              footer: ht('hHostUpdateContact'),
              children: [
                SettingsMenuTile(
                  icon: Icons.history,
                  title: ht('hHostUpdateHistory'),
                  subtitle: 'GitHub · MUSH2077/wowgallery-app',
                  onTap: () => _open(
                    Uri.parse(
                      'https://github.com/MUSH2077/wowgallery-app/releases',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
