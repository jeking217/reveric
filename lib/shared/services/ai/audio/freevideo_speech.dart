// 职责: 把 FreeVideo 本机语音接入制片音频流程：上传参考音、提交 speech 任务、轮询并取件。
// 关联文件:
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/services/ai/freevideo_agent_client.dart
//   lib/shared/models/audio/freevideo.dart
//   lib/shared/providers/production_audio.dart
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../../../models/ai_provider.dart';
import '../../../models/audio/exception.dart';
import '../../../models/audio/freevideo.dart';
import '../../../models/audio/request.dart';
import '../freevideo_agent_client.dart';
import 'client.dart';

/// FreeVideo 语音客户端。
///
/// 本机引擎是异步任务：`POST /jobs` 收单、`GET /jobs/{id}` 出结果、结果是 Agent 前缀下的
/// 带令牌地址。因此这里不走基类的同步 `encode/executeRequest`，而是复用
/// [FreeVideoAgentClient] 的 origin 白名单、提交快照与幂等键。
class FreeVideoSpeechClient extends AudioClient {
  FreeVideoSpeechClient({
    required this.provider,
    required http.Client client,
    required String apiKey,
  }) : super(
         client,
         apiKey,
         providerType: 'freevideo',
         timeout: const Duration(seconds: 60),
       );

  final AiProvider provider;

  FreeVideoAgentClient get agent => FreeVideoAgentClient(
    httpClient: client,
    endpoint: Uri.parse(provider.effectiveBaseUrl),
    token: apiKey,
  );

  @override
  Uri get requestUrl =>
      Uri.parse('${provider.effectiveBaseUrl}/freevideo/agent/v1/jobs');

  @override
  AudioRequestDefaults get unlistedModelDefaults =>
      const AudioRequestDefaults(responseFormat: ConfigValue('wav'));

  @override
  Map<String, String> get headers => agent.headers;

  @override
  bool isSuccessfulStatus(int status) => status >= 200 && status < 300;

  @override
  Map<String, dynamic> encode(
    AudioRequest request, {
    List<Uint8List> references = const [],
  }) => throw const AudioException('invalid_config');

  @override
  AudioGenerationResult decodeResult(Map<String, dynamic> json) =>
      throw const AudioException('invalid_result');

  @override
  Future<AudioGenerationResult> generate(
    AudioRequest request, {
    List<Uint8List> references = const [],
    Future<void>? abortTrigger,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const AudioException('invalid_config');
    }
    final resolved = resolveAudioRequest(providerType, request);
    final parameters = resolved.parameters;
    if (parameters.responseFormat != 'wav' ||
        parameters.sampleRate != null ||
        parameters.bitrate != null) {
      throw const AudioException('invalid_config');
    }
    final text = resolved.prompt.trim();
    if (text.isEmpty) {
      throw const AudioException('audio_prompt_length');
    }
    if (text.length > 2000) {
      throw const AudioException('audio_prompt_length');
    }
    final preset = parameters.voice?.trim() ?? '';
    if (references.length > 1 ||
        resolved.references.length != references.length) {
      throw const AudioException('invalid_reference');
    }
    String? file;
    if (references.isNotEmpty) {
      final reference = resolved.references.single;
      final duration = reference.durationMs;
      // 引擎只取前 29 秒，且至少 1 秒才够做音色参考。
      if (duration == null || duration < 1000 || duration > 29000) {
        throw const AudioException('audio_reference_duration');
      }
      if (references.single.length != reference.bytes) {
        throw const AudioException('audio_reference_size');
      }
      file = await agent.uploadBytes(
        references.single,
        filename: 'reference.${_extension(reference.mimeType)}',
      );
    }
    if (file == null && preset.isEmpty) {
      throw const AudioException('audio_voice_required');
    }
    final instruction = parameters.instructions?.trim() ?? '';
    final spec = <String, dynamic>{
      'kind': 'speech',
      'text': text,
      'language': _language(text),
      if (parameters.seconds != null) 'seconds': parameters.seconds,
      if (file == null)
        'voice': {'preset': preset}
      else
        'voice': {
          'reference': {'file': file},
        },
      if (instruction.isNotEmpty) 'instruction': instruction,
      'backend': ?freeVideoSpeechBackend(resolved.modelId),
    };
    final submitted = await agent.submit(spec, const Uuid().v4());
    return AudioGenerationResult.pending(submitted.remoteTaskId);
  }

  /// 轮询一次。就绪即返回带令牌的取件地址，交给下载步骤。
  Future<AudioGenerationResult> query(String id) async {
    final job = await agent.get('/jobs/${Uri.encodeComponent(id)}');
    switch (job['status']) {
      case 'waiting' || 'queued' || 'running' || 'cancelling':
        return AudioGenerationResult.pending(id);
      case 'cancelled':
        throw const AudioException('cancelled');
      case 'failed' || 'interrupted':
        // 引擎的 error 对象可能只有 code 没有 message，原文仍留在 detail 里，
        // 否则日志只有 `rejected`，无法判断是后端缺失还是显存不足。
        final error = job['error'];
        throw AudioException(
          'rejected',
          statusCode: null,
          providerMessage: error is Map ? _message(error) : null,
          detail: error?.toString(),
        );
      case 'succeeded':
        final result = job['result'];
        final audio = result is Map ? result['audio'] : null;
        final url = audio is Map ? audio['url'] : null;
        if (url is! String || !url.startsWith('/freevideo/agent/v1/media/')) {
          throw const AudioException('invalid_result');
        }
        final uri = Uri.parse('${provider.effectiveBaseUrl}$url');
        return AudioGenerationResult(
          Uint8List(0),
          url: uri,
          providerTaskId: id,
          mimeType: 'audio/wav',
        );
      default:
        throw const AudioException('unavailable');
    }
  }

  static String? _message(Map<dynamic, dynamic> error) {
    final message = error['message'];
    return message is String && message.trim().isNotEmpty
        ? message.trim()
        : null;
  }

  /// 中英判定交给引擎也可以，这里按文字本身给一个明确语种，避免 `auto` 在混合台词上抖动。
  static String _language(String text) {
    final han = RegExp(r'[\u3400-\u9fff]').hasMatch(text);
    final latin = RegExp(r'[A-Za-z]').hasMatch(text);
    if (han && !latin) {
      return 'zh';
    }
    if (latin && !han) {
      return 'en';
    }
    return 'auto';
  }

  static String _extension(String mimeType) =>
      switch (mimeType.split(';').first.trim().toLowerCase()) {
        'audio/mp4' || 'audio/x-m4a' => 'm4a',
        'audio/mpeg' || 'audio/mp3' => 'mp3',
        'audio/flac' || 'audio/x-flac' => 'flac',
        'audio/ogg' => 'ogg',
        'audio/aac' => 'aac',
        _ => 'wav',
      };
}

/// 取回 FreeVideo 语音产物。
///
/// 通用下载器只接受 https 且不带凭证；本机引擎是 `http://127.0.0.1:端口` 且结果地址需要
/// Agent 令牌，所以这里单独实现：只接受与配置同源的 Agent 媒体地址、不跟随重定向、限 32 MB。
Future<Uint8List> downloadFreeVideoSpeech(
  Uri url, {
  required AiProvider provider,
  Future<void>? abortTrigger,
}) async {
  final base = Uri.parse(provider.effectiveBaseUrl);
  const prefix = '/freevideo/agent/v1/media/';
  if (!{'http', 'https'}.contains(base.scheme) ||
      url.origin != base.origin ||
      !url.path.startsWith(prefix) ||
      !url.path.endsWith('/file') ||
      url.hasQuery ||
      url.hasFragment ||
      url.userInfo.isNotEmpty ||
      url.pathSegments.any((part) => part == '..' || part == '.')) {
    throw const AudioException('audio_output_unavailable');
  }
  final client = provider.createProxyClient() ?? http.Client();
  final abort = Completer<void>();
  if (abortTrigger != null) {
    unawaited(
      abortTrigger.then((_) {
        if (!abort.isCompleted) {
          abort.complete();
        }
      }),
    );
  }
  try {
    final request = http.AbortableRequest(
      'GET',
      url,
      abortTrigger: abort.future,
    )..followRedirects = false;
    request.headers['Authorization'] = 'Bearer ${provider.effectiveApiKey}';
    request.headers['X-FreeVideo-Client'] = 'reveric';
    final response = await client.send(request);
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw AudioException(
        'audio_output_unavailable',
        statusCode: response.statusCode,
      );
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > 32 * 1024 * 1024) {
        throw const AudioException('audio_output_unavailable');
      }
    }
    final data = bytes.takeBytes();
    if (data.isEmpty) {
      throw const AudioException('audio_output_unavailable');
    }
    return data;
  } on SocketException catch (error) {
    throw AudioException('unavailable', detail: error.message);
  } finally {
    client.close();
  }
}
