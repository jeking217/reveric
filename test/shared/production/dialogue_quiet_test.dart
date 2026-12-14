// 职责: 校验按台词估算避让区间的留白、停顿与越界处理。
// 关联文件:
//   lib/shared/services/production/dialogue_quiet.dart
//   lib/shared/models/audio/quiet.dart
// 遵循的 Rules: 无
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/audio/quiet.dart';
import 'package:reveric/shared/services/production/dialogue_quiet.dart';

void main() {
  test('没有台词、只有标点或时长未知时不给区间', () {
    expect(estimateDialogueSpans(const [], durationMs: 3000), isEmpty);
    expect(estimateDialogueSpans(const ['', '   '], durationMs: 3000), isEmpty);
    expect(estimateDialogueSpans(const ['……'], durationMs: 3000), isEmpty);
    expect(estimateDialogueSpans(const ['你好'], durationMs: 0), isEmpty);
  });

  test('单句台词从首尾留白处铺满片段', () {
    final spans = estimateDialogueSpans(const ['你好'], durationMs: 3000);
    // 留白 min(200ms, 3000/20=150ms)，所以 150..2850。
    expect(spans, const [QuietSpan(150, 2850)]);
  });

  test('两句之间留出停顿', () {
    final spans = estimateDialogueSpans(
      const ['第一句话', '第二句话'],
      durationMs: 6000,
    );
    expect(spans.length, 2);
    expect(spans.first, const QuietSpan(200, 2920));
    expect(spans.last, const QuietSpan(3080, 5800));
    expect(spans.last.startMs - spans.first.endMs, 160);
  });

  test('字数多的台词分到更长的区间', () {
    final spans = estimateDialogueSpans(
      const ['嗯', '这是一句很长的台词内容'],
      durationMs: 5000,
    );
    expect(spans.length, 2);
    expect(spans.first.startMs, 200);
    expect(spans.first.durationMs, lessThan(spans.last.durationMs));
    expect(spans.last.endMs, 4800);
  });

  test('台词太多时后面的句子顺延、不越过片段末尾', () {
    final spans = estimateDialogueSpans(
      const ['一', '二', '三', '四', '五'],
      durationMs: 1000,
    );
    expect(spans.length, 4);
    expect(spans.last.endMs, 950);
    for (var index = 1; index < spans.length; index++) {
      expect(spans[index].startMs, greaterThan(spans[index - 1].endMs));
    }
    for (final span in spans) {
      expect(span.endMs, lessThanOrEqualTo(1000));
    }
  });

  test('极短片段的留白随时间收缩，仍留出区间', () {
    final spans = estimateDialogueSpans(const ['好'], durationMs: 400);
    // 留白 min(200ms, 400/20=20ms)。
    expect(spans, const [QuietSpan(20, 380)]);
  });
}
