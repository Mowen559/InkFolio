import 'package:deepcloud_mobile/core/network/friendly_network_error.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('translates Dio receiveTimeout and raw English timeout message to Chinese', () {
    final req = RequestOptions(path: '/api/v1/test');
    final err = DioException(
      requestOptions: req,
      type: DioExceptionType.receiveTimeout,
      message: 'The request took longer than 0:00:12.000000 to receive data. It was aborted.',
    );
    expect(FriendlyNetworkError.format(err), '网络连接超时，请稍后重试');

    const raw =
        'Exception: The request took longer than 0:00:12.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:00:12.000000 or improve the response time of the server.';
    expect(FriendlyNetworkError.formatText(raw), '网络连接超时，请稍后重试');
  });

  test('translates connectionError and keeps backend message', () {
    final req = RequestOptions(path: '/api/v1/test');
    final offline = DioException(
      requestOptions: req,
      type: DioExceptionType.connectionError,
    );
    expect(FriendlyNetworkError.format(offline), '无法连接服务器，请检查网络');

    final biz = DioException(
      requestOptions: req,
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: req,
        statusCode: 400,
        data: {'message': '用户名已存在'},
      ),
    );
    expect(FriendlyNetworkError.format(biz), '用户名已存在');
  });
}
