// 职责: 装配第三方音频提交、预测查询和应用启动恢复入口。
// 关联文件:
//   lib/shared/services/production/audio_service.dart
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/providers/production_media.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../models/ai_provider.dart';
import '../models/audio/channels.dart';
import '../models/audio/freevideo.dart';
import '../models/audio/speech.dart';
import '../services/ai/audio/client.dart';
import '../services/ai/audio/download.dart';
import '../services/ai/audio/doubao_tts.dart';
import '../services/ai/audio/seed.dart';
import '../services/ai/audio/moss.dart';
import '../services/ai/audio/mimo.dart';
import '../services/ai/audio/compshare.dart';
import '../services/ai/audio/minimax.dart';
import '../services/ai/audio/openrouter.dart';
import '../services/ai/new_api.dart';
import '../services/ai/audio/qwen.dart';
import '../services/ai/audio/atlascloud.dart';
import '../services/ai/audio/freevideo_music.dart';
import '../services/ai/audio/freevideo_speech.dart';
import '../services/ai/freevideo_agent_client.dart';
import '../models/audio/exception.dart';
import '../services/production/audio_service.dart';
import '../services/production/audio_generate_orchestrator.dart';
import 'novel_providers.dart';
import 'production_media.dart';
import 'video_tasks.dart';

final productionAudioInvokeProvider = Provider<ProductionAudioInvoke>(
  (ref) => (provider, request, references, abortTrigger) async {
    final httpClient = provider.createProxyClient() ?? http.Client();
    try {
      final type = provider.type;
      final apiKey = provider.effectiveApiKey;
      final AudioClient client = switch (aiProviderTypeConfigFor(
        type,
      )?.audioProtocol) {
        AudioProtocol.moss_audio => MossAudioClient(httpClient, apiKey),
        AudioProtocol.mimo_tts => MimoAudioClient(
          httpClient,
          apiKey,
          baseUrl: provider.effectiveBaseUrl,
        ),
        AudioProtocol.compshare_tts => CompShareAudioClient(
          httpClient,
          apiKey,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
        ),
        AudioProtocol.new_api_speech => NewApiClient(
          provider,
        ).audio(httpClient, request.modelId),
        AudioProtocol.openrouter_speech => OpenRouterAudioClient(
          httpClient,
          apiKey,
          providerType: type,
        ),
        AudioProtocol.seed_audio
            when doubaoTtsVoices.containsKey(request.modelId) =>
          DoubaoTtsClient(
            httpClient,
            apiKey,
            providerType: type,
            resourceId: request.modelId,
          ),
        AudioProtocol.seed_audio => SeedAudioClient(
          httpClient,
          apiKey,
          providerType: type,
        ),
        AudioProtocol.minimax_music => MinimaxAudioClient(
          httpClient,
          apiKey,
          providerType: type,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
        ),
        AudioProtocol.qwen_tts => QwenAudioClient(
          httpClient,
          apiKey,
          endpoint: qwenAudioEndpoint(
            provider.effectiveBaseUrl,
            modelId: request.modelId,
          ),
        ),
        AudioProtocol.atlascloud_audio => AtlasCloudAudioClient(
          httpClient,
          apiKey,
        ),
        AudioProtocol.freevideo_speech
            when request.modelId == freeVideoMusicModel =>
          FreeVideoMusicClient(
            provider: provider,
            client: httpClient,
            apiKey: apiKey,
          ),
        AudioProtocol.freevideo_speech => FreeVideoSpeechClient(
          provider: provider,
          client: httpClient,
          apiKey: apiKey,
        ),
        null => throw const AudioException('invalid_config'),
      };
      return await client.generate(
        request,
        references: references,
        abortTrigger: abortTrigger,
      );
    } finally {
      httpClient.close();
    }
  },
);

final productionAudioQueryProvider = Provider<ProductionAudioQuery>(
  (ref) => (provider, predictionId, abortTrigger) async {
    final transport = provider.createProxyClient() ?? http.Client();
    try {
      final apiKey = provider.effectiveApiKey;
      return await switch (provider.type) {
        'atlascloud' => AtlasCloudAudioClient(
          transport,
          apiKey,
        ).query(predictionId, abortTrigger: abortTrigger),
        'compshare' => CompShareAudioClient(
          transport,
          apiKey,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
        ).query(predictionId, abortTrigger: abortTrigger),
        'freevideo' =>
          // 配乐与语音是两条独立的轮询通道：配乐 id 由引擎固定为 `m-` 前缀，
          // 恢复任务时只能靠 id 区分（Agent 任务 id 是 `j` 前缀）。
          predictionId.startsWith(FreeVideoAgentClient.musicJobPrefix)
              ? FreeVideoMusicClient(
                  provider: provider,
                  client: transport,
                  apiKey: apiKey,
                ).query(predictionId)
              : FreeVideoSpeechClient(
                  provider: provider,
                  client: transport,
                  apiKey: apiKey,
                ).query(predictionId),
        _ => throw const AudioException('invalid_config'),
      };
    } finally {
      transport.close();
    }
  },
);

final audioTaskServiceProvider = Provider<AudioTaskService>((ref) {
  final results = ref.watch(productionResultServiceProvider);
  final service = AudioTaskService(
    database: ref.watch(appDatabaseProvider),
    library: ref.watch(mediaLibraryServiceProvider),
    invoke: ref.watch(productionAudioInvokeProvider),
    query: ref.watch(productionAudioQueryProvider),
    download: (provider, url, {seconds}) =>
        // 配乐产物是 mp4 容器：取回后还要本机抽轨，不能走只认 https 的通用下载。
        // 引擎有 10 秒下限，短片段在这里按请求时长裁开并淡出。
        url.path == '/freevideo/agent/v1/editor/sources/content'
            ? downloadFreeVideoMusic(
                url,
                provider: provider,
                media: ref.read(mediaServiceProvider),
                seconds: seconds,
              )
            : downloadAudioProviderOutput(url, provider: provider),
    cancelRemote: (provider, predictionId) async {
      // 只有配乐有取消路由；语音任务 id 是 `j` 前缀，引擎没有对应入口。
      if (provider.type != 'freevideo' ||
          !predictionId.startsWith(FreeVideoAgentClient.musicJobPrefix)) {
        return;
      }
      final transport = provider.createProxyClient() ?? http.Client();
      try {
        await FreeVideoMusicClient(
          provider: provider,
          client: transport,
          apiKey: provider.effectiveApiKey,
        ).cancelRemote(predictionId);
      } finally {
        transport.close();
      }
    },
    beforeCreate: results.beforeCreate,
    beforeSubmit: results.beforeSubmit,
    recoverSources: results.recover,
  );
  ref.onDispose(service.dispose);
  return service;
});
final audioTaskRecoveryProvider = FutureProvider<void>(
  (ref) => ref.watch(audioTaskServiceProvider).recover(),
);
