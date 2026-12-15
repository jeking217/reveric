// 职责: 媒体资产页左侧图片标签快捷筛选的共享状态与各标签素材计数。
// 关联文件:
//   lib/desktop/widgets/sidebar/sections.dart
//   lib/desktop/features/asset/asset_library_view.dart
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/models/production/asset_attributes.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../database/daos/asset_dao.dart';
import '../models/production/asset_attributes.dart';
import 'novel_providers.dart';

/// 媒体资产页当前选中的图片标签；按作品隔离，离开页面后自动重置为全部。
final assetMediaTagFilterProvider = StateProvider.autoDispose
    .family<AssetMediaTag?, String>((ref, novelId) => null);

/// 指定作品下各图片标签的素材数量，供侧栏快捷筛选 chip 显示计数。
final assetMediaTagCountsProvider = StreamProvider.autoDispose
    .family<Map<AssetMediaTag, int>, String>(
      (ref, novelId) =>
          ref.watch(appDatabaseProvider).assetDao.watchImageTagCounts(novelId),
    );

/// 指定作品下全部图片素材数量（含未标记标签的图片），供「全部」筛选计数。
final assetImageCountProvider = StreamProvider.autoDispose.family<int, String>(
  (ref, novelId) => ref
      .watch(appDatabaseProvider)
      .assetDao
      .watchAssetCount(AssetQueryFilter(novelId: novelId, type: 'image')),
);
