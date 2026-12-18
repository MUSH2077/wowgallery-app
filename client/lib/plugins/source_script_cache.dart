import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';

/// Volatile public bundles only. Account pages, APIs, media and writes stay live.
/// Permission checks happen in SourceHostBridge before reaching this interceptor.
class SourceScriptCache extends DioCacheInterceptor {
  SourceScriptCache()
    : super(
        options: CacheOptions(
          store: MemCacheStore(
            maxSize: 10 * 1024 * 1024,
            maxEntrySize: 2 * 1024 * 1024,
          ),
        ),
      );

  static const scopeKey = 'sourceScriptScope';
  static const _enabledKey = 'sourceScriptCacheEnabled';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final scope = options.extra[scopeKey];
    if (scope is! String ||
        options.method != 'GET' ||
        options.responseType == ResponseType.stream ||
        options.data != null ||
        options.uri.scheme != 'https' ||
        options.uri.hasQuery ||
        !options.uri.path.endsWith('.js') ||
        options.headers.isNotEmpty) {
      handler.next(options);
      return;
    }
    options.extra[_enabledKey] = true;
    options.extra.addAll(
      CacheOptions(
        store: null,
        keyBuilder: ({required url, headers, body}) => sha256
            .convert(utf8.encode(jsonEncode([scope, url.toString()])))
            .toString(),
      ).toExtra(),
    );
    super.onRequest(options, handler);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (response.requestOptions.extra[_enabledKey] != true) {
      handler.next(response);
      return;
    }
    // Let the library validate freshness, Age, Date and conditional responses.
    // Never cache a challenge page, credential response or an ambiguous Vary.
    final type = response.headers['content-type']?.singleOrNull
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final control =
        response.headers['cache-control']?.join(',').toLowerCase() ?? '';
    final vary = response.headers['vary']?.join(',').toLowerCase();
    // Eligible requests have no explicit headers: Origin is always absent and
    // Accept-Encoding is the same transport default. Other Vary fields are not
    // safe to reuse with this key, which deliberately excludes credentials.
    final stableVary =
        vary == null ||
        vary
            .split(',')
            .every(
              (field) =>
                  const {'origin', 'accept-encoding'}.contains(field.trim()),
            );
    if (response.statusCode == 304 &&
        (!stableVary ||
            response.headers['set-cookie'] != null ||
            RegExp(r'(^|,)\s*(private|no-store)\b').hasMatch(control))) {
      // A changed cache contract must not renew the old entry. noCache removes
      // it before the library handles 304; its empty response remains a failure
      // at the host boundary, allowing an explicit fresh retry.
      response.requestOptions.extra.addAll(
        response.requestOptions
            .getCacheOptions()!
            .copyWith(policy: CachePolicy.noCache)
            .toExtra(),
      );
      super.onResponse(response, handler);
      return;
    }
    if (response.statusCode != 304 &&
        (response.statusCode != 200 ||
            !const {
              'application/javascript',
              'text/javascript',
              'application/x-javascript',
            }.contains(type) ||
            // Anonymous responses with explicit freshness are cacheable even
            // without `public` (RFC 9111 3). Never relax credential/Vary gates.
            RegExp(r'(^|,)\s*(private|no-store)\b').hasMatch(control) ||
            !RegExp(r'(^|,)\s*max-age\s*=\s*\d+').hasMatch(control) ||
            response.headers['set-cookie'] != null ||
            !stableVary)) {
      handler.next(response);
      return;
    }
    super.onResponse(response, handler);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    // No stale fallback for failed or cancelled requests.
    handler.next(err);
  }
}
