// 职责: 按服务商选择音频产物下载器：本机 FreeVideo 走带令牌的同源下载，其余走通用 https 下载。
// 关联文件:
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/services/ai/audio/freevideo_speech.dart
//   lib/shared/providers/production_audio.dart
//   lib/shared/services/screenplay/narration_service.dart

import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../models/ai_provider.dart';
import 'client.dart';
import 'freevideo_speech.dart';

/// 产物地址决定下载方式。
///
/// 通用下载器只接受 https 且不带凭证，而 FreeVideo 本机引擎是
/// `http://127.0.0.1:端口`，媒体路由还要求 Agent 令牌，因此按服务商分流；
/// 调用方不必各自判断，否则某条链路（例如朗读）会漏掉分流而一律报
/// `audio_output_unavailable`。
Future<Uint8List> downloadAudioProviderOutput(
  Uri url, {
  required AiProvider provider,
  http.Client? httpClient,
  Future<void>? abortTrigger,
}) => provider.type == 'freevideo'
    ? downloadFreeVideoSpeech(
        url,
        provider: provider,
        abortTrigger: abortTrigger,
      )
    : downloadAudioOutput(
        url,
        provider: provider,
        httpClient: httpClient,
        abortTrigger: abortTrigger,
      );
