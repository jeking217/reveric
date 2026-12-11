// 职责: 封装 FreeVideo Agent API 的鉴权与同源请求。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../models/generation/provider_result.dart';

class FreeVideoAgentClient {
  FreeVideoAgentClient({
    required this.httpClient,
    required Uri endpoint,
    required String token,
  }) : _origin = _validatedOrigin(endpoint),
       _token = token.trim() {
    if (_token.isEmpty) {
      throw const FormatException('FreeVideo Agent token is required');
    }
  }

  static const _prefix = '/freevideo/agent/v1';
  static const _timeout = Duration(seconds: 30);

  final http.Client httpClient;
  final Uri _origin;
  final String _token;

  static Uri _validatedOrigin(Uri endpoint) {
    final loopback = {
      'localhost',
      '127.0.0.1',
      '::1',
    }.contains(endpoint.host.toLowerCase());
    final path = endpoint.path.replaceFirst(RegExp(r'/+$'), '');
    if (endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasFragment ||
        !{'', _prefix}.contains(path) ||
        !(endpoint.scheme == 'https' ||
            (endpoint.scheme == 'http' && loopback))) {
      throw const FormatException('Invalid FreeVideo Agent endpoint');
    }
    return Uri.parse(endpoint.origin);
  }

  Future<Map<String, dynamic>> get(String path) =>
      _json(http.Request('GET', _uri(path)));

  Future<List<String>> discoverModels({required bool video}) async {
    final capabilities = await get('');
    final kinds = capabilities['kinds'];
    if (kinds is! Map<String, dynamic>) {
      throw const FormatException('Missing FreeVideo job kinds');
    }
    if (video) {
      return capabilities['ready'] == true && kinds.containsKey('generate')
          ? ['freevideo-video']
          : [];
    }
    if (!kinds.containsKey('image')) {
      return [];
    }
    final status = await _json(
      http.Request('GET', _origin.replace(path: '/freevideo/image-gen')),
    );
    final models = status['models'];
    if (models is! List) {
      throw const FormatException('Missing FreeVideo image model status');
    }
    const supported = {'minimax-h3-image', 'qwen-image-2.1-turbo'};
    return [
      for (final model in models)
        if (model is Map<String, dynamic> &&
            model['ready'] == true &&
            model['available'] == true &&
            supported.contains(model['id']))
          model['id'] as String,
    ];
  }

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body, {
    String? idempotencyKey,
  }) {
    final request = http.Request('POST', _uri(path))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    if (idempotencyKey != null) {
      request.headers['Idempotency-Key'] = idempotencyKey;
    }
    return _json(request);
  }

  Future<String> upload(File file) async {
    final request = http.MultipartRequest('POST', _uri('/media'))
      ..files.add(await http.MultipartFile.fromPath('file', file.path));
    final response = await _json(request, timeout: const Duration(minutes: 10));
    final value = response['file'];
    if (value is! String || value.isEmpty) {
      throw const FormatException('Missing FreeVideo media ID');
    }
    return value;
  }

  String get _installation =>
      sha256.convert(utf8.encode('${_origin.origin}\n$_token')).toString();

  Future<ProviderSubmitted> submit(
    Map<String, dynamic> spec,
    String key, {
    Future<void> Function(Map<String, dynamic>)? beforeSubmit,
  }) async {
    await post('/plan', spec);
    final snapshot = <String, dynamic>{
      'freeVideoSubmission': true,
      'installation': _installation,
      'key': key,
      'spec': jsonEncode(spec),
    };
    await beforeSubmit?.call(snapshot);
    return replay(snapshot, expectedKey: key);
  }

  Future<ProviderSubmitted> replay(
    Map<String, dynamic> snapshot, {
    required String expectedKey,
  }) async {
    final serialized = snapshot['spec'];
    if (snapshot['freeVideoSubmission'] != true ||
        snapshot['installation'] != _installation ||
        snapshot['key'] != expectedKey ||
        serialized is! String) {
      throw const FormatException(
        'FreeVideo submission snapshot does not match',
      );
    }
    final spec = jsonDecode(serialized);
    if (spec is! Map<String, dynamic>) {
      throw const FormatException('Invalid FreeVideo submission snapshot');
    }
    final Map<String, dynamic> reply;
    try {
      reply = await post('/jobs', spec, idempotencyKey: expectedKey);
    } on TimeoutException {
      return _receipt(await post('/jobs', spec, idempotencyKey: expectedKey));
    } on http.ClientException {
      return _receipt(await post('/jobs', spec, idempotencyKey: expectedKey));
    }
    return _receipt(reply);
  }

  ProviderSubmitted _receipt(Map<String, dynamic> reply) {
    final job = reply['job'];
    if (job is! Map<String, dynamic> || job['id'] is! String) {
      throw const FormatException('Missing FreeVideo job ID');
    }
    return ProviderSubmitted(
      job['id'] as String,
      state: {
        'origin': _origin.toString(),
        'queryUrl': _uri(
          '/jobs/${Uri.encodeComponent(job['id'] as String)}',
        ).toString(),
      },
    );
  }

  Map<String, String> get headers => {
    'Authorization': 'Bearer $_token',
    'X-FreeVideo-Client': 'reveric',
  };

  Future<void> cancel(ProviderQueryInput input) async {
    if (input.state?['origin'] != _origin.toString()) {
      throw const FormatException('FreeVideo endpoint changed');
    }
    await post('/jobs/${Uri.encodeComponent(input.remoteTaskId)}/cancel', {});
  }

  Future<ProviderQueryResult> query(
    ProviderQueryInput input, {
    required bool video,
  }) async {
    if (input.state?['origin'] != _origin.toString()) {
      return const ProviderFailed(
        ProviderFailure(
          code: 'configuration_required',
          message: 'FreeVideo endpoint changed',
        ),
      );
    }
    final job = await get('/jobs/${Uri.encodeComponent(input.remoteTaskId)}');
    switch (job['status']) {
      case 'waiting':
      case 'queued':
        return ProviderPending(queued: true, state: input.state);
      case 'running':
      case 'cancelling':
        return ProviderPending(state: input.state);
      case 'cancelled':
        return const ProviderStopped(cancelled: true);
      case 'failed':
      case 'interrupted':
        return const ProviderFailed(
          ProviderFailure(
            code: 'upstream_failed',
            message: 'FreeVideo job failed',
          ),
        );
      case 'succeeded':
        final result = job['result'];
        final media = video && result is Map ? result['video'] : result;
        final url = media is Map ? media['url'] : null;
        final prefix = video ? '$_prefix/library/' : '$_prefix/media/';
        if (url is! String ||
            !url.startsWith(prefix) ||
            !url.endsWith('/file')) {
          throw const FormatException('Unexpected FreeVideo result address');
        }
        final uri = _origin.resolve(url);
        if (uri.origin != _origin.origin ||
            !uri.path.startsWith(prefix) ||
            uri.hasQuery ||
            uri.hasFragment ||
            uri.pathSegments.any((part) => part == '..' || part == '.')) {
          throw const FormatException('Invalid FreeVideo result address');
        }
        return ProviderSucceeded([
          ProviderUrlOutput(uri.toString(), headers: headers),
        ]);
      default:
        return const ProviderUnknown('Unknown FreeVideo job status');
    }
  }

  Uri _uri(String path) => _origin.replace(path: '$_prefix$path');

  Future<Map<String, dynamic>> _json(
    http.BaseRequest request, {
    Duration timeout = _timeout,
  }) async {
    request.followRedirects = false;
    request.headers['Authorization'] = 'Bearer $_token';
    request.headers['X-FreeVideo-Client'] = 'reveric';
    final response = await http.Response.fromStream(
      await httpClient.send(request).timeout(timeout),
    ).timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw FreeVideoAgentException(response.statusCode);
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid FreeVideo Agent response');
    }
    return json;
  }
}

class FreeVideoAgentException implements Exception {
  const FreeVideoAgentException(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'FreeVideo Agent HTTP $statusCode';
}
