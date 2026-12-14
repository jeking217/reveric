// 职责: 片段台词提取与落库 — 按场次剧本 / 提示词规则 / 智能体三种来源维护视频与台词语音的台词。
// 关联文件:
//   lib/shared/models/production/dialogue.dart
//   lib/shared/database/novel_content_daos/production_dialogue_dao.dart
//   lib/desktop/features/production/clip_preview_panel.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/ai-calling.md
import 'dart:convert';

import '../../database/novel_content_daos/production_dialogue_dao.dart';
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_chat_models.dart';
import '../../models/production/dialogue.dart';
import '../../models/screenplay_element.dart';
import '../ai/chat.dart';

/// 提取规范
///
/// 1. 片段自己能确定的台词先算：视频按提示词里的引号取句，音频就是这一句配音；
///    说话人只认已有角色名，认不出就留空。这一份在生成分镜时落库。
/// 2. 片段自己没有台词时，用片段所属场次的对白：`character` 行之后的 `dialogue`
///    行属于该角色，括号说明不换人。场次随时会改，这一份读时现算、不落库。
///    提示词自己声明这一镜没有人说话时，以提示词为准，不再用场次对白兜底。
/// 3. 图片片段没有台词。
///
/// 落库只存片段自己的那份（提示词 / 智能体），剧本改动不会让预览显示旧台词。
class ProductionDialogueService {
  ProductionDialogueService(this.db);
  final NovelContentDatabase db;

  static const sourceScene = 'scene';
  static const sourcePrompt = 'prompt';
  static const sourceAi = 'ai';

  static final _log = AppLogger.forModule('ProductionDialogue');

  ProductionDialogueDao get _dao => db.productionDialogueDao;

  Stream<List<ProductionClipDialogueRow>> watch(String clipId) =>
      _dao.watchFor(clipId);

  Future<List<ProductionClipDialogueRow>> stored(String clipId) =>
      _dao.linesFor(clipId);

  /// 展示与读取用的台词：片段级台词优先，没有就用所属场次的对白。
  ///
  /// 场次对白不入库：剧本随时会改，读时现算才不会显示旧台词。
  Future<({List<ProductionDialogueLine> lines, String? source})> extract(
    ProductionClipRow clip,
  ) async {
    final direct = await explicit(clip);
    if (direct.lines.isNotEmpty) {
      return direct;
    }
    // 提示词声明这一镜没有人说话，就照提示词的空结果，不拿场次对白兜底。
    if (direct.source == sourcePrompt && clip.kind == 'video') {
      return direct;
    }
    if (clip.kind != 'video') {
      return direct;
    }
    final scene = sceneDialogueLines(
      await _sceneElements(clip.sceneId),
      await _characterNames(),
    );
    return (lines: scene, source: scene.isEmpty ? null : sourceScene);
  }

  /// 片段自己能确定的台词：视频按提示词里的引号、音频就是这一句配音。
  Future<({List<ProductionDialogueLine> lines, String? source})> explicit(
    ProductionClipRow clip,
  ) async {
    switch (clip.kind) {
      case 'audio':
        final text = clip.prompt.trim();
        if (clip.characterId == null || text.isEmpty) {
          return (lines: const <ProductionDialogueLine>[], source: null);
        }
        final names = await _characterNames();
        return (
          lines: <ProductionDialogueLine>[
            (
              characterId: clip.characterId,
              character: names[clip.characterId],
              text: text,
            ),
          ],
          source: sourcePrompt,
        );
      case 'video':
        final cast = await _characterCast();
        final parsed = promptDialogueLines(
          clip.prompt,
          cast.names,
          aliases: cast.aliases,
        );
        if (parsed.isEmpty && promptDeclaresSilent(clip.prompt)) {
          // 提示词自己声明这一镜没有人说话：片段级结果就是空，
          // 用 sourcePrompt 表明「已确认」，与「还没算过」区分。
          return (
            lines: const <ProductionDialogueLine>[],
            source: sourcePrompt,
          );
        }
        return (lines: parsed, source: parsed.isEmpty ? null : sourcePrompt);
      default:
        return (lines: const <ProductionDialogueLine>[], source: null);
    }
  }

  /// 新片段落库时把这小段自己写明的台词存下来；只有场次对白的不存。
  ///
  /// 已有记录不覆盖：智能体提取过的结果比重新推算更值得保留。
  Future<void> ensureExtracted(ProductionClipRow clip) async {
    if ((await stored(clip.id)).isNotEmpty) {
      return;
    }
    final result = await explicit(clip);
    final source = result.source;
    if (result.lines.isEmpty || source == null) {
      return;
    }
    await _dao.replaceFor(clip.id, result.lines, source: source);
  }

  /// 提示词改过之后重算这一份；智能体提取的那份不动。
  ///
  /// 重算没算出台词只是「提示词里没有」，不代表这一段确认无台词：只清记录，
  /// 让场次对白的兜底显示继续生效。提示词自己声明这一镜没有人说话时例外，
  /// 直接写成「确认无台词」，避免预览继续列整场对白。
  ///
  /// 重算结果与库里一致时不写库：预览每次打开都会调它校正旧记录，
  /// 无变化的重复写入会白白刷一遍行 id 和更新时间。
  Future<void> refreshAfterPromptChange(ProductionClipRow clip) async {
    final silent = clip.kind == 'video' && promptDeclaresSilent(clip.prompt);
    final rows = await stored(clip.id);
    // 智能体提取过的那份比规则重算更可信，提示词变化不覆盖它。
    // 「确认无台词」的空占位同样是智能体的结论，一并保留。
    if (!silent &&
        rows.isNotEmpty &&
        rows.every((row) => row.source == sourceAi)) {
      return;
    }
    final result = await explicit(clip);
    final source = result.source ?? sourcePrompt;
    if (_unchanged(rows, result.lines, source: source, silent: silent)) {
      return;
    }
    await _dao.replaceFor(
      clip.id,
      result.lines,
      source: source,
      markEmpty: silent,
    );
  }

  /// 让智能体从片段提示词里提取台词，识别不出的说话人留空。
  ///
  /// 只翻译提示词里的内容，不补写剧本里没有的台词。
  Future<List<ProductionDialogueLine>> extractWithAi(
    AiClient aiClient,
    ProductionClipRow clip,
  ) async {
    return _requestAi(aiClient, clip, includeScene: false);
  }

  /// 手动同步：连所属场次的对白一起交给智能体，重新提取这一段的台词。
  ///
  /// 用于预览里发现台词不对时人工纠正 —— 提示词与场次剧本都是依据，
  /// 但最终只保留这一段镜头能听到的台词。
  Future<List<ProductionDialogueLine>> syncWithAi(
    AiClient aiClient,
    ProductionClipRow clip,
  ) async {
    return _requestAi(aiClient, clip, includeScene: true);
  }

  Future<List<ProductionDialogueLine>> _requestAi(
    AiClient aiClient,
    ProductionClipRow clip, {
    required bool includeScene,
  }) async {
    if (!aiClient.isInitialized) {
      throw StateError(
        'Dialogue extraction requires an initialized AI client.',
      );
    }
    final cast = (await db.characterProfileDao.getAll())
        .map((profile) => profile.name.trim())
        .where((name) => name.isNotEmpty)
        .toList(growable: false);
    final sceneLines = includeScene && clip.kind == 'video'
        ? sceneDialogueLines(
            await _sceneElements(clip.sceneId),
            await _characterNames(),
          )
        : const <ProductionDialogueLine>[];
    final sceneText = sceneLines
        .map((line) => '${line.character ?? '未标注'}：${line.text}')
        .join('\n');
    final response = await aiClient.chatCompletionDetached([
      AiMessage.system(
        id: 'dialogue_extract_sys',
        content:
            '你是剧本台词提取助手。从给定的镜头提示词里找出角色说出的台词，'
            '按出现顺序输出 JSON 数组，每项形如 '
            '{"character":"说话人","text":"台词内容"}。'
            '说话人只填写提示词里明确出现的人名；画外音、旁白、无法确定说话人时'
            'character 填空字符串。只输出 JSON 数组，不要解释，不要补充提示词里没有的台词；'
            '这一镜确实没有台词时输出 []，提示词已声明本镜无台词时同样输出 []。'
            '${includeScene ? '场次对白只作参考，不要整段抄进结果。' : ''}',
      ),
      AiMessage.user(
        id: 'dialogue_extract_usr',
        content:
            '${cast.isEmpty ? '' : '本场角色：${cast.join('、')}\n'}'
            '${sceneText.isEmpty ? '' : '场次对白参考：\n$sceneText\n'}'
            '镜头提示词：\n${clip.prompt}',
      ),
    ], timeout: const Duration(seconds: 40));
    final parsed = _parseAiLines(response);
    if (parsed == null) {
      throw StateError('Dialogue extraction response is not a JSON array.');
    }
    return parsed;
  }

  /// 把智能体提取结果写进片段台词。
  Future<void> saveExtracted(
    String clipId,
    List<ProductionDialogueLine> lines, {
    required String source,
  }) => _dao.replaceFor(clipId, lines, source: source);

  /// 补齐历史片段：提示词现在能解析出台词、库里却没有记录时补一份。
  ///
  /// 提示词标记改版后，旧片段不必逐条重新保存提示词才能恢复台词；
  /// 只有片段级规则真算出台词才写库，场次对白的兜底不进库。
  Future<void> backfillFromPrompt(ProductionClipRow clip) async {
    if ((await stored(clip.id)).isNotEmpty) {
      return;
    }
    final result = await explicit(clip);
    if (result.lines.isEmpty || result.source != sourcePrompt) {
      return;
    }
    await _dao.replaceFor(clip.id, result.lines, source: sourcePrompt);
  }

  /// 重算结果和库里一致时不必重写：预览每次打开都会校正旧记录，
  /// 无变化的重复写入只会平白刷新行 id 与更新时间。
  bool _unchanged(
    List<ProductionClipDialogueRow> rows,
    List<ProductionDialogueLine> lines, {
    required String source,
    required bool silent,
  }) {
    final active = [
      for (final row in rows)
        if (row.content.trim().isNotEmpty) row,
    ];
    if (lines.isEmpty) {
      // 空结果本该没有行；声明无台词时反过来要留一行空占位。
      return silent ? rows.isNotEmpty && active.isEmpty : rows.isEmpty;
    }
    if (active.length != lines.length) {
      return false;
    }
    for (var index = 0; index < lines.length; index++) {
      final row = active[index];
      final line = lines[index];
      if (row.source != source ||
          row.content != line.text ||
          row.characterId != line.characterId ||
          row.speaker != (line.character ?? '')) {
        return false;
      }
    }
    return true;
  }

  Future<Map<String, String>> _characterNames() async {
    final profiles = await db.characterProfileDao.getAll();
    return {
      for (final profile in profiles)
        if (profile.name.trim().isNotEmpty) profile.id: profile.name.trim(),
    };
  }

  /// 角色称呼表：正式名与别名都指向同一个角色 id。
  ///
  /// 分镜提示词常按别名称呼角色（「小九的声音响起」），剧本里却是正式名
  /// （系统），别名不参与匹配会让台词落不到角色上。
  Future<({Map<String, String> names, Map<String, String> aliases})>
  _characterCast() async {
    final profiles = await db.characterProfileDao.getAll();
    final names = <String, String>{};
    final aliases = <String, String>{};
    for (final profile in profiles) {
      final name = profile.name.trim();
      if (name.isEmpty) {
        continue;
      }
      names[profile.id] = name;
      for (final alias in profile.aliases) {
        final text = alias.trim();
        if (text.isNotEmpty) {
          aliases[text] = profile.id;
        }
      }
    }
    return (names: names, aliases: aliases);
  }

  Future<List<ScreenplayElement>> _sceneElements(String? sceneId) async {
    if (sceneId == null) {
      return const [];
    }
    return db.screenplayDao.getElements(sceneId);
  }

  /// 宽松解析：模型偶尔带说明文字或代码块，取第一个完整数组。
  ///
  /// 解析不出数组时返回 null —— 这一镜「确实没有台词」应当是模型明确给出 `[]`，
  /// 不能拿解析失败当空结果去清空已有台词。
  List<ProductionDialogueLine>? _parseAiLines(String response) {
    final start = response.indexOf('[');
    final end = response.lastIndexOf(']');
    if (start < 0 || end <= start) {
      _log.warning(
        'dialogue extraction returned no array: ${response.length} chars',
      );
      return null;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(response.substring(start, end + 1));
    } on FormatException catch (error) {
      _log.warning('dialogue extraction returned invalid JSON: $error');
      return null;
    }
    if (decoded is! List) {
      return null;
    }
    final lines = <ProductionDialogueLine>[];
    for (final item in decoded) {
      if (item is! Map) {
        continue;
      }
      final text = (item['text'] as String? ?? '').trim();
      if (text.isEmpty) {
        continue;
      }
      final speaker = (item['character'] as String? ?? '').trim();
      lines.add((
        characterId: null,
        character: speaker.isEmpty ? null : speaker,
        text: text,
      ));
    }
    return lines;
  }
}
