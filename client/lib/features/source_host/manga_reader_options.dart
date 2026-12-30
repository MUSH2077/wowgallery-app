import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'settings_search_catalog.dart';

Map<String, String> mangaGapChoices() => {
  '0': ht('hReaderNoGap'),
  for (final size in ['8', '16', '24']) size: '$size dp',
};

const mangaEdgeChoices = {'18': '18%', '28': '28%', '38': '38%'};

/// Uses the same source overrides as the settings screen. A change is live,
/// so closing or swiping the sheet never requires a separate apply step.
class MangaReaderOptions extends StatelessWidget {
  const MangaReaderOptions({
    required this.values,
    required this.overridden,
    required this.change,
    required this.reset,
    super.key,
  });

  final Map<String, dynamic> values;
  final Set<String> overridden;
  final Future<void> Function(String, dynamic) change;
  final Future<void> Function(String) reset;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final motion = reduced ? Duration.zero : WowDesignTokens.standardMotion;
    final strip = values['readerMode'] == 'continuous';

    Widget withReset(String key, Widget child) => Row(
      children: [
        Expanded(child: child),
        if (overridden.contains(key))
          IconButton(
            key: ValueKey('reader-reset-$key'),
            tooltip: ht('hBrowseResetInheritance'),
            icon: const Icon(Icons.restore_rounded, size: 20),
            onPressed: () => reset(key),
          ),
      ],
    );

    Widget toggle(String key, {String? label}) {
      final text = label ?? gallerySettingTitle(key);
      final enabled = values[key] == true;
      // Keep the switch in the same place when the reset action appears.
      return InkWell(
        key: ValueKey('manga-option:$key'),
        excludeFromSemantics: true,
        canRequestFocus: false,
        onTap: () => change(key, !enabled),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              Expanded(
                child: withReset(
                  key,
                  ExcludeSemantics(
                    child: Text(text, style: theme.textTheme.bodyLarge),
                  ),
                ),
              ),
              Semantics(
                label: text,
                child: Switch(
                  value: enabled,
                  onChanged: (value) => change(key, value),
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget group(String key, Widget content) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: withReset(
            key,
            Text(gallerySettingTitle(key), style: theme.textTheme.titleSmall),
          ),
        ),
        content,
        const SizedBox(height: 8),
      ],
    );

    Widget choices(String key, Map<String, String> options) => group(
      key,
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final entry in options.entries)
            ChoiceChip(
              key: ValueKey('manga-option:$key-${entry.key}'),
              label: Text(entry.value),
              showCheckmark: false,
              selected: values[key] == entry.key,
              onSelected: (selected) {
                if (selected) change(key, entry.key);
              },
            ),
        ],
      ),
    );

    Widget modes() => group(
      'readerMode',
      LayoutBuilder(
        builder: (context, box) {
          final singleColumn =
              box.maxWidth < 280 ||
              MediaQuery.textScalerOf(context).scale(14) > 20;
          final width = singleColumn ? box.maxWidth : (box.maxWidth - 8) / 2;
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (id, icon, label) in const [
                ('ltr', Icons.arrow_forward_rounded, 'hReaderToRight'),
                ('rtl', Icons.arrow_back_rounded, 'hReaderToLeft'),
                (
                  'vertical',
                  Icons.vertical_align_bottom_rounded,
                  'hReaderDown',
                ),
                ('continuous', Icons.view_day_outlined, 'hReaderStrip'),
              ])
                SizedBox(
                  width: width,
                  child: Semantics(
                    selected: values['readerMode'] == id,
                    child: TextButton.icon(
                      key: ValueKey('reader-mode-$id'),
                      onPressed: () => change('readerMode', id),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 12,
                        ),
                        minimumSize: const Size(0, 54),
                        animationDuration: motion,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            WowDesignTokens.controlRadius,
                          ),
                        ),
                        backgroundColor: values['readerMode'] == id
                            ? colors.primaryContainer
                            : colors.surfaceContainerHighest,
                        foregroundColor: values['readerMode'] == id
                            ? colors.onPrimaryContainer
                            : colors.onSurface,
                      ),
                      icon: Icon(icon, size: 20),
                      label: Text(ht(label), textAlign: TextAlign.center),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );

    Widget reveal(bool show, Widget child) => AnimatedSize(
      alignment: Alignment.topCenter,
      duration: motion,
      curve: WowDesignTokens.outQuintEnter,
      child: show ? child : const SizedBox(width: double.infinity),
    );

    Widget pane(String id, List<Widget> children) => ListView(
      key: PageStorageKey('reader-tab-$id'),
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: children,
    );

    final scrollTabs =
        MediaQuery.textScalerOf(context).scale(14) > 18 ||
        MediaQuery.sizeOf(context).width < 350;
    return SizedBox(
      height: 464,
      child: DefaultTabController(
        length: 3,
        animationDuration: motion,
        child: Column(
          children: [
            TabBar(
              isScrollable: scrollTabs,
              tabAlignment: scrollTabs
                  ? TabAlignment.center
                  : TabAlignment.fill,
              indicatorSize: TabBarIndicatorSize.label,
              tabs: [
                for (final key in [
                  'hReaderLayoutTab',
                  'hReaderDisplayTab',
                  'hReaderInputTab',
                ])
                  Tab(text: ht(key)),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  pane('layout', [
                    modes(),
                    choices('readerFit', {
                      'screen': ht('hBrowseReaderScreen'),
                      'width': ht('hBrowseReaderWidth'),
                      'height': ht('hBrowseReaderHeight'),
                    }),
                    AnimatedSize(
                      duration: motion,
                      alignment: Alignment.topCenter,
                      curve: WowDesignTokens.outQuintEnter,
                      child: strip
                          ? choices('readerPageGap', mangaGapChoices())
                          : toggle('readerAnimateTurn'),
                    ),
                  ]),
                  pane('display', [
                    choices('readerBackground', {
                      'black': ht('hBrowseReaderBlack'),
                      'theme': ht('hBrowseReaderTheme'),
                    }),
                    toggle('readerPageNumber'),
                    toggle('readerKeepScreenOn', label: ht('hReaderAwake')),
                    toggle('readerRememberProgress'),
                  ]),
                  pane('input', [
                    if (!strip) ...[
                      toggle('readerTapZones', label: ht('hReaderEdges')),
                      reveal(
                        values['readerTapZones'] == true,
                        choices('readerEdgeWidth', mangaEdgeChoices),
                      ),
                    ],
                    toggle('readerVolumeKeys'),
                    reveal(
                      values['readerVolumeKeys'] == true,
                      toggle('readerInvertVolume'),
                    ),
                    toggle('readerDoubleTap'),
                    reveal(
                      values['readerDoubleTap'] == true,
                      choices('readerDoubleTapScale', const {
                        '2.0': '2.0×',
                        '2.5': '2.5×',
                        '3.0': '3.0×',
                      }),
                    ),
                    toggle(
                      'longPressSaveDirect',
                      label: ht('hReaderLongPress'),
                    ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
