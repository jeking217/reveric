// 职责: 片段台词数据访问对象 — 按片段读写台词，整体替换时按软删保留历史。
//
// 空内容的行是「这一段确认没有台词」的占位：重新提取出空结果时写一行空记录，
// 才能把「从没提取过」和「提取结果为空」区分开；读取方要跳过空内容行。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/production/dialogue_extractor.dart
// 遵循的 Rules:
//   .agents/rules/db-timestamps.md
//   .agents/rules/db-transactions.md

import 'package:drift/drift.dart';

import '../../models/production/dialogue.dart';
import '../../utils/short_entity_id.dart';
import '../novel_content_database.dart';

part 'production_dialogue_dao.drift.dart';

@DriftAccessor(tables: [ProductionClipDialogues])
class ProductionDialogueDao extends DatabaseAccessor<NovelContentDatabase>
    with _$ProductionDialogueDaoMixin {
  ProductionDialogueDao(super.db);

  /// 按片段内的先后顺序列出有效记录（含「确认无台词」占位行）。
  ///
  /// 占位行内容为空，调用方按 [ProductionClipDialogueRow.content] 是否为空区分。
  Future<List<ProductionClipDialogueRow>> linesFor(String clipId) {
    return (select(productionClipDialogues)
          ..where(
            (table) =>
                table.clipId.equals(clipId) &
                table.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([
            (table) => OrderingTerm.asc(table.sortOrder),
            (table) => OrderingTerm.asc(table.id),
          ]))
        .get();
  }

  /// 预览面板按片段订阅；台词提取完成时列表随之刷新。
  ///
  /// 与 [linesFor] 一样包含占位行：订阅方靠「有记录」判断这段是否提取过。
  Stream<List<ProductionClipDialogueRow>> watchFor(String clipId) {
    return (select(productionClipDialogues)
          ..where(
            (table) =>
                table.clipId.equals(clipId) &
                table.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([
            (table) => OrderingTerm.asc(table.sortOrder),
            (table) => OrderingTerm.asc(table.id),
          ]))
        .watch();
  }

  /// 用 [lines] 整体替换该片段的台词。
  ///
  /// 重新提取不是增量编辑，旧行直接软删，避免顺序与来源互相穿插。
  /// [lines] 为空且 [markEmpty] 为 true 时写一行空占位，记下「这一段确认没有台词」；
  /// 按提示词重算这类非明确结论传 false，只清记录，让场次对白兜底继续生效。
  Future<void> replaceFor(
    String clipId,
    List<ProductionDialogueLine> lines, {
    required String source,
    bool markEmpty = true,
  }) {
    return transaction(() async {
      final now = DateTime.now();
      await (update(productionClipDialogues)..where(
            (table) =>
                table.clipId.equals(clipId) &
                table.deletedAt.equals(notDeletedSentinel),
          ))
          .write(
            ProductionClipDialoguesCompanion(
              deletedAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      await batch((batch) {
        if (lines.isEmpty) {
          if (!markEmpty) {
            return;
          }
          // 空结果也要留一行：没有它，界面会退回去用场次对白兜底显示旧台词。
          batch.insert(
            productionClipDialogues,
            ProductionClipDialoguesCompanion.insert(
              id: buildShortEntityId(ShortEntityIdType.productionDialogue),
              clipId: clipId,
              sortOrder: const Value(0),
              speaker: const Value(''),
              content: const Value(''),
              source: Value(source),
            ),
          );
          return;
        }
        for (var index = 0; index < lines.length; index++) {
          final line = lines[index];
          batch.insert(
            productionClipDialogues,
            ProductionClipDialoguesCompanion.insert(
              id: buildShortEntityId(ShortEntityIdType.productionDialogue),
              clipId: clipId,
              sortOrder: Value(index),
              characterId: Value(line.characterId),
              speaker: Value(line.character ?? ''),
              content: Value(line.text),
              source: Value(source),
            ),
          );
        }
      });
    });
  }
}
