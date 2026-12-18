import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import '../../core/host_strings.dart';
import 'wow_containers.dart';

Widget gallerySettingLabel(String title, bool overridden) => Text.rich(
  TextSpan(
    text: title,
    children: [
      if (overridden)
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Tooltip(
              message: ht('hBrowseSourceOverride'),
              child: const Icon(Icons.circle, size: 6),
            ),
          ),
        ),
    ],
  ),
);

class GallerySettingReset extends StatelessWidget {
  const GallerySettingReset({
    required this.child,
    required this.overridden,
    this.onReset,
    super.key,
  });
  final Widget child;
  final bool overridden;
  final Future<void> Function()? onReset;

  Future<void> _open(BuildContext context) async {
    await showWowActionSheet<void>(
      context: context,
      builder: (sheet) => WowActionSheet(
        sections: [
          WowActionSection(
            children: [
              ListTile(
                leading: const Icon(Icons.restore),
                title: Text(ht('hBrowseResetInheritance')),
                enabled: overridden,
                onTap: !overridden
                    ? null
                    : () {
                        Navigator.pop(sheet);
                        onReset!();
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => onReset == null
      ? child
      : Semantics(
          customSemanticsActions: {
            CustomSemanticsAction(label: ht('hBrowseResetInheritance')): () =>
                _open(context),
          },
          child: GestureDetector(
            onLongPress: () => _open(context),
            child: child,
          ),
        );
}

class GalleryCompactChoice<T> extends StatelessWidget {
  const GalleryCompactChoice({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.overridden = false,
    super.key,
  });
  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final bool overridden;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () async {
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
                    leading: Icon(
                      option.key == value
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    onTap: () => Navigator.pop(sheet, option.key),
                  ),
              ],
            ),
          ],
        ),
      );
      if (picked != null) onChanged(picked);
    },
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(flex: 5, child: gallerySettingLabel(title, overridden)),
            const SizedBox(width: 12),
            Flexible(
              flex: 4,
              child: Text(
                options[value] ?? '$value',
                textAlign: TextAlign.end,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    ),
  );
}
