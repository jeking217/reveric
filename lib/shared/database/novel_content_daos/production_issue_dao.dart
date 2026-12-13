// 职责: 片段问题记录数据访问对象 — 提交问题、按片段订阅、写回处理状态与结论。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/production/issue_service.dart
// 遵循的 Rules:
//   .agents/rules/db-timestamps.md
//   .agents/rules/db-transactions.md

import 'package:drift/drift.dart';

import '../../utils/short_entity_id.dart';
import '../novel_content_database.dart';

part 'production_issue_dao.drift.dart';

@DriftAccessor(tables: [ProductionClipIssues])
class ProductionIssueDao extends DatabaseAccessor<NovelContentDatabase>
    with _$ProductionIssueDaoMixin {
  ProductionIssueDao(super.db);

  /// 按提交先后列出该片段的有效问题记录。
  Future<List<ProductionClipIssueRow>> issuesFor(String clipId) {
    return (select(productionClipIssues)
          ..where(
            (table) =>
                table.clipId.equals(clipId) &
                table.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([(table) => OrderingTerm.asc(table.createdAt)]))
        .get();
  }

  /// 预览面板按片段订阅，提交或处理完成时列表随之刷新。
  Stream<List<ProductionClipIssueRow>> watchFor(String clipId) {
    return (select(productionClipIssues)
          ..where(
            (table) =>
                table.clipId.equals(clipId) &
                table.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([(table) => OrderingTerm.asc(table.createdAt)]))
        .watch();
  }

  Future<ProductionClipIssueRow?> getById(String id) {
    return (select(productionClipIssues)..where(
          (table) =>
              table.id.equals(id) & table.deletedAt.equals(notDeletedSentinel),
        ))
        .getSingleOrNull();
  }

  /// 当前作品全部有效问题记录，按提交先后排列。
  ///
  /// 片段归属与场次由调用方按 `clip_id` 关联片段行，这里只读问题本身。
  Future<List<ProductionClipIssueRow>> allIssues() {
    return (select(productionClipIssues)
          ..where((table) => table.deletedAt.equals(notDeletedSentinel))
          ..orderBy([(table) => OrderingTerm.asc(table.createdAt)]))
        .get();
  }

  /// 新提交的问题：内容落库，状态由调用方给出（默认待处理）。
  Future<String> insertIssue(
    String clipId,
    String content, {
    String status = 'pending',
  }) async {
    final id = buildShortEntityId(ShortEntityIdType.productionIssue);
    await into(productionClipIssues).insert(
      ProductionClipIssuesCompanion.insert(
        id: id,
        clipId: clipId,
        content: Value(content),
        status: Value(status),
      ),
    );
    return id;
  }

  /// 只改状态，用于开始处理 / 失败这类中间态。
  Future<void> setStatus(String id, String status, {String? result}) {
    return (update(productionClipIssues)..where(
          (table) =>
              table.id.equals(id) & table.deletedAt.equals(notDeletedSentinel),
        ))
        .write(
          ProductionClipIssuesCompanion(
            status: Value(status),
            result: result == null ? const Value.absent() : Value(result),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }

  /// 智能体回写问题：只写传入的字段，内容与结论可一起更新。
  Future<void> updateIssue(
    String id, {
    String? content,
    String? status,
    String? result,
  }) {
    return (update(productionClipIssues)..where(
          (table) =>
              table.id.equals(id) & table.deletedAt.equals(notDeletedSentinel),
        ))
        .write(
          ProductionClipIssuesCompanion(
            content: content == null ? const Value.absent() : Value(content),
            status: status == null ? const Value.absent() : Value(status),
            result: result == null ? const Value.absent() : Value(result),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }
}
