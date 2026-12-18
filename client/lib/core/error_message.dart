import 'package:flutter/widgets.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../plugins/plugin_runtime.dart';
import '../l10n/app_localizations.dart';
import '../l10n/host_messages.dart';
import 'host_strings.dart';

// Host-authored fallback templates are also read for old persisted records.
final _hostCatalog = PluginLocalization.fromJson({
  'defaultLocale': 'zh-Hans',
  'locales': {
    'zh-Hans': {
      for (final e in hostMessageKeys.entries)
        if (RegExp(r'[\u3400-\u9fff]').hasMatch(e.key)) e.value: e.key,
    },
    'en': {
      for (final e in hostMessageKeys.entries)
        if (RegExp(r'[\u3400-\u9fff]').hasMatch(e.key))
          e.value: resolveHostMessage(
            lookupAppLocalizations(const Locale('en')),
            e.value,
            List.generate(12, (i) => '{p$i}'),
          ),
    },
  },
});

class ErrorMessage {
  const ErrorMessage(
    this.code,
    this.fallback, {
    this.key,
    this.args = const {},
    this.pluginId,
  });
  final String code, fallback;
  final String? key, pluginId;
  final Map<String, dynamic> args;
  factory ErrorMessage.capture(Object error) {
    if (error is PluginExecutionException) {
      final reference = error.localization == null
          ? _hostCatalog.identify(error.message)
          : null;
      return ErrorMessage(
        error.code,
        error.message,
        key: error.messageKey ?? reference?.key,
        args: error.messageKey == null
            ? reference?.args ?? {}
            : error.messageArgs,
        pluginId: error.pluginId,
      );
    }
    final message = error is FormatException
        ? error.message
        : error is StateError
        ? error.message
        : error is String
        ? error
        : '';
    final reference = _hostCatalog.identify(message);
    return ErrorMessage(
      error is FormatException ? 'invalid' : 'storage',
      message,
      key: reference?.key,
      args: reference?.args ?? {},
    );
  }
  Map<String, dynamic> toJson() => {
    'code': code,
    'messageKey': key,
    'messageArgs': args,
    if (pluginId != null) 'pluginId': pluginId,
  };
  factory ErrorMessage.fromJson(Map<String, dynamic> value, String fallback) {
    final legacy = value['messageKey'] == null && value['pluginId'] == null
        ? _hostCatalog.identify(fallback)
        : null;
    return ErrorMessage(
      '${value['code'] ?? 'legacy'}',
      fallback,
      key: value['messageKey'] as String? ?? legacy?.key,
      args: legacy?.args ?? jsonMap(value['messageArgs']),
      pluginId: value['pluginId'] as String?,
    );
  }
  String render({PluginLocalization? catalog}) {
    if (pluginId != null) {
      return catalog?.text(
            key,
            locale: HostStrings.locale.languageCode == 'zh' ? 'zh-Hans' : 'en',
            fallback: fallback,
            args: args,
          ) ??
          fallback;
    }
    if (key != null) {
      return _hostCatalog.text(
        key,
        locale: HostStrings.locale.languageCode == 'zh' ? 'zh-Hans' : 'en',
        fallback: fallback,
        args: args,
      );
    }
    return fallback.isNotEmpty
        ? fallback
        : ht('hSourceFailedToLoadCheckConnectionConfiguration307');
  }
}

String renderError(Object error) => ErrorMessage.capture(error).render(
  catalog: error is PluginExecutionException ? error.localization : null,
);
String renderHostStatus(String text) => ErrorMessage.capture(text).render();
