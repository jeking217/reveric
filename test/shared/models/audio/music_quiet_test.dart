// 职责: 校验对白避让区间的帧换算、合并、上限与请求序列化。
// 关联文件:
//   lib/shared/models/audio/quiet.dart
//   lib/shared/models/audio/config.dart
// 遵循的 Rules: 无
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/audio/config.dart';
import 'package:reveric/shared/models/audio/exception.dart';
import 'package:reveric/shared/models/audio/freevideo.dart';
import 'package:reveric/shared/models/audio/quiet.dart';
import 'package:reveric/shared/models/audio/request.dart';

void main() {
  group('musicQuietSpans', () {
    test('毫秒区间按 24 fps 换算成帧', () {
      expect(musicQuietSpans([const QuietSpan(1000, 3000)], frames: 72), [
        const MusicQuietSpan(24, 48),
      ]);
    });

    test('起点向下取整、终点向上取整，避免少压一帧', () {
      // 1000ms=24 帧；1500ms=36 帧；1041ms 应向上取到 25 帧。
      expect(musicQuietSpans([const QuietSpan(1000, 1041)], frames: 72), [
        const MusicQuietSpan(24, 1),
      ]);
    });

    test('越界区间截到片段内，片段之后的整段丢弃', () {
      expect(
        musicQuietSpans([
          const QuietSpan(-500, 500),
          const QuietSpan(900, 1200),
          const QuietSpan(3000, 4000),
        ], frames: 24),
        [const MusicQuietSpan(0, 12), const MusicQuietSpan(21, 3)],
      );
    });

    test('终点恰好等于片段长度时保留到最后一帧', () {
      expect(musicQuietSpans([const QuietSpan(0, 1000)], frames: 24), [
        const MusicQuietSpan(0, 24),
      ]);
    });

    test('间隙不足 6 帧的相邻区间合并', () {
      expect(
        musicQuietSpans([
          const QuietSpan(0, 400),
          const QuietSpan(600, 1000),
        ], frames: 100),
        [const MusicQuietSpan(0, 24)],
      );
    });

    test('间隙超过 6 帧时保持两段', () {
      expect(
        musicQuietSpans([
          const QuietSpan(0, 400),
          const QuietSpan(1000, 1400),
        ], frames: 100),
        [const MusicQuietSpan(0, 10), const MusicQuietSpan(24, 10)],
      );
    });

    test('倒序输入也按起点排序', () {
      expect(
        musicQuietSpans([
          const QuietSpan(2000, 2400),
          const QuietSpan(0, 400),
        ], frames: 100),
        [const MusicQuietSpan(0, 10), const MusicQuietSpan(48, 10)],
      );
    });

    test('超过 500 段时保留最长的一段', () {
      final spans = <QuietSpan>[];
      // 每段 2 帧、间隔 7 帧，避开合并阈值。
      for (var index = 0; index < 500; index++) {
        final start = index * 9 * 1000 ~/ musicQuietFps;
        spans.add(QuietSpan(start, start + 2 * 1000 ~/ musicQuietFps));
      }
      // 末尾一段更长，必须留下。
      spans.add(const QuietSpan(187500, 188000));
      final result = musicQuietSpans(spans, frames: 4600);
      expect(result.length, musicQuietMaxSpans);
      expect(
        result.any((span) => span.start == 4500 && span.frames == 12),
        isTrue,
      );
    });

    test('片段长度为 0 时不给区间', () {
      expect(musicQuietSpans([const QuietSpan(0, 1000)], frames: 0), isEmpty);
    });

    test('空输入与无效区间不产生段', () {
      expect(musicQuietSpans(const [], frames: 100), isEmpty);
      expect(
        musicQuietSpans([const QuietSpan(500, 500)], frames: 100),
        isEmpty,
      );
    });
  });

  group('musicQuietWorthSending', () {
    test('覆盖不足 90% 时发送', () {
      // 100 帧 ≈ 4.17 秒；3 秒只覆盖 72%。
      expect(
        musicQuietWorthSending(
          musicQuietSpans([const QuietSpan(0, 3000)], frames: 100),
          frames: 100,
        ),
        isTrue,
      );
    });

    test('几乎全程说话时整条不发', () {
      expect(
        musicQuietWorthSending(
          musicQuietSpans([const QuietSpan(0, 4000)], frames: 100),
          frames: 100,
        ),
        isFalse,
      );
    });

    test('没有区间时不发送', () {
      expect(musicQuietWorthSending(const [], frames: 100), isFalse);
      expect(musicQuietWorthSending(const [], frames: 0), isFalse);
    });
  });

  group('避让能力', () {
    test('配乐型号接受避让区间', () {
      final request = AudioRequest(
        providerId: 'p',
        modelId: freeVideoMusicModel,
        prompt: 'tense low pulse around 90 bpm',
        originalPrompt: '悬疑 低频脉冲',
        parameters: const AudioRequestDefaults(
          responseFormat: ConfigValue('wav'),
          quiet: [QuietSpan(0, 1000)],
        ),
      );
      expect(
        () => AudioCapabilities(
          freeVideoMusicModel,
          providerType: 'freevideo',
        ).validate(request),
        returnsNormally,
      );
    });

    test('不支持避让的语音型号携带区间时报配置错，不静默丢弃', () {
      final request = AudioRequest(
        providerId: 'p',
        modelId: freeVideoSpeechAutoModel,
        prompt: '你好',
        originalPrompt: '你好',
        parameters: const AudioRequestDefaults(
          responseFormat: ConfigValue('wav'),
          voice: ConfigValue('zh.f.narrator.01'),
          quiet: [QuietSpan(0, 1000)],
        ),
      );
      expect(
        () => AudioCapabilities(
          freeVideoSpeechAutoModel,
          providerType: 'freevideo',
        ).validate(request),
        throwsA(
          isA<AudioException>().having((error) => error.code, 'code', 'invalid_config'),
        ),
      );
    });
  });

  group('AudioRequestDefaults.quiet', () {    test('写入后可从快照读回', () {
      const defaults = AudioRequestDefaults(
        quiet: [QuietSpan(500, 1500), QuietSpan(2000, 3000)],
      );
      final restored = AudioRequestDefaults.fromJson(defaults.toJson());
      expect(restored.quiet, const [
        QuietSpan(500, 1500),
        QuietSpan(2000, 3000),
      ]);
    });

    test('旧快照没有 quiet 字段时读成未要求避让', () {
      final restored = AudioRequestDefaults.fromJson({'seconds': 3.0});
      expect(restored.quiet, isEmpty);
      expect(restored.toJson().containsKey('quiet'), isFalse);
    });

    test('合并时覆盖项优先，保留另一份的其余字段', () {
      const base = AudioRequestDefaults(
        responseFormat: ConfigValue('wav'),
        quiet: [QuietSpan(0, 1000)],
      );
      final merged = base.merge(
        const AudioRequestDefaults(quiet: [QuietSpan(2000, 3000)]),
      );
      expect(merged.responseFormat, 'wav');
      expect(merged.quiet, const [QuietSpan(2000, 3000)]);
      final kept = merged.merge(const AudioRequestDefaults());
      expect(kept.quiet, const [QuietSpan(2000, 3000)]);
    });
  });
}
