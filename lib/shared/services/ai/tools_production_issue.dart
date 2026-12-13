// 职责: 分镜问题记录的工具读写 — 让智能体发现用户标注的问题、回写处理状态与结论。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/production/issue_service.dart
//   lib/shared/database/novel_content_daos/production_issue_dao.dart
// 遵循的 Rules:
//   .agents/rules/ai-calling.md
//   .agents/rules/tools_path.md
part of 'tools.dart';

extension _ProductionIssueTools on _AiToolManagerScreenplayMixin {
  /// 界面里标注的问题落在 `production_clip_issues`，这里把它接进工具路径空间：
  /// 读列表先看 pending，处理时逐条改片段（`/clips/{id}`）再回写状态与结论。
  Future<Map<String, dynamic>> _executeProductionIssue(
    ParsedPath parsed,
    _ResourceOperation operation, {
    Map<String, dynamic> fields = const {},
  }) async {
    final db = _contentService.database;
    final dao = db.productionIssueDao;
    final canvasWork = _targetContentKind == contentKindCanvas;
    String pathFor(String issueId) =>
        '${canvasWork ? 'production/' : ''}issues/$issueId';

    Future<ProductionClipRow?> clipOf(String clipId) =>
        StoryboardService(db, contentKind: _targetContentKind).getShot(clipId);

    if (operation.tool == _ResourceTool.create) {
      final clipId = (fields['clip_id'] as String? ?? '').trim();
      final content = (fields['content'] as String? ?? '').trim();
      if (clipId.isEmpty || content.isEmpty) {
        return _resourceError(
          parsed.displayPath,
          ToolErrorCode.invalid_argument,
          'Creating an issue requires clip_id and content.',
          hint:
              'Read ${canvasWork ? 'production/' : ''}clips to get a clip_id.',
        );
      }
      if (await clipOf(clipId) == null) {
        return _resourceError(
          parsed.displayPath,
          ToolErrorCode.not_found,
          'Clip not found.',
        );
      }
      final status = (fields['status'] as String? ?? '').trim();
      final id = await dao.insertIssue(
        clipId,
        content,
        status: status.isEmpty ? ProductionIssueService.statusPending : status,
      );
      return {'ok': true, 'created': true, 'id': id, 'path': pathFor(id)};
    }

    if (operation.tool == _ResourceTool.write) {
      final issueId = parsed.locator('issue_id')!;
      if (await dao.getById(issueId) == null) {
        return _resourceError(
          parsed.displayPath,
          ToolErrorCode.not_found,
          'Issue not found.',
          hint:
              'Read ${canvasWork ? 'production/' : ''}issues?status=pending and copy an issue_id.',
        );
      }
      final status = (fields['status'] as String? ?? '').trim();
      if (status.isNotEmpty && !_issueStatuses.contains(status)) {
        return _resourceError(
          parsed.displayPath,
          ToolErrorCode.invalid_argument,
          'Unknown issue status: $status.',
          hint: 'Use one of ${_issueStatuses.join(', ')}.',
        );
      }
      final content = fields['content'] as String?;
      final result = fields['result'] as String?;
      if (status.isEmpty && content == null && result == null) {
        return _resourceError(
          parsed.displayPath,
          ToolErrorCode.invalid_argument,
          'Writing an issue requires status, result or content.',
        );
      }
      await dao.updateIssue(
        issueId,
        status: status.isEmpty ? null : status,
        content: content?.trim(),
        result: result?.trim(),
      );
      final updated = await dao.getById(issueId);
      return {
        'ok': true,
        'changed': true,
        'id': issueId,
        'path': pathFor(issueId),
        'status': updated?.status,
        'result': updated?.result,
      };
    }

    final clips = await (db.select(
      db.productionClips,
    )..where((table) => table.deletedAt.equals(notDeletedSentinel))).get();
    final clipsById = {for (final clip in clips) clip.id: clip};
    final entries = [
      for (final issue in await dao.allIssues())
        {
          'id': issue.id,
          'path': pathFor(issue.id),
          'clip_id': issue.clipId,
          'clip_title': clipsById[issue.clipId]?.title.trim() ?? '',
          'scene_id': clipsById[issue.clipId]?.sceneId,
          'episode_id': clipsById[issue.clipId]?.episodeId,
          'content': issue.content,
          'status': issue.status,
          'result': issue.result,
          'created_at': issue.createdAt.toUtc().toIso8601String(),
          'updated_at': issue.updatedAt.toUtc().toIso8601String(),
        },
    ];
    if (parsed.isResourceListing) {
      return _applyListingFilters(
        {'type': 'listing', 'entries': entries},
        {
          for (final entry in parsed.queryParameters.entries)
            if (entry.key != 'view') entry.key: entry.value,
        },
      );
    }
    final issueId = parsed.locator('issue_id')!;
    final entry = entries.where((value) => value['id'] == issueId).firstOrNull;
    if (entry == null) {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.not_found,
        'Issue not found.',
      );
    }
    return parsed.hasField ? {'value': entry[parsed.field]} : entry;
  }
}

const _issueStatuses = {
  ProductionIssueService.statusPending,
  ProductionIssueService.statusProcessing,
  ProductionIssueService.statusResolved,
  ProductionIssueService.statusFailed,
};
