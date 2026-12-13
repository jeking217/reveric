// 职责: 片段台词数据访问对象 — 按片段读写台词，整体替换时按软删保留历史。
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

  /// 按片段内的先后顺序列出有效台词。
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
  Future<void> replaceFor(
    String clipId,
    List<ProductionDialogueLine> lines, {
    required String source,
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
      if (lines.isEmpty) {
        return;
      }
      await batch((batch) {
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
