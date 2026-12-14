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

/// 提示词台词：优先取 `<d>[语言] 原话</d>` 标记，没有标记时按全角引号成对取句。
///
/// `<d>` 是分镜提示词的台词标记：标记外写说话人、口音与发声窗口，标记内只放
/// 语言标签和逐字原话。有标记时不再扫引号 —— 同一段里的「新手引导第二项」
/// 这类引号是说明文字里的引用，不是台词。
///
/// [characterNames] 是「角色 id → 正式名」，[aliases] 是「别名 → 角色 id」：
/// 提示词常按别名称呼角色（小九），台词清单要落回同一个角色（系统）。
/// 说话人只认已有角色，避免把动作描写里的名词当成人名；认不出就留空，
/// 由界面标成「未标注说话人」，不猜。
List<ProductionDialogueLine> promptDialogueLines(
  String prompt,
  Map<String, String> characterNames, {
  Map<String, String> aliases = const {},
}) {
  // 称呼（正式名 + 别名）→ 角色 id。
  final byCall = <String, String>{};
  for (final entry in characterNames.entries) {
    final name = entry.value.trim();
    if (name.isNotEmpty) {
      byCall[name] = entry.key;
    }
  }
  for (final entry in aliases.entries) {
    final alias = entry.key.trim();
    if (alias.isNotEmpty) {
      byCall.putIfAbsent(alias, () => entry.value);
    }
  }
  // 长名优先，避免「小李」抢了「小李老师」的匹配。
  final calls = byCall.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  /// 称呼落回角色：显示正式名，别名只用来认人。
  ProductionDialogueLine lineOf(String call, String text) {
    final id = byCall[call];
    final name = id == null ? null : characterNames[id]?.trim();
    return (
      characterId: id,
      character: name == null || name.isEmpty ? call : name,
      text: text,
    );
  }

  if (_spokenTag.hasMatch(prompt)) {
    final tagged = <ProductionDialogueLine>[];
    for (final match in _spokenTag.allMatches(prompt)) {
      final text = _spokenText(match.group(1) ?? '');
      if (text.isEmpty) {
        continue;
      }
      final speaker = _taggedSpeaker(prompt.substring(0, match.start), calls);
      tagged.add(
        speaker == null
            ? (characterId: null, character: null, text: text)
            : lineOf(speaker, text),
      );
    }
    return tagged;
  }

  final lines = <ProductionDialogueLine>[];
  for (final match in _quoted.allMatches(prompt)) {
    final text = match.group(1)?.trim() ?? '';
    if (text.isEmpty) {
      continue;
    }
    final before = prompt.substring(math.max(0, match.start - 60), match.start);
    final speaker = _speakerBefore(before, calls);
    lines.add(
      speaker == null
          ? (characterId: null, character: null, text: text)
          : lineOf(speaker, text),
    );
  }
  return lines;
}

/// 分镜提示词的台词标记：`<d>[Chinese] 原话</d>`，可能跨切点分段。
final _spokenTag = RegExp(r'<d>(.*?)</d>', dotAll: true);

/// `<d>` 内开头的语言标签，如 `[Chinese]`、`[English]`、`[Cantonese]`。
final _languageTag = RegExp(r'^\s*\[[^\]\n]{1,24}\]\s*');

/// `<d>` 内除原话之外的标记：跨切点 `scenetrans`、被结尾截断 `cutoff`。
final _spokenMarkup = RegExp(
  r'</?(?:scenetrans|cutoff)\b[^>]*>',
  caseSensitive: false,
);

final _whitespace = RegExp(r'\s+');

/// `<d>` 内的原话：去掉语言标签与跨切点标记，空白归一，逐字保留标点。
String _spokenText(String raw) => raw
    .replaceAll(_spokenMarkup, ' ')
    .replaceFirst(_languageTag, '')
    .replaceAll(_whitespace, ' ')
    .trim();

/// `<d>` 的说话人：先看最后一个分句，再看整段最近出现的角色名。
///
/// 标记外通常写「小九在画内开口，标准普通话，…」或「沈凡的画外音响起，他用
/// 普通话…地说。」——名字离标记十几个字，按最后一句截断会漏掉，所以整段兜一次。
String? _taggedSpeaker(String before, List<String> names) {
  // 标记前常隔一个空行：先削掉尾随空白，才不会把「这一段」取成空串。
  final trimmed = before.trimRight();
  final start = trimmed.lastIndexOf('\n');
  final paragraph = trimmed.substring(start + 1);
  final clause = _speakerBefore(paragraph, names);
  if (clause != null) {
    return clause;
  }
  var best = -1;
  String? found;
  for (final name in names) {
    final at = paragraph.lastIndexOf(name);
    if (at > best) {
      best = at;
      found = name;
    }
  }
  return found;
}

final _quoted = RegExp(r'[“「]([^”」]+)[”」]');

/// 提示词是否明确声明这一镜没有人说话（「本镜无台词」「全段无对白」「no dialogue」）。
///
/// 声明成立时这一镜的台词就是空的：不再拿所属场次的对白兜底，
/// 否则预览会出现「提示词写无台词、列表却列整场对白」的矛盾。
///
/// 「没有对白，只有旁白」这类声明附带旁白或画外音时不算空镜，避免误清台词；
/// 引号或 `<d>` 标记里被人念到的「台词」二字也不算声明。
bool promptDeclaresSilent(String prompt) {
  final plain = prompt.replaceAll(_spokenTag, '').replaceAll(_quoted, '');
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
