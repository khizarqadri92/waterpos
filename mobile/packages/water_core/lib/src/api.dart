import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A problem the server reported, in words a person can read.
class ApiException implements Exception {
  ApiException(this.message, {this.status = 0});
  final String message;
  final int status;

  bool get signedOut => status == 401;

  @override
  String toString() => message;
}

/// Talks to the shop's Water POS server: https://<address>/api/v1/...
class ApiClient {
  ApiClient({required this.baseUrl, this.token});

  /// e.g. https://13-202-16-230.sslip.io  or  http://localhost:8090
  String baseUrl;
  String? token;

  static const _timeout = Duration(seconds: 25);

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final full = path.startsWith('/api/') || path.startsWith('/download') ? '$base$path' : '$base/api/v1$path';
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null) q[k] = '$v';
    });
    return Uri.parse(full).replace(queryParameters: q.isEmpty ? null : q);
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send(() => http.get(_uri(path, query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => http.post(_uri(path), headers: _headers, body: body == null ? null : jsonEncode(body)));

  /// A POST that must be saved only once even if it is sent twice (weak signal): same [key] = same request.
  Future<dynamic> postOnce(String path, Object? body, String key) => _send(() => http.post(_uri(path),
      headers: {..._headers, 'Idempotency-Key': key}, body: body == null ? null : jsonEncode(body)));

  Future<dynamic> put(String path, [Object? body]) =>
      _send(() => http.put(_uri(path), headers: _headers, body: body == null ? null : jsonEncode(body)));

  Future<dynamic> delete(String path) => _send(() => http.delete(_uri(path), headers: _headers));

  /// An idempotency key: the same request sent twice (weak signal) is saved once.
  static String newKey() {
    final r = DateTime.now().microsecondsSinceEpoch.toRadixString(16).padLeft(16, '0');
    final x = (r + r).substring(0, 32);
    return '${x.substring(0, 8)}-${x.substring(8, 12)}-4${x.substring(13, 16)}-a${x.substring(17, 20)}-${x.substring(20, 32)}';
  }

  Future<dynamic> _send(Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(_timeout);
    } on SocketException {
      throw ApiException("Can't reach the shop's system. Check the internet and the shop address.");
    } on TimeoutException {
      throw ApiException('The shop\'s system is taking too long. Try again.');
    } on http.ClientException {
      throw ApiException("Can't reach the shop's system. Check the internet and the shop address.");
    } on HandshakeException {
      throw ApiException('Secure connection failed. Check the shop address (https).');
    }
    if (res.statusCode == 204 || res.body.isEmpty) return null;
    dynamic data;
    try {
      data = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      data = null;
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return data;
    String message = 'Something went wrong (${res.statusCode})';
    if (data is Map) {
      final err = data['error'];
      if (err is Map && err['message'] != null) {
        message = '${err['message']}';
      } else if (data['detail'] is String) {
        message = data['detail'] as String;
      } else if (data['detail'] is List && (data['detail'] as List).isNotEmpty) {
        final d = (data['detail'] as List).first;
        message = d is Map && d['msg'] != null ? '${d['msg']}' : message;
      }
    }
    if (res.statusCode == 404 && message.toLowerCase() == 'not found') {
      message = 'The shop\'s system needs an update for this. Please tell the shop.';
    }
    throw ApiException(message, status: res.statusCode);
  }
}
