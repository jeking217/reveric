// 职责: 校验配乐提交时把避让区间按时长与覆盖率编进引擎请求。
// 关联文件:
//   lib/shared/services/ai/audio/freevideo_music.dart
//   lib/shared/models/audio/quiet.dart
// 遵循的 Rules: 无
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/database/app_database.dart' show notDeletedSentinel;
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/config.dart';
import 'package:reveric/shared/models/audio/freevideo.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/services/ai/audio/freevideo_music.dart';

final _provider = AiProvider(
  asrModels: const [],
  audioModels: const [freeVideoMusicModel],
  videoModels: const [],
  id: 'freevideo_local',
  name: 'FreeVideo',
  builtin: false,
  type: AiProviderType.freevideo.name,
  enabled: true,
  apiKey: 'agent-token',
  baseUrl: 'http://127.0.0.1:8188',
  models: const [],
  imageModels: const [],
  embeddingModels: const [],
  temperature: 0.7,
  maxTurns: 8,
  proxyUrl: '',
  proxyUsername: '',
  proxyPassword: '',
  updatedAt: DateTime(2026, 1, 1),
  deletedAt: notDeletedSentinel,
);

AudioRequest _request({
  required double seconds,
  required List<QuietSpan> quiet,
}) => AudioRequest(
  providerId: _provider.id,
  modelId: freeVideoMusicModel,
  prompt: 'tense low pulse around 90 bpm',
  originalPrompt: '悬疑 低频脉冲',
  parameters: AudioRequestDefaults(
    responseFormat: const ConfigValue('wav'),
    seconds: ConfigValue(seconds),
    quiet: quiet,
  ),
);

/// 只回答配乐模型包与提交两条路由，其余一律 404。
({FreeVideoMusicClient client, List<http.Request> requests}) _client() {
  final requests = <http.Request>[];
  final client = MockClient((request) async {
    requests.add(request);
    if (request.url.path == '/freevideo/editor/music-pack') {
      return http.Response(jsonEncode({'ready': true}), 200);
    }
    if (request.method == 'POST' &&
        request.url.path == '/freevideo/editor/music') {
      return http.Response(
        jsonEncode({
          'job': {'id': 'm-0123456789abcdef0123456789abcdef'},
        }),
        200,
      );
    }
    return http.Response('{}', 404);
  });
  return (
    client: FreeVideoMusicClient(
      provider: _provider,
      client: client,
      apiKey: 'agent-token',
    ),
    requests: requests,
  );
}

void main() {
  test('提交时把避让区间换算成 24 fps 帧发给引擎', () async {
    final (:client, :requests) = _client();
    // 30 秒片段，前 5 秒有台词：覆盖 17%，值得压低。
    await client.generate(
      _request(seconds: 30, quiet: const [QuietSpan(0, 5000)]),
    );
    final submit = requests.lastWhere(
      (request) =>
          request.method == 'POST' &&
          request.url.path == '/freevideo/editor/music',
    );
    final body = jsonDecode(submit.body) as Map<String, dynamic>;
    expect(body['frames'], 720);
    expect(body['quiet'], [
      {'start': 0, 'frames': 120},
    ]);
  });

  test('不到 10 秒的镜头按真实长度判断覆盖率，整段台词时不发区间', () async {
    final (:client, :requests) = _client();
    // 3 秒片段、台词铺满整段：引擎虽按 240 帧生成，覆盖率要按 72 帧算。
    await client.generate(
      _request(seconds: 3, quiet: const [QuietSpan(150, 2850)]),
    );
    final body =
        jsonDecode(
              requests
                  .lastWhere(
                    (request) =>
                        request.method == 'POST' &&
                        request.url.path == '/freevideo/editor/music',
                  )
                  .body,
            )
            as Map<String, dynamic>;
    expect(body['frames'], 240);
    expect(body.containsKey('quiet'), isFalse);
  });

  test('没有避让区间时不带 quiet 字段', () async {
    final (:client, :requests) = _client();
    await client.generate(_request(seconds: 12, quiet: const []));
    final body =
        jsonDecode(
              requests
                  .lastWhere(
                    (request) =>
                        request.method == 'POST' &&
                        request.url.path == '/freevideo/editor/music',
                  )
                  .body,
            )
            as Map<String, dynamic>;
    expect(body.containsKey('quiet'), isFalse);
    expect(body['text'], 'tense low pulse around 90 bpm');
  });
}
