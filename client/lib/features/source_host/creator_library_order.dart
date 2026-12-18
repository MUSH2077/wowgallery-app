import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/host_strings.dart';
import '../../core/preference_store.dart';
import '../../plugins/creator_library.dart';
import '../../shared/widgets/wow_alphabet_index_bar.dart';
import '../../shared/widgets/wow_containers.dart';

/// A display preference shared by the local library and its source-scoped views.
enum CreatorLibraryOrder {
  newest('hCreatorSortNewest'),
  oldest('hCreatorSortOldest'),
  nameAsc('hCreatorSortNameAsc'),
  nameDesc('hCreatorSortNameDesc'),
  fewest('hCreatorSortFewest'),
  most('hCreatorSortMost');

  const CreatorLibraryOrder(this.labelKey);
  final String labelKey;
  static const _key = 'wowgallery_creator_library_order';

  bool get byName => this == nameAsc || this == nameDesc;

  static CreatorLibraryOrder read(SharedPreferences preferences) {
    final saved = readLocalPreference<Object>(preferences, _key);
    return values.firstWhereOrNull((order) => order.name == saved) ?? newest;
  }

  /// Commit before rebuilding so a failed write leaves the previous order visible.
  Future<void> save(SharedPreferences preferences) =>
      commitLocalPreference(preferences, _key, name);

  /// The store appends creators and preserves their insertion order on edits.
  /// Checking a profile is unrelated to adding it. Never use checkedAt as a date.
  List<LibraryCreator> arrange(List<LibraryCreator> addedOrder) {
    if (this == oldest) return addedOrder;
    final rows = addedOrder.reversed.toList();
    // Stable sorting keeps newer entries first within an equal name or count.
    if (this == newest) return rows;
    if (!byName) {
      final direction = this == fewest ? 1 : -1;
      mergeSort(
        rows,
        compare: (a, b) =>
            direction * a.accounts.length.compareTo(b.accounts.length),
      );
      return rows;
    }
    // Match the shared A–Z index for Latin, Han and kana names. Compare
    // numeric runs naturally within an initial (Artist 2 before Artist 10).
    final keys = {
      for (final creator in rows)
        creator: (
          alphabetIndexKey(creator.name),
          creator.name.trim().toLowerCase(),
        ),
    };
    mergeSort(
      rows,
      compare: (a, b) {
        final left = keys[a]!, right = keys[b]!;
        if (left.$1 != right.$1) {
          if (left.$1 == '#') return 1;
          if (right.$1 == '#') return -1;
        }
        final initial = left.$1.compareTo(right.$1);
        final result = initial == 0
            ? compareNatural(left.$2, right.$2)
            : initial;
        return this == nameAsc ? result : -result;
      },
    );
    return rows;
  }

  Future<CreatorLibraryOrder?> pick(BuildContext context) =>
      showWowFormSheet<CreatorLibraryOrder>(
        context: context,
        builder: (sheet) => WowFormSheet(
          title: ht('rSort333'),
          body: ListView(
            shrinkWrap: true,
            children: [
              for (final option in values)
                ListTile(
                  key: ValueKey('creator-order-${option.name}'),
                  selected: option == this,
                  title: Text(ht(option.labelKey)),
                  trailing: option == this
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(sheet, option),
                ),
            ],
          ),
        ),
      );
}
