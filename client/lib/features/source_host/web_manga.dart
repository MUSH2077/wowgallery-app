import 'package:source_plugin_sdk/source_plugin_sdk.dart';

// Only public work links in an explicitly non-capturing web flow are eligible.
// A sign-in callback, a session in the query, or an unrelated host never
// becomes a search string or a library entry.
bool webMangaFlow(PluginManifest manifest, Map<String, dynamic> flow) =>
    manifest.permissions.contains('auth') &&
    manifest.permissions.contains('http') &&
    manifest.requiredHostCapabilities.contains('auth.methods') &&
    manifest.requiredHostCapabilities.contains('search.urlQueries') &&
    flow['kind'] == 'webview' &&
    flow['callbackScheme'] == null &&
    flow['callbackHost'] == null &&
    flow['captureCookies'] != true &&
    flow['autoComplete'] != true &&
    flow['cookieDomain'] == null &&
    flow['localStorage'] == null;

Uri? webMangaLink(SourceDescription description, String? value, {Uri? origin}) {
  if (value == null ||
      value.length > 512 ||
      !description.capabilities.supports('search') ||
      !description.capabilities.supports('getWork') ||
      !description.capabilities.supports('beginAuth') ||
      !jsonMaps(
        description.auth.data['methods'],
      ).any((m) => m['id'] == 'web') ||
      !description.search.acceptsUrlQuery(value, 'works')) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.toString() != value ||
      (origin != null &&
          (origin.scheme != 'https' || origin.origin != uri.origin))) {
    return null;
  }
  // Require a single id after the declared path. Never forward a nested path.
  if (!description.search.urlQueries.any((rule) {
    final prefix = rule['pathPrefix'] as String;
    return rule['object'] == 'works' &&
        (rule['hosts'] as List).contains(uri.host) &&
        uri.path.startsWith(prefix) &&
        RegExp(
          r'^[A-Za-z0-9_-]{1,64}$',
        ).hasMatch(uri.path.substring(prefix.length));
  })) {
    return null;
  }
  return uri;
}

bool isWebManga(SourceDescription description, SourceWork work) =>
    work.type == 'manga' &&
    !work.mediaComplete &&
    work.assets.isEmpty &&
    work.extensions['chapters'] == null &&
    webMangaLink(description, work.pageUrl) != null;
