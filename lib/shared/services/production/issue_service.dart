// 职责: 片段问题记录的提交、订阅与智能体处理 — 先记录问题，处理时写回结论与状态。
// 关联文件:
//   lib/shared/database/novel_content_daos/production_issue_dao.dart
//   lib/shared/services/production/dialogue_service.dart
//   lib/desktop/features/production/clip_issue_panel.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/ai-calling.md
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_chat_models.dart';
import '../ai/chat.dart';
import 'dialogue_service.dart';

/// 问题处理流程
///
/// 1. 预览窗口提交问题只落库（pending），不触发任何处理，便于后期批量处理。
/// 2. 点「处理」把记录置为 processing，交给质检智能体读该片段内容给出结论，
///    完成后写回 resolved / failed 与 [ProductionClipIssueRow.result]。
/// 3. 记录只增不删，重新处理会覆盖上一次的结论。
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

  /// 让质检智能体处理一条问题：先置处理中，再写回结论。
  ///
  /// 后台调用，失败也写回 failed 说明，不向界面抛错；重复处理中的记录直接跳过。
  Future<void> handle(String issueId, {required AiClient aiClient}) async {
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
    try {
      final dialogue = await ProductionDialogueService(db).resolve(clip);
      final lines = dialogue
          .map((line) => '${line.character ?? '未标注'}：${line.text}')
          .join('\n');
      final response = await aiClient.chatCompletionDetached([
        AiMessage.system(
          id: 'production_issue_sys',
          content:
              '你是短剧分镜质检智能体。根据镜头信息与用户反馈的问题，判断问题出在哪，'
              '并给出可以直接执行的处理建议（改提示词、换参考、重生成、调台词等）。'
              '按「【问题定位】」「【处理建议】」两段输出纯文本，不要客套话，不要编造镜头里没有的信息。',
        ),
        AiMessage.user(
          id: 'production_issue_usr',
          content:
              '镜头：${clip.title.trim().isEmpty ? '未命名' : clip.title}\n'
              '类型：${clip.kind} · ${clip.ratio} · ${clip.resolution}\n'
              '提示词：\n${clip.prompt.trim().isEmpty ? '（空）' : clip.prompt}\n'
              '台词：\n${lines.isEmpty ? '（无）' : lines}\n'
              '用户反馈的问题：\n${issue.content}',
        ),
      ], timeout: const Duration(seconds: 90));
      final result = response.trim();
      if (result.isEmpty) {
        throw StateError('empty issue handling result');
      }
      await db.productionIssueDao.setStatus(
        issueId,
        statusResolved,
        result: result,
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
}
