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

  group('promptDialogueLines with <d> tags', () {
    test('reads the line and the speaker named right before the tag', () {
      final lines = promptDialogueLines(
        '约第 0.5 秒，沈凡在画内开口，普通话，语气困惑。'
        '<d>[Chinese] 我没灵根，你回收什么？</d> 全句由沈凡本人说出。',
        {'c1': '沈凡'},
      );
      expect(lines.single.character, '沈凡');
      expect(lines.single.characterId, 'c1');
      expect(lines.single.text, '我没灵根，你回收什么？');
    });

    test('finds the speaker written earlier in the same paragraph', () {
      final lines = promptDialogueLines(
        '约第 0.3 秒，沈凡的画外音（不出现画面人物）响起，他用普通话、'
        '语气平淡带一点自嘲地说。'
        '<d>[Chinese] 我黑过三十二家公司，头一回被人顺着网线炸死。</d> 全句为画外音。',
        {'c1': '沈凡'},
      );
      expect(lines.single.character, '沈凡');
      expect(lines.single.text, '我黑过三十二家公司，头一回被人顺着网线炸死。');
    });

    test('treats quoted wording outside the tag as description', () {
      final lines = promptDialogueLines(
        '约第 0.5 秒，小九在画内开口，说到“新手引导第二项”时语气一转。'
        '<d>[Chinese] 记下了，工单号 1000001。</d>',
        {'c1': '小九'},
      );
      expect(lines.length, 1);
      expect(lines.single.text, '记下了，工单号 1000001。');
    });

    test('pairs each tag with the speaker in its own paragraph', () {
      final lines = promptDialogueLines(
        '小九说：<d>[Chinese] 叮！</d>\n沈凡说：<d>[Chinese] 我死了？</d>',
        {'c1': '小九', 'c2': '沈凡'},
      );
      expect(lines.map((line) => line.character), ['小九', '沈凡']);
      expect(lines.map((line) => line.text), ['叮！', '我死了？']);
    });

    test('drops the language tag and scene-transition markup', () {
      expect(
        promptDialogueLines(
          '<d>[English] See you tomorrow.</d>',
          {},
        ).single.text,
        'See you tomorrow.',
      );
      expect(
        promptDialogueLines(
          '<d>[Chinese] 你先走<scenetrans> 我随后到。</d>',
          {},
        ).single.text,
        '你先走 我随后到。',
      );
    });

    test('leaves the speaker empty when no known name is nearby', () {
      final lines = promptDialogueLines('<d>[Chinese] 有人吗？</d>', {'c1': '沈凡'});
      expect(lines.single.character, isNull);
    });

    test('maps an alias to the character and shows the formal name', () {
      final lines = promptDialogueLines(
        '约第 0.4 秒，小九的声音响起（本镜不入画）。'
        '<d>[Chinese] 叮！宿主你好呀，我是九霄飞升系统。</d>',
        {'c1': '系统'},
        aliases: {'小九': 'c1', '九霄飞升系统': 'c1'},
      );
      expect(lines.single.characterId, 'c1');
      expect(lines.single.character, '系统');
      expect(lines.single.text, '叮！宿主你好呀，我是九霄飞升系统。');
    });
  });

  group('promptDeclaresSilent with <d> tags', () {
    test('does not read a spoken line as a silent declaration', () {
      expect(promptDeclaresSilent('<d>[Chinese] 我没有台词。</d>'), isFalse);
      expect(promptDeclaresSilent('小九开口：<d>[Chinese] 本镜无对白。</d>'), isFalse);
    });

    test('still recognizes the declaration outside the tag', () {
      expect(promptDeclaresSilent('<d>[Chinese] 叮。</d> 本镜无台词。'), isTrue);
    });
  });
}
