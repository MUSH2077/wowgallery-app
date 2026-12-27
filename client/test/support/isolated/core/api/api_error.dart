import 'package:dio/dio.dart';

String friendlyError(Object error) {
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return '连接服务端超时，请确认地址、端口 8818 和局域网网络。';
      case DioExceptionType.badResponse:
        final statusCode = error.response?.statusCode;
        final detail = _detailFromResponse(error.response?.data);
        if (statusCode == 401) {
          return '登录已失效，请重新登录。';
        }
        if (statusCode == 403) {
          return '当前账号没有执行此操作的权限。';
        }
        if (statusCode == 404) {
          return '服务端没有找到请求的资源。';
        }
        return detail == null ? '服务端返回错误：$statusCode。' : '服务端返回错误：$detail';
      case DioExceptionType.cancel:
        return '请求已取消。';
      case DioExceptionType.connectionError:
        return '无法连接服务端，请确认地址是否为 http://<LAN-IP>:8818。';
      case DioExceptionType.badCertificate:
        return '服务端证书无法通过校验。';
      case DioExceptionType.unknown:
        return '请求失败，请检查服务端状态后重试。';
    }
  }
  final text = error.toString().trim();
  return text.isEmpty ? '操作失败，请稍后重试。' : text;
}

String? _detailFromResponse(Object? data) {
  if (data is Map<String, dynamic>) {
    final detail = data['detail'] ?? data['message'] ?? data['error'];
    if (detail is String && detail.trim().isNotEmpty) {
      return detail.trim();
    }
  }
  if (data is String && data.trim().isNotEmpty) {
    return data.trim();
  }
  return null;
}
