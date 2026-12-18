import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/host_strings.dart';
import '../../core/error_message.dart';
import '../../plugins/plugin_packages.dart';
import '../../shared/widgets/wow_interactive_button.dart';

/// Shares one read across parent rebuilds. Activation/rollback or a different
/// package store starts a new read without displaying the previous identity.
class ActiveSourcePackage extends StatelessWidget {
  const ActiveSourcePackage({
    super.key,
    required this.packages,
    required this.pluginId,
    required this.builder,
  });
  final PluginPackages packages;
  final String pluginId;
  final AsyncWidgetBuilder<SourcePackage?> builder;

  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: packages.activationChanges,
    builder: (context, _) => _PackageRead(
      key: ValueKey((
        packages,
        pluginId,
        packages.activationContext(pluginId),
        packages.activationEpoch(pluginId),
      )),
      parent: this,
    ),
  );
}

class _PackageRead extends StatefulWidget {
  const _PackageRead({required super.key, required this.parent});
  final ActiveSourcePackage parent;
  @override
  State<_PackageRead> createState() => _PackageReadState();
}

class _PackageReadState extends State<_PackageRead> {
  late final _read = widget.parent.packages.inspect(widget.parent.pluginId);
  @override
  Widget build(BuildContext context) => FutureBuilder<SourcePackage?>(
    future: _read,
    builder: widget.parent.builder,
  );
}

/// Read the activated package, independently of the APK's bundled candidate.
class SourcePluginVersion extends StatelessWidget {
  const SourcePluginVersion({
    required this.packages,
    required this.pluginId,
    required this.onOpenManagement,
    super.key,
  });
  final PluginPackages packages;
  final String pluginId;
  final VoidCallback onOpenManagement;

  @override
  Widget build(BuildContext context) => ActiveSourcePackage(
    packages: packages,
    pluginId: pluginId,
    builder: (context, snapshot) {
      String? pendingVersion;
      final pending = packages.pendingBundled[pluginId];
      if (pending != null) {
        try {
          pendingVersion = SourcePackage.decode(pending.bytes).manifest.version;
        } on FormatException {
          // The installation path reports and retains failed candidates. Do
          // not let an unreadable candidate hide the still activated version.
          pendingVersion = ht('rExtraUnknown25');
        }
      }
      final failure = packages.updateFailures[pluginId];
      return WowPressScale(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
          leading: const Icon(Icons.extension_outlined),
          title: Text(ht('hPluginVersion99')),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                snapshot.connectionState == ConnectionState.done
                    ? snapshot.data?.manifest.version ?? ht('rExtraUnknown25')
                    : '…',
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (pendingVersion != null)
                Text('${ht('hUpdateBundledPlugins218')} · $pendingVersion'),
              if (failure != null) Text(renderHostStatus(failure)),
            ],
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            HapticFeedback.selectionClick();
            onOpenManagement();
          },
        ),
      );
    },
  );
}
