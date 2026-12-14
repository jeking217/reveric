// 职责: 验证 FreeVideo 配乐型号的器乐能力、时长换算与取件地址，确保它和语音
//       共用 freevideo 渠道时不会沿用语音的必填音色。
// 关联文件:
//   lib/shared/models/audio/freevideo.dart
//   lib/shared/services/ai/audio/freevideo_music.dart
//   test/helpers/media_provider_types.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/audio/channels.dart';
import 'package:reveric/shared/models/audio/exception.dart';
import 'package:reveric/shared/models/audio/freevideo.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/services/ai/audio/freevideo_music.dart';
import '../../../helpers/media_provider_types.dart';

void main() {
  final providerType = audioProviderType(AudioProtocol.freevideo_speech);

  AudioRequest request({
    String prompt = '悬疑 低频脉冲 90bpm 弦乐紧张',
    double? seconds = 12,
  }) => AudioRequest(
    providerId: 'p',
    modelId: freeVideoMusicModel,
    prompt: prompt,
    originalPrompt: prompt,
    parameters: AudioRequestDefaults(seconds: ConfigValue(seconds)),
  );

  test('配乐型号与语音同渠道，但按器乐校验：不要音色、不要参考素材', () {
    final capabilities = lookupAudioChannelModel(
      providerType,
      freeVideoMusicModel,
    )!.capabilities;
    expect(capabilities.speech, isFalse);
    expect(capabilities.requiresVoice, isFalse);
    expect(capabilities.maxPromptCharacters, 512);
    expect(capabilities.maxOutputDurationMs, 600000);
    expect(capabilities.references, isEmpty);
  });

  test('时长按 24fps 换算，并夹到引擎的 10–600 秒边界', () {
    expect(freeVideoMusicFrames(12), 288);
    // 引擎短于 10 秒仍按 10 秒出片，请求侧抬到 240 帧。
    expect(freeVideoMusicFrames(5), freeVideoMusicMinFrames);
    expect(freeVideoMusicFrames(900), freeVideoMusicMaxFrames);
    for (final invalid in [null, 0.0, -1.0]) {
      expect(
        () => freeVideoMusicFrames(invalid),
        throwsA(
          isA<AudioException>().having((e) => e.code, 'code', 'invalid_config'),
        ),
        reason: '$invalid',
      );
    }
  });

  test('配乐请求能通过能力校验：提示词必填，其余默认值来自渠道', () {
    final resolved = resolveAudioRequest(providerType, request());
    expect(resolved.parameters.responseFormat, 'wav');
    expect(resolved.parameters.seconds, 12);
    expect(
      () => resolveAudioRequest(providerType, request(prompt: '   ')),
      throwsA(
        isA<AudioException>().having(
          (e) => e.code,
          'code',
          'audio_prompt_length',
        ),
      ),
    );
  });

  test('取件地址指向 Agent 前缀下的剪辑源素材路由', () {
    final url = freeVideoMusicContentUrl(
      'http://127.0.0.1:8188',
      'generated:freevideo-music/m-0123456789abcdef.mp4',
    );
    expect(url.origin, 'http://127.0.0.1:8188');
    expect(url.path, '/freevideo/agent/v1/editor/sources/content');
    expect(
      url.queryParameters['key'],
      'generated:freevideo-music/m-0123456789abcdef.mp4',
    );
    expect(url.queryParameters['file'], 'preview');
  });
}
