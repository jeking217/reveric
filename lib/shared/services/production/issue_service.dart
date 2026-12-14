// 职责: 片段问题记录的提交、订阅与智能体处理 — 先记录问题，处理时直接改写提示词与台词。
// 关联文件:
//   lib/shared/database/novel_content_daos/production_issue_dao.dart
//   lib/shared/services/production/dialogue_service.dart
//   lib/desktop/features/production/clip_issue_panel.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/ai-calling.md
import 'dart:convert';

import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_chat_models.dart';
import '../../models/production/dialogue.dart';
import '../../models/storyboard/prompt.dart';
import '../ai/chat.dart';
import 'dialogue_service.dart';

/// 把智能体给出的修复结果写回片段；由界面层提供，走正常的画布保存链路。
typedef ProductionPromptApply =
    Future<void> Function(ProductionClipRow clip, String prompt);

/// 提示词改完之后重新提交一次生成；返回是否真的提交成功。
///
/// 由界面层提供：修好提示词却不重新出片，用户等于白反馈一次。
typedef ProductionIssueRegenerate = Future<bool> Function();

/// 问题处理流程
///
/// 1. 预览窗口提交问题只落库（pending），不触发任何处理，便于后期批量处理。
/// 2. 点「处理」把记录置为 processing，交给分镜修复智能体读该片段内容，
///    直接产出修复后的提示词与台词并写回片段，而不只是给建议。
/// 3. 提示词确实改了就用 [ProductionIssueRegenerate] 重新提交一次生成，
///    新结果照旧进该片段的历史版本，采用仍由用户决定。
/// 4. 处理结束写回 resolved（含修改说明）/ failed（含原因）。
/// 5. 预览里可以删掉一条不再需要的问题：只把行标删，处理中的记录不给删。
class ProductionIssueService {
  ProductionIssueService(this.db);
  final NovelContentDatabase db;

  static const statusPending = 'pending';
  static const statusProcessing = 'processing';
  static const statusResolved = 'resolved';
  static const statusFailed = 'failed';

  static final _log = AppLogger.forModule('ProductionIssue');

  Stream<List<ProductionClipIssueRow>> watch(String clipId) =>
      db.productionIssueDao.watchFor(clipId);

  Future<List<ProductionClipIssueRow>> stored(String clipId) =>
      db.productionIssueDao.issuesFor(clipId);

  /// 提交问题：只入库，等智能体处理。
  Future<String> submit(String clipId, String content) {
    final text = content.trim();
    if (text.isEmpty) {
      throw ArgumentError.value(content, 'content', 'issue content is empty');
    }
    return db.productionIssueDao.insertIssue(clipId, text);
  }

  /// 删掉一条问题记录：只是从预览的列表里撤掉，行仍留在库里。
  ///
  /// 处理中的记录不删 —— 智能体回写状态时按「未删除」过滤，删了结论就无处可写。
  Future<void> remove(String issueId) async {
    final issue = await db.productionIssueDao.getById(issueId);
    if (issue == null || issue.status == statusProcessing) {
      return;
    }
    await db.productionIssueDao.softDelete(issueId);
  }

  /// 让分镜修复智能体处理一条问题：先置处理中，再把修复结果写回片段。
  ///
  /// 提示词改了就接着调 [regenerate] 重新出片，免得用户再手动点一遍「重新生成」。
  /// 后台调用，失败也写回 failed 说明，不向界面抛错；处理中的记录直接跳过。
  Future<void> handle(
    String issueId, {
    required AiClient aiClient,
    required ProductionPromptApply applyPrompt,
    ProductionIssueRegenerate? regenerate,
  }) async {
    final issue = await db.productionIssueDao.getById(issueId);
    if (issue == null || issue.status == statusProcessing) {
      return;
    }
    if (!aiClient.isInitialized) {
      await db.productionIssueDao.setStatus(
        issueId,
        statusFailed,
        result: '智能体未就绪：请先在设置里配置可用的 AI 服务。',
      );
      return;
    }
    final clip = await (db.select(
      db.productionClips,
    )..where((table) => table.id.equals(issue.clipId))).getSingleOrNull();
    if (clip == null) {
      await db.productionIssueDao.setStatus(
        issueId,
        statusFailed,
        result: '片段已删除，无法处理。',
      );
      return;
    }
    await db.productionIssueDao.setStatus(issueId, statusProcessing);
    final dialogue = ProductionDialogueService(db);
    try {
      // 只把这一个分镜自己的台词交给修复智能体：场次对白是界面兜底，
      // 整场交给它会让它误以为本镜要覆盖整场台词。
      final lines = (await dialogue.explicit(clip)).lines;
      final response = await aiClient.chatCompletionDetached([
        AiMessage.system(
          id: 'production_issue_sys',
          content:
              '你是短剧分镜修复智能体。读镜头提示词、规格、台词与用户反馈，'
              '直接给出修复后的完整提示词，不要给建议、不要解释流程。\n'
              '要求：\n'
              '1. 只改与问题相关的部分，保留原有段落结构、时间轴、镜头语言，'
              '以及提示词里的引用标签（形如 <ref input_id="…" label="…" />），'
              '这些标签必须原样保留，不能删改。\n'
              '2. 修复后的提示词要自洽：不能出现「本镜无台词」却列出台词这类矛盾。\n'
              '3. 台词清单与提示词同源：给出这一镜实际能听到的完整台词（按听到顺序），'
              '说话人只写提示词里明确出现的人名，认不出就留空；'
              '本镜没有人说话时给空数组，不能沿用旧台词或整场对白。\n'
              '4. 只输出 JSON：{"prompt":"完整提示词","dialogue":[{"character":"","text":""}],'
              '"summary":"一句话说明改了什么"}。'
              '视频和音频片段都要给 dialogue；图片片段不要输出 dialogue。',
        ),
        AiMessage.user(
          id: 'production_issue_usr',
          content:
              '镜头：${clip.title.trim().isEmpty ? '未命名' : clip.title}\n'
              '类型：${clip.kind} · ${clip.ratio} · ${clip.resolution}\n'
              '当前提示词：\n${clip.prompt.trim().isEmpty ? '（空）' : clip.prompt}\n'
              '当前台词：\n'
              '${lines.isEmpty ? '（无）' : lines.map((line) => '${line.character ?? '未标注'}：${line.text}').join('\n')}\n'
              '用户反馈的问题：\n${issue.content}',
        ),
      ], timeout: const Duration(seconds: 120));
      final fix = _parseFix(response);
      final applied = <String>[];
      String? regenerateNote;
      final fixedPrompt = fix.prompt.trim();
      final promptChanged =
          fixedPrompt.isNotEmpty && fixedPrompt != clip.prompt.trim();
      if (promptChanged) {
        _requireReferencesKept(clip.prompt, fixedPrompt);
        // 保存链路会校验提示词与引用，写不进去就算处理失败。
        await applyPrompt(clip, fixedPrompt);
        applied.add('提示词');
      }
      if (clip.kind != 'image' && fix.dialogue != null) {
        await dialogue.saveExtracted(
          clip.id,
          fix.dialogue!,
          source: ProductionDialogueService.sourceAi,
        );
        applied.add('台词');
      }
      if (applied.isEmpty) {
        await db.productionIssueDao.setStatus(
          issueId,
          statusFailed,
          result: '智能体没有给出可用修改：${fix.summary.isEmpty ? '未说明原因' : fix.summary}',
        );
        return;
      }
      // 只改文字不出片等于没修：提示词变了就按新提示词再提交一次生成。
      if (promptChanged && regenerate != null) {
        try {
          if (await regenerate()) {
            applied.add('重新生成');
          } else {
            regenerateNote = '提示词已修复，但重新生成没能提交，可在预览里手动点「重新生成」。';
          }
        } catch (error, stackTrace) {
          _log.error(
            'issue regenerate failed issue=$issueId',
            error: error,
            stackTrace: stackTrace,
          );
          regenerateNote = '提示词已修复，但重新生成提交失败：$error';
        }
      }
      final notes = [if (fix.summary.isNotEmpty) fix.summary, ?regenerateNote];
      await db.productionIssueDao.setStatus(
        issueId,
        statusResolved,
        result:
            '已更新${applied.join('、')}。\n\n'
            '${notes.isEmpty ? '处理完成，可在右侧提示词与台词面板核对。' : notes.join('\n\n')}',
      );
    } catch (error, stackTrace) {
      _log.error(
        'issue handling failed issue=$issueId',
        error: error,
        stackTrace: stackTrace,
      );
      await db.productionIssueDao.setStatus(
        issueId,
        statusFailed,
        result: '处理失败：$error',
      );
    }
  }

  /// 改写后的提示词必须保留原有的引用标签：丢掉标签会让生成时用不到参考素材。
  void _requireReferencesKept(String before, String after) {
    final originals = {
      for (final ref in StoryboardPrompt.parse(before).references) ref.inputId,
    };
    if (originals.isEmpty) {
      return;
    }
    final kept = {
      for (final ref in StoryboardPrompt.parse(after).references) ref.inputId,
    };
    if (originals.every(kept.contains)) {
      return;
    }
    throw StateError('智能体改写的提示词丢失了参考素材标签，已放弃写入。');
  }

  /// 宽松解析修复结果：模型偶尔带代码块或说明文字，取最外层的对象。
  ({String prompt, List<ProductionDialogueLine>? dialogue, String summary})
  _parseFix(String response) {
    final start = response.indexOf('{');
    final end = response.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw StateError('智能体没有返回修复结果');
    }
    final Object? decoded = jsonDecode(response.substring(start, end + 1));
    if (decoded is! Map) {
      throw StateError('智能体返回的修复结果格式不正确');
    }
    final lines = _parseDialogue(decoded['dialogue']);
    return (
      prompt: (decoded['prompt'] as String? ?? '').trim(),
      dialogue: lines,
      summary: (decoded['summary'] as String? ?? '').trim(),
    );
  }

  /// 修复后的台词；字段缺失表示不改台词，空数组表示这一镜没有台词。
  List<ProductionDialogueLine>? _parseDialogue(Object? raw) {
    if (raw is! List) {
      return null;
    }
    final lines = <ProductionDialogueLine>[];
    for (final item in raw) {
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
