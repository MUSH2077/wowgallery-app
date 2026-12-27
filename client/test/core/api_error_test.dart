import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/isolated/core/api/api_error.dart';

void main() {
  test('turns Dio timeout into readable Chinese copy', () {
    final error = DioException(
      requestOptions: RequestOptions(path: '/api/v1/system/health'),
      type: DioExceptionType.connectionTimeout,
    );

    expect(friendlyError(error), contains('连接服务端超时'));
    expect(friendlyError(error), contains('8818'));
  });

  test('uses server detail when available', () {
    final error = DioException(
      requestOptions: RequestOptions(path: '/api/v1/works'),
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: RequestOptions(path: '/api/v1/works'),
        statusCode: 400,
        data: {'detail': 'bad query'},
      ),
    );

    expect(friendlyError(error), '服务端返回错误：bad query');
  });
}
