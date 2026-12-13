// 职责: 验证分镜台词解析与「本镜无台词」声明识别，保证台词清单与提示词同源。
// 关联文件:
//   lib/shared/models/production/dialogue.dart
//   lib/shared/services/production/dialogue_service.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/dialogue.dart';

void main() {
  group('promptDeclaresSilent', () {
    test('recognizes an explicit no-dialogue statement', () {
      expect(promptDeclaresSilent('画面无人物。只有键盘敲击声。本镜无台词。'), isTrue);
      expect(promptDeclaresSilent('全段无对白，仅保留环境声。'), isTrue);
      expect(promptDeclaresSilent('Shot 1 空镜，没有台词。'), isTrue);
      expect(promptDeclaresSilent('wide shot, no dialogue, rain only'), isTrue);
    });

    test('ignores action wording that is not a declaration', () {
      expect(promptDeclaresSilent('林越没有说话，只是看着门外。'), isFalse);
      expect(promptDeclaresSilent('「我没有台词。」沈凡自嘲道。'), isFalse);
      expect(promptDeclaresSilent('李老师：「这句台词我记不住。」'), isFalse);
    });

    test('keeps voice-over lines when the shot still has narration', () {
      expect(promptDeclaresSilent('本镜无对白，只有旁白。'), isFalse);
      expect(promptDeclaresSilent('无台词，画外音念出书信内容。'), isFalse);
    });
  });

  group('promptDialogueLines', () {
    test('pairs quoted lines with the nearest known speaker', () {
      final lines = promptDialogueLines('李老师：「你先坐。」林越：「我不坐。」', {
        'c1': '李老师',
        'c2': '林越',
      });
      expect(lines.map((line) => line.character), ['李老师', '林越']);
      expect(lines.map((line) => line.text), ['你先坐。', '我不坐。']);
    });

    test('does not carry a speaker across a sentence boundary', () {
      final lines = promptDialogueLines('林越低头。光幕显示“系统错误”。', {'c1': '林越'});
      expect(lines.single.character, isNull);
    });
  });
}
