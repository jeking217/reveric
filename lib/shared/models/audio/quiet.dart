// 职责: 定义配乐要避让的对白区间，并把毫秒区间换算成引擎的 24 fps 帧。
// 关联文件:
//   lib/shared/models/audio/config.dart
//   lib/shared/services/production/dialogue_quiet.dart
//   lib/shared/services/ai/audio/freevideo_music.dart
// 遵循的 Rules: 无
import 'dart:math' as math;

/// 引擎按 24 fps 理解 `quiet` 的帧号，与视频片段同一时间基。
const musicQuietFps = 24;

/// 引擎 `MAX_QUIET`：一次最多 500 段。
const musicQuietMaxSpans = 500;

/// 间隙小于 6 帧（0.25 秒）的相邻区间并成一段。
///
/// 引擎在每段两侧各做 0.3 秒斜坡，分成两段只会让中间那点空隙也压下去，
/// 反而比重合更闷。
const musicQuietMergeGapFrames = 6;

/// 区间覆盖整段 90% 以上时不再单独传：全程压低等于整体变小。
const musicQuietCoverageBypass = 0.9;

/// 片段内的一段对白（毫秒，相对片段起点）。
class QuietSpan {
  const QuietSpan(this.startMs, this.endMs);

  final int startMs;
  final int endMs;

  int get durationMs => endMs - startMs;

  Map<String, dynamic> toJson() => {'start_ms': startMs, 'end_ms': endMs};

  factory QuietSpan.fromJson(Map<String, dynamic> json) => QuietSpan(
    (json['start_ms'] as num).toInt(),
    (json['end_ms'] as num).toInt(),
  );

  @override
  bool operator ==(Object other) =>
      other is QuietSpan && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);

  @override
  String toString() => 'QuietSpan($startMs..$endMs)';
}

/// 引擎 `quiet` 的一项：起始帧与持续帧数。
class MusicQuietSpan {
  const MusicQuietSpan(this.start, this.frames);

  final int start;
  final int frames;

  int get end => start + frames;

  Map<String, dynamic> toJson() => {'start': start, 'frames': frames};

  @override
  bool operator ==(Object other) =>
      other is MusicQuietSpan && other.start == start && other.frames == frames;

  @override
  int get hashCode => Object.hash(start, frames);

  @override
  String toString() => 'MusicQuietSpan($start+$frames)';
}

/// 毫秒区间 → 引擎帧区间：夹到片段内、合并近邻、限制段数。
///
/// 引擎对每段的要求是 `0 <= start <= frames-1` 且 `1 <= frames(段) <= 总帧数-start`，
/// 所以越界的部分直接截掉；只剩不足一帧的残段按一帧保留，避免整段丢失。
List<MusicQuietSpan> musicQuietSpans(
  Iterable<QuietSpan> spans, {
  required int frames,
}) {
  if (frames <= 0) {
    return const [];
  }
  final converted = <MusicQuietSpan>[];
  for (final span in spans) {
    if (span.endMs <= span.startMs) {
      continue;
    }
    final start = (span.startMs * musicQuietFps / 1000).floor();
    final end = (span.endMs * musicQuietFps / 1000).ceil();
    if (start >= frames || end <= 0) {
      continue;
    }
    final first = math.max(0, start);
    final last = math.min(frames, end);
    if (last <= first) {
      continue;
    }
    converted.add(MusicQuietSpan(first, last - first));
  }
  if (converted.isEmpty) {
    return const [];
  }
  converted.sort((a, b) => a.start.compareTo(b.start));

  final merged = <MusicQuietSpan>[];
  for (final span in converted) {
    final last = merged.isEmpty ? null : merged.last;
    if (last != null &&
        span.start <= last.end + musicQuietMergeGapFrames) {
      merged[merged.length - 1] = MusicQuietSpan(
        last.start,
        math.max(last.end, span.end) - last.start,
      );
      continue;
    }
    merged.add(span);
  }
  if (merged.length <= musicQuietMaxSpans) {
    return merged;
  }
  // 超出上限时保留最长的若干段：先说重要的台词，零碎的气口让位。
  final kept = [...merged]
    ..sort((a, b) => b.frames.compareTo(a.frames));
  return kept.take(musicQuietMaxSpans).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
}

/// 这些区间是否值得发给引擎。
///
/// 片段几乎全程有人说话时，压低整段只是把配乐整体变小，引擎本身已按
/// -27 dBFS 出曲，再压一层只会更听不见；这时不传，交给引擎自己处理。
bool musicQuietWorthSending(
  List<MusicQuietSpan> spans, {
  required int frames,
}) {
  if (frames <= 0 || spans.isEmpty) {
    return false;
  }
  var covered = 0;
  for (final span in spans) {
    covered += span.frames;
  }
  return covered < frames * musicQuietCoverageBypass;
}
