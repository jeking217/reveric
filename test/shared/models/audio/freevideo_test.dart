// 职责: 验证 FreeVideo 语音型号在朗读与制作两处都能用——没参考录音时必须给预设音色，给了参考录音则不必。
// 关联文件:
//   lib/shared/models/audio/freevideo.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/audio/request.dart
//   test/helpers/media_provider_types.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/audio/channels.dart';
import 'package:reveric/shared/models/audio/exception.dart';
import 'package:reveric/shared/models/audio/freevideo.dart';
import 'package:reveric/shared/models/audio/request.dart';
import '../../../helpers/media_provider_types.dart';

void main() {
  final providerType = audioProviderType(AudioProtocol.freevideo_speech);

  AudioRequest request({
    AudioRequestDefaults parameters = const AudioRequestDefaults(),
    List<AudioReference> references = const [],
  }) => AudioRequest(
    providerId: 'p',
    modelId: freeVideoSpeechCosyModel,
    prompt: '今天天气不错。',
    originalPrompt: '今天天气不错。',
    parameters: parameters,
    references: references,
  );

  test('三个哨兵都进朗读选型：要音色，且带预设音色清单', () {
    for (final id in freeVideoSpeechModels) {
      final capabilities = lookupAudioChannelModel(
        providerType,
        id,
      )!.capabilities;
      expect(capabilities.speech, isTrue, reason: id);
      expect(capabilities.requiresVoice, isTrue, reason: id);
      expect(capabilities.voices, isNotEmpty, reason: id);
    }
  });

  test('没给音色也没给参考录音时拒绝合成', () {
    expect(
      () => resolveAudioRequest(providerType, request()),
      throwsA(
        isA<AudioException>().having(
          (error) => error.code,
          'code',
          'audio_voice_required',
        ),
      ),
    );
  });

  test('给了预设音色即可合成，输出固定 wav', () {
    final resolved = resolveAudioRequest(
      providerType,
      request(
        parameters: AudioRequestDefaults(
          voice: ConfigValue(freeVideoSpeechVoices.first),
        ),
      ),
    );
    expect(resolved.parameters.responseFormat, 'wav');
    expect(resolved.parameters.voice, freeVideoSpeechVoices.first);
  });

  test('带参考录音时不要求音色', () {
    final resolved = resolveAudioRequest(
      providerType,
      request(
        references: [
          AudioReference(
            assetId: 'voice-sample',
            kind: 'audio',
            mimeType: 'audio/wav',
            bytes: 2 * 1024 * 1024,
            durationMs: 9000,
          ),
        ],
      ),
    );
    expect(resolved.references, hasLength(1));
    expect(resolved.parameters.responseFormat, 'wav');
  });
}
