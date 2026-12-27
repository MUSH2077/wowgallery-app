import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_deck_motion.dart';
import 'work_selection_overlay.dart' show WowUnifiedPreviewScaffold;

/// Opens the selected cards from the capsule. Removing a card calls the
/// caller immediately; dismissing the preview keeps the remaining selection.
Future<void> showRecordSelectionPreview<T>(
  BuildContext context, {
  required GlobalKey capsuleKey,
  required List<T> items,
  required String Function(T) title,
  required Widget Function(T) media,
  required ValueChanged<T> onDeselect,
}) {
  if (items.isEmpty) return Future.value();
  final capsule = capsuleKey.currentContext?.findRenderObject();
  final origin = capsule is RenderBox && capsule.hasSize
      ? capsule.localToGlobal(capsule.size.center(Offset.zero))
      : null;
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: reduceMotion
        ? Duration.zero
        : WowDesignTokens.sharedElementMotion,
    transitionBuilder: (context, animation, _, child) {
      if (origin == null || reduceMotion) return child;
      final progress = wowDeckDealEasing.transform(animation.value);
      final center = MediaQuery.sizeOf(context).center(Offset.zero);
      return Transform.translate(
        offset: Offset.lerp(origin - center, Offset.zero, progress)!,
        child: Transform.scale(scale: .16 + .84 * progress, child: child),
      );
    },
    pageBuilder: (_, _, _) => _RecordSelectionPreview<T>(
      items: items,
      title: title,
      media: media,
      onDeselect: (item) {
        if (context.mounted) onDeselect(item);
      },
    ),
  );
}

class _RecordSelectionPreview<T> extends StatefulWidget {
  const _RecordSelectionPreview({
    required this.items,
    required this.title,
    required this.media,
    required this.onDeselect,
  });
  final List<T> items;
  final String Function(T) title;
  final Widget Function(T) media;
  final ValueChanged<T> onDeselect;

  @override
  State<_RecordSelectionPreview<T>> createState() =>
      _RecordSelectionPreviewState<T>();
}

class _RecordSelectionPreviewState<T>
    extends State<_RecordSelectionPreview<T>> {
  late final _records = widget.items.toList();
  final _pager = PageController(viewportFraction: .86);
  int _index = 0;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop();

  void _remove() {
    final last = _records.length == 1;
    widget.onDeselect(_records[_index]);
    if (last) {
      _close();
      return;
    }
    setState(() {
      _records.removeAt(_index);
      _index = _index.clamp(0, _records.length - 1);
    });
    if (_pager.hasClients) _pager.jumpToPage(_index);
  }

  @override
  Widget build(BuildContext context) {
    final record = _records[_index];
    return WowUnifiedPreviewScaffold(
      title: widget.title(record),
      badgeLabel: '${_index + 1}/${_records.length}',
      onClose: _close,
      media: PageView.builder(
        key: const ValueKey('record-selection-preview'),
        controller: _pager,
        itemCount: _records.length,
        onPageChanged: (index) {
          if (index < _records.length) setState(() => _index = index);
        },
        itemBuilder: (context, index) => Padding(
          key: ValueKey(_records[index]),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(WowDesignTokens.dialogRadius),
            child: widget.media(_records[index]),
          ),
        ),
      ),
      bottomActions: Wrap(
        alignment: WrapAlignment.center,
        children: [
          TextButton.icon(
            onPressed: _remove,
            icon: const Icon(Icons.remove_circle_outline),
            label: Text(ht('hSelectionDeselectRecord')),
          ),
          TextButton.icon(
            onPressed: _close,
            icon: const Icon(Icons.add_rounded),
            label: Text(ht('hSelectionContinueMultiSelect')),
          ),
        ],
      ),
    );
  }
}
