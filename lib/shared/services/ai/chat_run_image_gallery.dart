// 职责: 回合收尾时把本次任务产出的图片快照成聊天图片汇总块的数据。
// 关联文件:
//   lib/shared/models/ai_message_block.dart
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/models/production/asset_content.dart
//   lib/shared/services/ai/chat_turn_runner.dart

import '../../database/app_database.dart';
import '../../models/ai_message_block.dart';
import '../../models/production/asset_content.dart';

/// 把「一次任务里生成的图片」整理成可渲染、可回放的快照块。
///
/// 生图链路可能经过 Codemode 批量调用、异步任务轮询等中间层，工具结果里
/// 并不总有资产 ID；因此这里按「回合时间窗 + 生成来源」从资产表取，
/// 与具体工具实现解耦。
class ChatRunImageGallery {
  const ChatRunImageGallery(this._database);

  final AppDatabase _database;

  /// 时间窗左侧回退量：资产入库与回合起点存在秒级取整差，留一点余量
  /// 才不会漏掉回合刚开始就入库的第一张图。
  static const _windowSlack = Duration(seconds: 2);

  /// [since] 为空表示没有可用的回合起点，直接返回 null（宁可不展示，也不全量兜底）。
  Future<AiImageGalleryBlock?> capture({
    required String blockId,
    required String novelId,
    required DateTime? since,
    DateTime? until,
  }) async {
    if (since == null || novelId.isEmpty) {
      return null;
    }
    final rows = await _database.assetDao.queryGeneratedImagesBetween(
      novelId: novelId,
      from: since.subtract(_windowSlack),
      until: until ?? DateTime.now(),
    );
    if (rows.isEmpty) {
      return null;
    }
    final items = <AiGalleryImageItem>[];
    for (final row in rows) {
      final content = row.content;
      final image = content is ImageAssetContent ? content : null;
      items.add(
        AiGalleryImageItem(
          assetId: row.id,
          name: row.name,
          path: row.path,
          width: image?.width,
          height: image?.height,
          bytes: image?.bytes,
          model: image?.generation?.model,
          prompt: image?.generation?.prompt,
          createdAt: row.createdAt.millisecondsSinceEpoch ~/ 1000,
        ),
      );
    }
    return AiImageGalleryBlock(id: blockId, items: items);
  }
}
