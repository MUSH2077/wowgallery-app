// This bridge deliberately implements only the HTTP surface used by plugins.
// Network clients, credentials and cancellation stay in the host process.
enum DioExceptionType {
  connectionTimeout, sendTimeout, receiveTimeout, transformTimeout,
  connectionError, badCertificate, cancel, badResponse, unknown
}
class BaseOptions {
  BaseOptions({required this.baseUrl, this.headers = const {},
    Duration? connectTimeout, Duration? receiveTimeout, this.contentType});
  final String baseUrl;
  final Map<String, dynamic> headers;
  final String? contentType;
}
class Options {
  Options({this.headers = const {}, this.contentType});
  final Map<String, dynamic> headers;
  final String? contentType;
}
class Headers { static const formUrlEncodedContentType = 'application/x-www-form-urlencoded'; }
class Response<T> {
  Response(this.data, this.statusCode);
  final T? data;
  final int? statusCode;
}
class DioException implements Exception {
  DioException(this.response, {this.type = DioExceptionType.badResponse});
  final Response<dynamic>? response;
  final DioExceptionType type;
  String? get message => 'HTTP request failed';
}
class Dio {
  Dio(this.options);
  final BaseOptions options;
  Future<Response<T>> get<T>(String path, {Map<String, dynamic>? queryParameters,
    Options? options}) async => await _request<T>('GET', path, queryParameters, null, options);
  Future<Response<T>> getUri<T>(Uri uri, {Options? options}) =>
    _request<T>('GET', uri.toString(), null, null, options);
  Future<Response<T>> post<T>(String path, {Map<String, dynamic>? queryParameters,
    dynamic data, Options? options}) => _request<T>('POST', path, queryParameters, data, options);
  Future<Response<T>> delete<T>(String path, {dynamic data, Options? options}) =>
    _request<T>('DELETE', path, null, data, options);
  Future<Response<T>> _request<T>(String method, String path,
    Map<String, dynamic>? query, dynamic data, Options? requestOptions) async {
    final response = await hostCall('http', {
      'method': method, 'url': Uri.parse(options.baseUrl).resolve(path).toString(),
      'query': query ?? {}, 'data': data,
      'headers': {...options.headers, ...?requestOptions?.headers},
      'contentType': requestOptions?.contentType ?? options.contentType,
    });
    final status = response['status'] as int;
    if (status >= 400) throw DioException(Response<dynamic>(null, status));
    return Response<T>(response['data'] as T?, status);
  }
}
