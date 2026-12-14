// 职责: 把 FreeVideo 本机配乐（ACE-Step 1.5）接入制片音频流程：提交剪辑页的
//       music 任务、轮询状态、取件，把 mp4 容器抽成 wav 并按片段时长裁切淡出。
// 关联文件:
//   lib/shared/models/audio/freevideo.dart
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/services/ai/freevideo_agent_client.dart
//   lib/shared/services/production/media_service.dart
//   lib/shared/providers/production_audio.dart
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../models/ai_provider.dart';
import '../../../models/audio/exception.dart';
import '../../../models/audio/freevideo.dart';
import '../../../models/audio/quiet.dart';
import '../../../models/audio/request.dart';
import '../../../models/production/media.dart';
import '../../production/media_service.dart';
import '../freevideo_agent_client.dart';
import 'client.dart';

/// FreeVideo 配乐客户端。
///
/// 与语音不同，配乐走剪辑页的 `/freevideo/editor/music`：先提交拿到 `m-` 开头的
/// 任务 id，再轮询，成功后按 `result.source` 取件。这条路由不在 Agent 前缀下、
/// 也不收令牌，所以令牌只用于端点白名单与取件地址，不放进请求头。
class FreeVideoMusicClient extends AudioClient {
  FreeVideoMusicClient({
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
      Uri.parse('${provider.effectiveBaseUrl}/freevideo/editor/music');

  @override
  AudioRequestDefaults get unlistedModelDefaults =>
      const AudioRequestDefaults(responseFormat: ConfigValue('wav'));

  /// 页面路由不接受 Agent 令牌，令牌只发往 `/freevideo/agent/v1` 前缀。
  @override
  Map<String, String> get headers => const {};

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
    // 引擎只出器乐：没有音色、参考素材、演绎说明与采样率选项。
    if (parameters.responseFormat != 'wav' ||
        parameters.sampleRate != null ||
        parameters.bitrate != null ||
        parameters.voice?.trim().isNotEmpty == true ||
        parameters.instructions?.trim().isNotEmpty == true ||
        references.isNotEmpty ||
        resolved.references.isNotEmpty) {
      throw const AudioException('invalid_config');
    }
    final text = resolved.prompt.trim();
    if (text.isEmpty) {
      throw const AudioException('audio_prompt_length');
    }
    final seconds = parameters.seconds;
    final frames = freeVideoMusicFrames(seconds);
    // 引擎在 `quiet` 区间把配乐压低 8 dB、两侧各 0.3 秒斜坡。片段几乎全程有人
    // 说话时压低整段只是整体变小，这时不发，交给引擎按自己的基准电平出曲。
    //
    // 覆盖率按片段真实长度算，不按请求长度：不到 10 秒的镜头会被引擎补到 10 秒，
    // 用 240 帧当分母会把「整段都在说话」稀释成三成，反而白压一遍。
    final visibleFrames = math
        .max(1, (seconds! * musicQuietFps).round())
        .clamp(1, frames);
    final quiet = musicQuietSpans(parameters.quiet, frames: frames);
    final body = <String, dynamic>{'frames': frames, 'text': text};
    if (musicQuietWorthSending(quiet, frames: visibleFrames)) {
      body['quiet'] = [for (final span in quiet) span.toJson()];
    }
    // 模型包没下完时引擎仍会接单，排到队里再失败，白白占一轮算力；
    // 这里先挡一次，把「去设置页下模型包」当成配置问题报出去。
    final FreeVideoMusicPack pack;
    try {
      pack = await agent.musicPack();
    } on FreeVideoAgentException catch (error) {
      throw AudioException(
        error.statusCode == 404 ? 'invalid_config' : 'unavailable',
        statusCode: error.statusCode,
        detail: 'freevideo music pack HTTP ${error.statusCode}',
      );
    }
    if (!pack.ready) {
      throw const AudioException(
        'invalid_config',
        detail: 'freevideo music model pack not ready',
      );
    }
    final String id;
    try {
      id = await agent.submitMusic(body);
    } on FreeVideoAgentException catch (error) {
      throw AudioException(
        switch (error.statusCode) {
          400 => 'rejected',
          // 409：这台机器跑不了配乐（引擎自报 unsupported，例如 Apple 芯片）。
          409 => 'invalid_config',
          >= 500 => 'unavailable',
          _ => 'audio_submission_unknown',
        },
        statusCode: error.statusCode,
        detail: 'freevideo music submit HTTP ${error.statusCode}',
      );
    }
    return AudioGenerationResult.pending(id);
  }

  /// 轮询一次。就绪时返回带令牌的取件地址，交给抽轨下载。
  Future<AudioGenerationResult> query(String id) async {
    final Map<String, dynamic> job;
    try {
      job = await agent.musicJob(id);
    } on FreeVideoAgentException catch (error) {
      throw AudioException(
        error.statusCode == 404 ? 'invalid_result' : 'unavailable',
        statusCode: error.statusCode,
      );
    }
    switch (job['state']) {
      case 'queued' || 'running':
        return AudioGenerationResult.pending(id);
      case 'cancelled':
        throw const AudioException('cancelled');
      case 'failed':
        // reason 是引擎的固定枚举（busy / out_of_memory / music_failed…）；
        // 视频抢占导致的 busy 属于可重试，其余按上游拒绝处理。
        final reason = job['reason'];
        throw AudioException(
          reason == 'busy' ? 'unavailable' : 'rejected',
          providerMessage: reason is String ? reason : null,
          detail: 'freevideo music ${reason ?? 'failed'}',
        );
      case 'done':
        final result = job['result'];
        final source = result is Map ? result['source'] : null;
        if (source is! String || !source.startsWith('generated:')) {
          throw const AudioException('invalid_result');
        }
        return AudioGenerationResult(
          Uint8List(0),
          url: freeVideoMusicContentUrl(provider.effectiveBaseUrl, source),
          providerTaskId: id,
          // 落盘的是抽轨后的 wav，声明成 wav 让资产链路按 wav 命名与校验。
          mimeType: 'audio/wav',
        );
      default:
        throw const AudioException('invalid_result');
    }
  }

  Future<void> cancelRemote(String id) async {
    try {
      await agent.cancelMusic(id);
    } on FreeVideoAgentException catch (error) {
      // 任务已经结束（404）时取消是幂等的，不算失败。
      if (error.statusCode != 404) {
        throw AudioException('unavailable', statusCode: error.statusCode);
      }
    }
  }
}

/// 秒 → 引擎帧数（24 fps），并夹到引擎的 10–600 秒边界。
///
/// 低于 10 秒时引擎仍按 10 秒出片，所以这里抬到 240 帧，由业务侧按片段长度裁切。
int freeVideoMusicFrames(double? seconds) {
  if (seconds == null || seconds <= 0) {
    throw const AudioException('invalid_config');
  }
  return (seconds * freeVideoMusicFps).round().clamp(
    freeVideoMusicMinFrames,
    freeVideoMusicMaxFrames,
  );
}

/// 配乐产物的取件地址：Agent 前缀下的剪辑源素材路由，带令牌才能下载。
Uri freeVideoMusicContentUrl(String baseUrl, String source) => Uri.parse(
  baseUrl,
).replace(
  path: '/freevideo/agent/v1/editor/sources/content',
  queryParameters: {'key': source, 'file': 'preview'},
);

/// 取回 FreeVideo 配乐产物并抽成 wav。
///
/// 引擎的 `result.source` 指向 mp4 容器（音频在 0:a:0），而资产链路要求
/// 「有音轨、无视频轨、格式与扩展名一致」，所以必须在本机抽轨后再交给任务服务。
///
/// [seconds] 是片段时长：引擎最短出 10 秒，短镜头要在同一次编码里裁掉多余部分
/// 并淡出，否则配乐会盖到下一个镜头。
Future<Uint8List> downloadFreeVideoMusic(
  Uri url, {
  required AiProvider provider,
  required MediaService media,
  double? seconds,
  Future<void>? abortTrigger,
}) async {
  final base = Uri.parse(provider.effectiveBaseUrl);
  final key = url.queryParameters['key'] ?? '';
  if (!{'http', 'https'}.contains(base.scheme) ||
      url.origin != base.origin ||
      url.path != '/freevideo/agent/v1/editor/sources/content' ||
      url.queryParameters['file'] != 'preview' ||
      !key.startsWith('generated:freevideo-music/')) {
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
  Directory? temporary;
  EncodedMedia? wav;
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
    // 600 秒 48 kHz 立体声 mp4 留足余量；超过即视为异常响应。
    final limit = 256 * 1024 * 1024;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > limit) {
        throw const AudioException('audio_output_unavailable');
      }
    }
    final container = bytes.takeBytes();
    if (container.isEmpty) {
      throw const AudioException('audio_output_unavailable');
    }
    temporary = await Directory.systemTemp.createTemp(
      'reveric_freevideo_music_',
    );
    final source = File(
      '${temporary.path}${Platform.pathSeparator}source.mp4',
    );
    await source.writeAsBytes(container, flush: true);
    wav = await media.extractWave(
      source.path,
      maxSeconds: seconds,
      fadeOutSeconds: 0.35,
    );
    final data = await wav.file.readAsBytes();
    if (data.isEmpty) {
      throw const AudioException('audio_output_unavailable');
    }
    return data;
  } on SocketException catch (error) {
    throw AudioException('unavailable', detail: error.message);
  } on MediaException {
    // 抽轨失败通常是产物本身没有音轨：按输出不可用处理，不暴露本地路径。
    throw const AudioException('audio_output_unavailable');
  } finally {
    client.close();
    await wav?.dispose();
    if (temporary != null) {
      try {
        await temporary.delete(recursive: true);
      } on FileSystemException {
        // 临时目录清理失败不影响已经读出的字节。
      }
    }
  }
}
