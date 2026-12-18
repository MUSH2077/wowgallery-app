import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import '../l10n/app_localizations.dart';
import '../l10n/host_messages.dart';

/// UI locale only; never used to change source queries or account configuration.
class HostStrings {
  static Locale locale = const Locale('zh');
  static void bind(BuildContext context) {
    // Establish an inherited dependency without replacing the page or its state.
    Localizations.maybeLocaleOf(context);
  }

  static AppLocalizations get messages => lookupAppLocalizations(locale);
  static String number(num value) =>
      NumberFormat.decimalPattern(locale.languageCode).format(value);

  /// Numeric display values include source counts serialized as JSON strings.
  /// Callers use this only for counts and statistics, never content or IDs.
  static String value(Object? value) {
    final numeric = value is num
        ? value
        : value is String
        ? num.tryParse(value)
        : null;
    return numeric != null && numeric.isFinite
        ? number(numeric)
        : '${value ?? ''}';
  }

  static String dateValue(Object? value, {String? fallback}) {
    final parsed = DateTime.tryParse('${value ?? ''}');
    return parsed == null ? fallback ?? '${value ?? ''}' : date(parsed);
  }

  static String decimal(num value, int places) =>
      NumberFormat('0.${'0' * places}', locale.languageCode).format(value);
  static final _dates = _dateFormats();
  static Map<String, DateFormat> _dateFormats() {
    initializeDateFormatting();
    return {
      for (final code in ['zh', 'en']) code: DateFormat.yMd(code).add_Hm(),
    };
  }

  static String date(DateTime value) =>
      _dates[locale.languageCode]!.format(value.toLocal());
  static String bytes(int value) {
    const units = ['B', 'KiB', 'MiB', 'GiB'];
    var size = value.toDouble(), unit = 0;
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit++;
    }
    return '${NumberFormat(unit == 0 ? '0' : '0.#', locale.languageCode).format(size)} ${units[unit]}';
  }
}

String ht(String key, [List<Object?> args = const []]) => resolveHostMessage(
  HostStrings.messages,
  key,
  args.map((v) => v is num ? HostStrings.number(v) : v ?? '').toList(),
);

/// For host-owned legacy labels and errors only. Never apply to source content.
String hostLabel(String label) {
  final key = hostMessageKeys[label] ?? _englishHostLabels[label];
  return key == null ? label : ht(key);
}

final _englishHostLabels = {
  for (final entry in hostMessageKeys.entries)
    if (!hostParameterizedMessages.contains(entry.value))
      resolveHostMessage(
        lookupAppLocalizations(const Locale('en')),
        entry.value,
        const [],
      ): entry.value,
};
