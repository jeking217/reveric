// 职责: 把片段台词按字数占比铺到片段时长上，估算每句的说话区间。
// 关联文件:
//   lib/shared/models/audio/quiet.dart
//   lib/shared/services/production/dialogue_service.dart
//   lib/shared/services/production/audio_generate_orchestrator.dart
// 遵循的 Rules: 无
import 'dart:math' as math;

import '../../models/audio/quiet.dart';

/// 首尾各留的空白上限：0.2 秒足够放进一次呼吸，也保证极短片段仍有配乐露出。
const dialogueQuietLeadInMs = 200;

/// 句间停顿的默认值。
const dialogueQuietGapMs = 160;

/// 一句台词最短的避让长度：再短就贴着引擎 0.3 秒的斜坡，压不出可听出的差别。
const dialogueQuietMinLineMs = 240;

/// 按台词估算避让区间。
///
/// 台词只存顺序、不存时间码，所以这里按「字数占比」把片段时长分给每一句：
/// 首尾各留一点空白，句间留停顿。引擎只在区间内压低 8 dB、两侧各 0.3 秒斜坡，
/// 这点偏差听不出来，但足够让人声不被配乐盖住。
///
/// 片段里没有可读的台词、或片段时长未知时返回空列表：不猜，也不给引擎假的区间。
List<QuietSpan> estimateDialogueSpans(
  Iterable<String> lines, {
  required int durationMs,
}) {
  final weights = <int>[];
  for (final line in lines) {
    final units = _spokenUnits(line.trim());
    if (units > 0) {
      weights.add(units);
    }
  }
  if (weights.isEmpty || durationMs <= 0) {
    return const [];
  }
  final count = weights.length;
  final lead = math.min(dialogueQuietLeadInMs, durationMs ~/ 20);
  final inner = durationMs - lead * 2;
  if (inner <= 0) {
    return const [];
  }
  final totalWeight = weights.fold<int>(0, (sum, weight) => sum + weight);
  // 句多时压缩停顿，避免停顿把台词时间挤成零；一句台词时没有停顿。
  final gap = count == 1 ? 0 : math.min(dialogueQuietGapMs, inner ~/ (count * 4));
  final speech = inner - gap * (count - 1);
  if (speech <= 0) {
    return const [];
  }
  final spans = <QuietSpan>[];
  var cursor = lead;
  final last = durationMs - lead;
  for (var index = 0; index < count; index++) {
    final share = speech * weights[index] / totalWeight;
    final length = math.max(dialogueQuietMinLineMs, share.round());
    if (cursor >= last) {
      break;
    }
    final end = math.min(cursor + length, last);
    if (end > cursor) {
      spans.add(QuietSpan(cursor, end));
    }
    cursor = end + gap;
  }
  return spans;
}

/// 台词的「说出口的长度」：中日韩字符计 2，拉丁字母计 1（语音耗时随音节，字母数
/// 偏多），标点与空白不计。全为标点时返回 0 —— 那不是一段要避让的说话。
int _spokenUnits(String text) {
  var units = 0;
  for (final rune in text.runes) {
    if (rune <= 0x20 || _punctuation.hasMatch(String.fromCharCode(rune))) {
      continue;
    }
    units += rune >= 0x2E80 ? 2 : 1;
  }
  return units;
}

final _punctuation = RegExp(
  r'[!-/:-@\[-`{-~。，、；：？！…—–～·「」『』（）《》〈〉“”‘’]',
);
