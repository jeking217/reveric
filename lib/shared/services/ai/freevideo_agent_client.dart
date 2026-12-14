// 职责: 封装 FreeVideo Agent API 的鉴权与同源请求。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../models/audio/freevideo.dart';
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

  /// /schema 读不到时的兜底：方案确认过的两个 Agent 图片模型。
  /// 正常路径按契约枚举发现，FreeVideo 开放新模型后这里不用改。
  static const _fallbackImageModels = {
    'minimax-h3-image',
    'qwen-image-2.1-turbo',
  };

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

  /// 语音模型发现：只有引擎的语音包就绪时才给型号，未就绪返回空，
  /// 由设置页提示安装语音包，而不是伪造一个可用状态。
  Future<List<String>> discoverSpeechModels() async {
    final capabilities = await get('');
    final kinds = capabilities['kinds'];
    if (kinds is! Map || !kinds.containsKey('speech')) {
      // 旧版引擎：没有 speech 契约，型号列表为空，界面提示升级 FreeVideo。
      return const [];
    }
    final speech = capabilities['speech'];
    if (speech is! Map<String, dynamic> || speech['ready'] != true) {
      return const [];
    }
    final backends = {
      for (final row in (speech['backends'] as List? ?? const []))
        if (row is Map && row['name'] is String) row['name'] as String,
    };
    return [
      if (backends.contains('cosyvoice3')) ...const [
        freeVideoSpeechAutoModel,
        freeVideoSpeechCosyModel,
      ],
      if (backends.contains('index-tts-2.5')) freeVideoSpeechIndexModel,
    ];
  }

  /// 本机语音包实际带的预设音色 id。目录里登记的是「可能的音色」，只有引擎
  /// 的 `speech.presets` 才说明某条音色真的在这台机器上；读不到时返回空，
  /// 由调用方决定退回静态清单还是一律不可用。
  Future<List<String>> discoverSpeechPresets() async {
    final capabilities = await get('');
    final speech = capabilities['speech'];
    if (speech is! Map || speech['ready'] != true) {
      return const [];
    }
    final rows = speech['presets'];
    if (rows is! List) {
      return const [];
    }
    return [
      for (final row in rows)
        if (row is Map && row['id'] is String) row['id'] as String,
    ];
  }

  /// 配乐模型发现：只有引擎能跑（CUDA/ROCm）且配乐包已下载时才给型号。
  ///
  /// 未下载时留空，由设置页引导下载模型包；Mac（MPS）上引擎自报
  /// `available=false`，这里同样不给型号，避免选项点下去才失败。
  Future<List<String>> discoverMusicModels() async {
    final status = await musicStatus();
    return status.available && status.ready ? const [freeVideoMusicModel] : const [];
  }

  /// 配乐能力探测：`GET /freevideo/editor/music`（无 id 时给全局状态）。
  ///
  /// 剪辑页路由不在 Agent 前缀下，也不接受 Agent 令牌，因此这里不带鉴权头，
  /// 与图片状态页 `_imageModelRows` 的处理一致。
  Future<FreeVideoMusicStatus> musicStatus() async {
    final Map<String, dynamic> json;
    try {
      json = await _json(
        http.Request('GET', _origin.replace(path: _musicPath)),
        authenticated: false,
      );
    } on FreeVideoAgentException {
      // 旧版引擎没有这条路由：按「不支持配乐」处理，不冒充可用。
      return const FreeVideoMusicStatus(available: false, ready: false);
    }
    return FreeVideoMusicStatus(
      available: json['available'] == true,
      ready: json['ready'] == true,
      pace: (json['pace'] as num?)?.toDouble(),
    );
  }

  /// 提交一段配乐，返回引擎的任务 id（形如 `m-<32 位十六进制>`）。
  Future<String> submitMusic(Map<String, dynamic> body) async {
    final json = await _json(
      http.Request('POST', _origin.replace(path: _musicPath))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body),
      authenticated: false,
    );
    return _musicJobId(json);
  }

  /// 查询一次配乐任务。
  Future<Map<String, dynamic>> musicJob(String id) async {
    final json = await _json(
      http.Request(
        'GET',
        _origin.replace(path: _musicPath, queryParameters: {'id': id}),
      ),
      authenticated: false,
    );
    final job = json['job'];
    if (job is! Map<String, dynamic> || job['id'] != id) {
      throw const FormatException('Missing FreeVideo music job');
    }
    return job;
  }

  Future<void> cancelMusic(String id) async {
    await _json(
      http.Request('POST', _origin.replace(path: '$_musicPath/cancel'))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({'id': id}),
      authenticated: false,
    );
  }

  /// 配乐模型包状态。约 20 GB，**不做自动下载**：由用户点「下载模型包」手动触发，
  /// 下载中再按 1 秒轮询这个接口读进度。
  Future<FreeVideoMusicPack> musicPack() async {
    final json = await _json(
      http.Request('GET', _origin.replace(path: _musicPackPath)),
      authenticated: false,
    );
    return FreeVideoMusicPack.fromJson(json);
  }

  /// 手动开始下载配乐模型包。
  ///
  /// 409 表示这台机器不支持配乐（Apple 芯片），507 表示磁盘不够；
  /// 两种情况都由调用方翻译成界面文案，不要当成网络故障重试。
  Future<FreeVideoMusicPack> installMusicPack() => _musicPackAction('install');

  /// 中止下载；已下载的分片保留，再次安装会续传。
  Future<FreeVideoMusicPack> cancelMusicPack() => _musicPackAction('cancel');

  Future<FreeVideoMusicPack> _musicPackAction(String action) async {
    final json = await _json(
      http.Request('POST', _origin.replace(path: _musicPackPath))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({'action': action}),
      authenticated: false,
    );
    return FreeVideoMusicPack.fromJson(json);
  }

  /// 配乐任务 id 的前缀由引擎固定（`'m-' + secrets.token_hex(16)`），
  /// 恢复任务时据此区分语音与配乐两条轮询通道。
  static const musicJobPrefix = 'm-';
  static const _musicPath = '/freevideo/editor/music';
  static const _musicPackPath = '/freevideo/editor/music-pack';

  static String _musicJobId(Map<String, dynamic> json) {
    final job = json['job'];
    final id = job is Map ? job['id'] : null;
    if (id is! String || !id.startsWith(musicJobPrefix)) {
      throw const FormatException('Missing FreeVideo music job ID');
    }
    return id;
  }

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
    return (await discoverImageModels()).models;
  }

  /// 图片模型发现：本机就绪的模型与 Agent 契约的交集。
  ///
  /// 引擎状态会列出本机安装的全部图片模型（当前为 MiniMax H3 Image、
  /// Qwen-Image 2.1 与 MOSS-Image），但 Agent 只接受 /schema 里 image.model
  /// 枚举给出的 ID（freevideo_engine/agent/schema.py 的 image()）。
  /// 契约之外的模型提交会被 Agent 以 invalid_request 拒绝，
  /// 因此单列为 [FreeVideoImageModelDiscovery.blocked] 交界面说明：
  /// 既不混进可选项，也不静默丢弃。
  Future<FreeVideoImageModelDiscovery> discoverImageModels() async {
    final rows = await _imageModelRows();
    final allowed = await _contractImageModels();
    final models = <String>[];
    final blocked = <String>[];
    for (final row in rows) {
      final id = row['id'] as String;
      if (allowed.contains(id)) {
        models.add(id);
      } else {
        blocked.add(_imageModelLabel(row));
      }
    }
    return FreeVideoImageModelDiscovery(models: models, blocked: blocked);
  }

  static String _imageModelLabel(Map<String, dynamic> row) {
    final label = row['label'];
    return label is String && label.trim().isNotEmpty
        ? label.trim()
        : row['id'] as String;
  }

  /// 已安装并加载完成的图片模型行。
  ///
  /// 图片包状态由引擎的只读页面路由 /freevideo/image-gen 提供
  /// （freevideo_engine/image_gen/service.py 的 info）。该路由不在 Agent
  /// 鉴权范围内，所以请求不带令牌：Agent 令牌只发往 /freevideo/agent/v1
  /// 前缀下的接口。
  Future<List<Map<String, dynamic>>> _imageModelRows() async {
    final Map<String, dynamic> status;
    try {
      status = await _json(
        http.Request('GET', _origin.replace(path: '/freevideo/image-gen')),
        authenticated: false,
      );
    } on FreeVideoAgentException catch (error) {
      // 401/403 仍需提示令牌问题；其余状态表示图片包未安装、不可读，
      // 或该只读路由在当前构建中不存在：都按「没有可用图片模型」处理，
      // 由界面提示安装模型或重新检测。
      if (error.statusCode == 401 || error.statusCode == 403) {
        rethrow;
      }
      return const [];
    }
    final models = status['models'];
    if (models is! List) {
      throw const FormatException('Missing FreeVideo image model status');
    }
    return [
      for (final model in models)
        if (model is Map<String, dynamic> &&
            model['id'] is String &&
            model['ready'] == true &&
            model['available'] == true)
          model,
    ];
  }

  /// Agent 契约允许的图片模型 ID：/schema 的 job.$defs.image.properties.model.enum。
  Future<Set<String>> _contractImageModels() async {
    final Map<String, dynamic> schema;
    try {
      schema = await get('/schema');
    } on FreeVideoAgentException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        rethrow;
      }
      return _fallbackImageModels;
    } on FormatException {
      return _fallbackImageModels;
    }
    final job = schema['job'];
    final defs = job is Map<String, dynamic> ? job[r'$defs'] : null;
    final image = defs is Map<String, dynamic> ? defs['image'] : null;
    final properties = image is Map<String, dynamic>
        ? image['properties']
        : null;
    final model = properties is Map<String, dynamic>
        ? properties['model']
        : null;
    final values = model is Map<String, dynamic> ? model['enum'] : null;
    final ids = <String>{
      if (values is List)
        for (final value in values)
          if (value is String && value.trim().isNotEmpty) value.trim(),
    };
    return ids.isEmpty ? _fallbackImageModels : ids;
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

  /// 同一上传路由的内存版本：参考音来自素材库，不必先落临时文件。
  Future<String> uploadBytes(
    Uint8List bytes, {
    String filename = 'upload.bin',
  }) async {
    final request = http.MultipartRequest('POST', _uri('/media'))
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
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
    // 页面只读路由不接受 Agent 令牌，令牌只发往 Agent 前缀下的接口。
    bool authenticated = true,
  }) async {
    request.followRedirects = false;
    if (authenticated) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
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

/// 图片模型发现结果。
class FreeVideoImageModelDiscovery {
  const FreeVideoImageModelDiscovery({
    required this.models,
    required this.blocked,
  });

  /// Agent 契约允许指定、且本机已就绪的模型 ID，可直接写入模型列表。
  final List<String> models;

  /// 本机已就绪、但 Agent 契约不允许指定的模型展示名。
  /// 这些模型只能在 FreeVideo 页面生成，配置页据此说明原因。
  final List<String> blocked;
}

/// 配乐引擎状态：能否跑（CUDA/ROCm）、配乐模型包是否已下载、以及
/// 「每秒音乐要几秒算力」的实测节奏（首个任务完成前为 null）。
class FreeVideoMusicStatus {
  const FreeVideoMusicStatus({
    required this.available,
    required this.ready,
    this.pace,
  });

  final bool available;
  final bool ready;
  final double? pace;
}

/// 配乐模型包的下载状态。
///
/// 引擎的字段：`ready` 已就绪、`running` 正在下载、`fraction` 0–1 进度、
/// `bytes` **剩余**待下载字节数、`disk_ok` 磁盘是否够用、`reason` 失败原因
/// （`disk_space` / `music_download_failed` / `failed`）。
class FreeVideoMusicPack {
  const FreeVideoMusicPack({
    required this.ready,
    this.running = false,
    this.fraction = 0,
    this.bytes = 0,
    this.diskOk = true,
    this.reason,
  });

  factory FreeVideoMusicPack.fromJson(Map<String, dynamic> json) {
    final fraction = (json['fraction'] as num?)?.toDouble() ?? 0;
    final bytes = (json['bytes'] as num?)?.toInt() ?? 0;
    return FreeVideoMusicPack(
      ready: json['ready'] == true,
      running: json['running'] == true,
      fraction: fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0,
      bytes: bytes < 0 ? 0 : bytes,
      diskOk: json['disk_ok'] != false,
      reason: json['reason'] is String ? json['reason'] as String : null,
    );
  }

  final bool ready;
  final bool running;
  final double fraction;

  /// 还剩多少字节没下完（引擎给的是 remaining，不是总大小）。
  final int bytes;
  final bool diskOk;
  final String? reason;
}
