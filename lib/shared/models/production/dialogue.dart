// 职责: 把剧本场次元素或分镜提示词整理成「角色 + 台词」清单，供台词提取服务使用。
// 关联文件:
//   lib/shared/models/screenplay_element.dart
//   lib/shared/services/production/dialogue_service.dart
// 遵循的 Rules: 无

import 'dart:math' as math;
import '../screenplay_element.dart';

/// 一条台词：角色 id 与显示名都可缺失（提示词里的画外音往往没人名）。
typedef ProductionDialogueLine = ({
  String? characterId,
  String? character,
  String text,
});

/// 场次台词：`character` 行之后的 `dialogue` 行属于该角色。
///
/// 括号说明只补充演绎方式，不换角色；只有下一个 `character` 行才切说话人。
List<ProductionDialogueLine> sceneDialogueLines(
  List<ScreenplayElement> elements,
  Map<String, String> characterNames,
) {
  final lines = <ProductionDialogueLine>[];
  String? speakerId;
  for (final element in elements) {
    switch (element.type) {
      case ScreenplayElementType.character:
        speakerId = element.characterId;
      case ScreenplayElementType.dialogue:
        final text = element.text.trim();
        if (text.isEmpty) {
          break;
        }
        lines.add((
          characterId: speakerId,
          character: speakerId == null ? null : characterNames[speakerId],
          text: text,
        ));
      case ScreenplayElementType.scene_heading ||
          ScreenplayElementType.action ||
          ScreenplayElementType.transition:
        speakerId = null;
      case ScreenplayElementType.parenthetical ||
          ScreenplayElementType.subtitle ||
          ScreenplayElementType.note:
        break;
    }
  }
  return lines;
}

/// 提示词台词：按全角引号成对取台词，说话人取引号前最近出现的角色名。
///
/// 只认场次已有的角色名，避免把动作描写里的名词当成人名；认不出就留空，
/// 由界面标成「未标注说话人」，不猜。
List<ProductionDialogueLine> promptDialogueLines(
  String prompt,
  Map<String, String> characterNames,
) {
  final byName = <String, String>{};
  for (final entry in characterNames.entries) {
    final name = entry.value.trim();
    if (name.isNotEmpty) {
      byName[name] = entry.key;
    }
  }
  // 长名优先，避免「小李」抢了「小李老师」的匹配。
  final names = byName.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final lines = <ProductionDialogueLine>[];
  for (final match in _quoted.allMatches(prompt)) {
    final text = match.group(1)?.trim() ?? '';
    if (text.isEmpty) {
      continue;
    }
    final before = prompt.substring(math.max(0, match.start - 60), match.start);
    final speaker = _speakerBefore(before, names);
    lines.add((
      characterId: speaker == null ? null : byName[speaker],
      character: speaker,
      text: text,
    ));
  }
  return lines;
}

final _quoted = RegExp(r'[“「]([^”」]+)[”」]');

/// 提示词是否明确声明这一镜没有人说话（「本镜无台词」「全段无对白」「no dialogue」）。
///
/// 声明成立时这一镜的台词就是空的：不再拿所属场次的对白兜底，
/// 否则预览会出现「提示词写无台词、列表却列整场对白」的矛盾。
///
/// 「没有对白，只有旁白」这类声明附带旁白或画外音时不算空镜，避免误清台词；
/// 引号里被人念到的「台词」二字也不算声明。
bool promptDeclaresSilent(String prompt) {
  final plain = prompt.replaceAll(_quoted, '');
  for (final match in _silentDeclaration.allMatches(plain)) {
    final tail = plain.substring(
      match.end,
      math.min(plain.length, match.end + 12),
    );
    if (_silentVoiceException.hasMatch(tail)) {
      continue;
    }
    return true;
  }
  return false;
}

final _silentDeclaration = RegExp(
  r'(?:本镜|本段|本场|此镜|整镜|全镜|整段|全段|全程)?\s*'
  r'(?:无|没有|不含|不使用)\s*(?:任何|其他)?\s*(?:人声)?(?:台词|对白)'
  r'|\bno\s+(?:spoken\s+)?(?:dialogue|lines)\b',
  caseSensitive: false,
);

final _silentVoiceException = RegExp(r'旁白|画外|内心|独白|voice-?over|narration');

/// 引号前的说话人：优先已知角色名，其次「名字（画外）：」这类紧邻前缀。
///
/// 只在同一句里找：跨过句号后的人名属于上一句的叙述，安到这句台词上是错的。
String? _speakerBefore(String before, List<String> names) {
  var clauseStart = 0;
  for (final boundary in _sentenceBoundary.allMatches(before)) {
    clauseStart = boundary.end;
  }
  final clause = before.substring(clauseStart);
  var best = -1;
  String? found;
  for (final name in names) {
    final at = clause.lastIndexOf(name);
    if (at > best) {
      best = at;
      found = name;
    }
  }
  if (found != null) {
    return found;
  }
  final prefix = _speakerPrefix.firstMatch(clause);
  final name = prefix?.group(1)?.trim();
  if (name == null || name.isEmpty || name.length > 6) {
    return null;
  }
  return name;
}

final _sentenceBoundary = RegExp(r'[。！？!?；;\n]');

/// 「林越：“…”」「李老师（画外）：“…”」的紧邻前缀。
final _speakerPrefix = RegExp(
  r'([\u4e00-\u9fa5A-Za-z0-9]{1,6})\s*(?:[（(][^）)]{0,10}[）)])?\s*[：:]\s*$',
);
