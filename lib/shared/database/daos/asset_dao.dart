// 职责: 校验、去重查询与软删除统一媒体资产，提供按作品及类型筛选的资产流。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/database/daos/image_asset_dao.dart
//   lib/shared/services/ai/video/task_service.dart

import 'package:collection/collection.dart';
import 'package:drift/drift.dart';

import '../../logger/app_logger.dart';
import '../../models/production/asset_attributes.dart';
import '../../models/production/asset_content.dart';
import '../../models/production/builtin_voices.dart';
import '../app_database.dart';

part 'asset_dao.drift.dart';

final _log = AppLogger.forModule('AssetDao');

/// 统一媒体资产查询条件，供全局与作品级资产库共享。
class AssetQueryFilter {
  const AssetQueryFilter({
    this.novelId,
    this.includeShared = false,
    this.sharedOnly = false,
    this.type,
    this.mediaTag,
    this.inLibraryOnly = false,
    this.favoriteOnly = false,
    this.searchQuery = '',
    this.searchMatchIds = const [],
  });

  /// 非空时限定该作品资产；与 [includeShared] 配合可同时含共享资产。
  final String? novelId;

  /// 当 [novelId] 非空时是否一并包含 `novelId == null` 的共享资产。
  final bool includeShared;

  /// 仅列出 `novelId == null` 的全局共享资产。
  final bool sharedOnly;

  /// `image` / `video` / `audio`，为空时不限类型。
  final String? type;

  /// 图片素材的标签筛选（存储于 `metadata_json.attributes.tag`），为空时不限。
  final AssetMediaTag? mediaTag;

  final bool inLibraryOnly;
  final bool favoriteOnly;
  final String searchQuery;

  /// 在界面上按译名匹配的资产 ID，仍需满足其他筛选条件。
  final List<String> searchMatchIds;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AssetQueryFilter &&
          novelId == other.novelId &&
          includeShared == other.includeShared &&
          sharedOnly == other.sharedOnly &&
          type == other.type &&
          mediaTag == other.mediaTag &&
          inLibraryOnly == other.inLibraryOnly &&
          favoriteOnly == other.favoriteOnly &&
          searchQuery == other.searchQuery &&
          const ListEquality<String>().equals(
            searchMatchIds,
            other.searchMatchIds,
          );

  @override
  int get hashCode => Object.hash(
    novelId,
    includeShared,
    sharedOnly,
    type,
    mediaTag,
    inLibraryOnly,
    favoriteOnly,
    searchQuery,
    Object.hashAll(searchMatchIds),
  );
}

class _AssetSearchExpression extends Expression<bool> {
  const _AssetSearchExpression(
    this.nameColumn,
    this.contentColumn,
    this.pattern,
  );

  final Expression<String> nameColumn;
  final Expression<String> contentColumn;
  final String pattern;

  @override
  void writeInto(GenerationContext context) {
    context.buffer.write('(LOWER(');
    nameColumn.writeInto(context);
    context.buffer.write(') LIKE ');
    Variable.withString(pattern).writeInto(context);
    context.buffer.write(r" ESCAPE '\' OR LOWER(COALESCE(");
    contentColumn.writeInto(context);
    context.buffer.write(", '')) LIKE ");
    Variable.withString(pattern).writeInto(context);
    context.buffer.write(r" ESCAPE '\')");
  }
}

@DriftAccessor(tables: [Assets])
class AssetDao extends DatabaseAccessor<AppDatabase> with _$AssetDaoMixin {
  AssetDao(super.db);

  Expression<bool> _filterPredicate($AssetsTable t, AssetQueryFilter filter) {
    Expression<bool> predicate =
        t.deletedAt.equals(notDeletedSentinel) &
        t.type.isIn(fileAssetTypes) &
        t.path.isNotNull();
    if (filter.sharedOnly) {
      predicate = predicate & t.novelId.isNull();
    } else if (filter.novelId != null) {
      predicate =
          predicate &
          (filter.includeShared
              ? (t.novelId.equals(filter.novelId!) | t.novelId.isNull())
              : t.novelId.equals(filter.novelId!));
    }
    if (filter.type != null) {
      predicate = predicate & t.type.equals(filter.type!);
    }
    final mediaTag = filter.mediaTag;
    if (mediaTag != null) {
      // 标签存放在 metadata_json.attributes.tag，只接受枚举名（纯字母），可直接内联。
      predicate =
          predicate &
          CustomExpression<bool>(
            "json_valid(metadata_json) = 1 AND "
            "json_extract(metadata_json, '\$.attributes.tag') = "
            "'${mediaTag.name}'",
          );
    }
    if (filter.inLibraryOnly) {
      predicate = predicate & t.inLibrary.equals(true);
    }
    if (filter.favoriteOnly) {
      predicate = predicate & t.favorite.equals(true);
    }
    final trimmed = filter.searchQuery.trim().toLowerCase();
    if (trimmed.isNotEmpty) {
      final escaped = trimmed
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      final pattern = '%$escaped%';
      Expression<bool> matches = _AssetSearchExpression(
        t.name,
        t.content,
        pattern,
      );
      if (filter.searchMatchIds.isNotEmpty) {
        matches = matches | t.id.isIn(filter.searchMatchIds);
      }
      predicate = predicate & matches;
    }
    return predicate;
  }

  /// 按条件实时监听分页资产列表（SQL 层过滤与 limit，避免全表拉取）。
  Stream<List<AssetRow>> watchFilteredAssets(
    AssetQueryFilter filter, {
    required int limit,
    int offset = 0,
  }) {
    final query = select(assets)
      ..where((t) => _filterPredicate(t, filter))
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ])
      ..limit(limit, offset: offset);
    return query.watch();
  }

  /// 按条件实时监听匹配的资产总数，用于展示统计和判断是否还有更多页。
  Stream<int> watchAssetCount(AssetQueryFilter filter) {
    final countExp = assets.id.count();
    final query = selectOnly(assets)
      ..addColumns([countExp])
      ..where(_filterPredicate(assets, filter));
    return query.watchSingle().map((row) => row.read(countExp) ?? 0);
  }

  /// 按条件一次性查询单页资产。
  Future<List<AssetRow>> queryFilteredPage(
    AssetQueryFilter filter, {
    required int limit,
    int offset = 0,
  }) {
    final query = select(assets)
      ..where((t) => _filterPredicate(t, filter))
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ])
      ..limit(limit, offset: offset);
    return query.get();
  }

  /// [inLibrary] 为 true 时只列用户收进素材库的资产。
  Stream<List<AssetRow>> watchAssets({
    String? novelId,
    String? type,
    bool inLibrary = false,
  }) {
    final query = select(assets)
      ..where((t) => t.deletedAt.equals(notDeletedSentinel))
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ]);
    if (novelId != null) {
      query.where((t) => t.novelId.equals(novelId) | t.novelId.isNull());
    }
    if (type != null) {
      query.where((t) => t.type.equals(type));
    }
    if (inLibrary) {
      query.where((t) => t.inLibrary.equals(true));
    }
    return query.watch();
  }

  /// 按图片标签统计指定作品下未删除图片素材的数量，供左侧快捷筛选显示计数。
  Stream<Map<AssetMediaTag, int>> watchImageTagCounts(String novelId) {
    final query = select(assets)
      ..where(
        (t) =>
            t.deletedAt.equals(notDeletedSentinel) &
            t.type.equals('image') &
            t.path.isNotNull() &
            t.novelId.equals(novelId),
      );
    return query.watch().map((rows) {
      final counts = <AssetMediaTag, int>{};
      for (final row in rows) {
        final tag = AssetAttributes.fromMetadata(row.metadataJson).tag;
        if (tag != null) {
          counts[tag] = (counts[tag] ?? 0) + 1;
        }
      }
      return counts;
    });
  }

  /// 作品自己最近入库的一张图片；画布没设封面时拿它当预览。不含跨作品共享资产。
  Stream<AssetRow?> watchLatestImage(String novelId) =>
      (select(assets)
            ..where(
              (t) =>
                  t.novelId.equals(novelId) &
                  t.type.equals('image') &
                  t.path.isNotNull() &
                  t.deletedAt.equals(notDeletedSentinel),
            )
            ..orderBy([
              (t) => OrderingTerm.desc(t.createdAt),
              (t) => OrderingTerm.desc(t.id),
            ])
            ..limit(1))
          .watchSingleOrNull();

  /// 单个资产；不存在或已软删除时为 null。
  Stream<AssetRow?> watchAsset(String id) =>
      (select(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .watchSingleOrNull();

  Future<AssetRow?> getAsset(String id) =>
      (select(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .getSingleOrNull();

  Future<void> insertAsset(AssetsCompanion asset) async {
    validate(asset);
    try {
      await into(assets).insert(asset);
    } catch (error, stack) {
      _log.error(
        '[DB] assets INSERT id=${asset.id.value}',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  /// 同一归属（作品或共享）内同字节的资产；给出 [purpose] 时只找该业务场景的那条。
  Future<AssetRow?> findByHash(
    String hash,
    String type,
    String? novelId, {
    String? purpose,
  }) =>
      (select(assets)
            ..where(
              (t) =>
                  t.sha256.equals(hash) &
                  t.type.equals(type) &
                  (novelId == null
                      ? t.novelId.isNull()
                      : t.novelId.equals(novelId)) &
                  (purpose == null
                      ? const Constant(true)
                      : t.purpose.equals(purpose)) &
                  t.deletedAt.equals(notDeletedSentinel),
            )
            ..limit(1))
          .getSingleOrNull();

  /// 同归属同类型里已有同名资产时，在扩展名前补「 (2)」「 (3)」…直到不重名。
  Future<String> uniqueName(String? novelId, String type, String name) async {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final extension = dot > 0 ? name.substring(dot) : '';
    final taken = {
      for (final row
          in await (selectOnly(assets)
                ..addColumns([assets.name])
                ..where(
                  (novelId == null
                          ? assets.novelId.isNull()
                          : assets.novelId.equals(novelId)) &
                      assets.type.equals(type) &
                      assets.deletedAt.equals(notDeletedSentinel),
                ))
              .get())
        row.read(assets.name),
    };
    var candidate = name;
    for (var n = 2; taken.contains(candidate); n++) {
      candidate = '$stem ($n)$extension';
    }
    return candidate;
  }

  Future<void> softDeleteAsset(String id) async {
    if (builtinVoiceByAssetId(id) != null) {
      throw StateError('Protected built-in asset cannot be deleted: $id');
    }
    try {
      await (update(assets)..where((t) => t.id.equals(id))).write(
        AssetsCompanion(
          deletedAt: Value(DateTime.now()),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE soft-delete id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<void> setFavorite(String id, bool favorite) async {
    try {
      await (update(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .write(
            AssetsCompanion(
              favorite: Value(favorite),
              updatedAt: Value(DateTime.now()),
            ),
          );
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE favorite id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  /// 合并写入图片素材的附加属性（标签 / 使用剧集 / 备注），保留元数据里的其它键。
  Future<void> setAttributes(String id, AssetAttributes attributes) async {
    final current = await getAsset(id);
    if (current == null) {
      throw StateError('Asset does not exist: $id');
    }
    final metadata = {
      ...?current.metadataJson,
      AssetAttributes.metadataKey: attributes.toJson(),
    };
    try {
      await (update(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .write(
            AssetsCompanion(
              metadataJson: Value(metadata),
              updatedAt: Value(DateTime.now()),
            ),
          );
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE attributes id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<void> setInLibrary(String id, bool inLibrary) async {
    if (!inLibrary && builtinVoiceByAssetId(id) != null) {
      throw StateError(
        'Protected built-in asset cannot be removed from library: $id',
      );
    }
    try {
      await (update(assets)..where(
            (t) => t.id.equals(id) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .write(
            AssetsCompanion(
              inLibrary: Value(inLibrary),
              updatedAt: Value(DateTime.now()),
            ),
          );
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE in_library id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<bool> shareInLibrary({
    required String id,
    required String sourceNovelId,
    required String sourcePath,
    required String sharedPath,
    required Set<String> movedPaths,
  }) async {
    try {
      final now = DateTime.now();
      final updated =
          await (update(assets)..where(
                (row) =>
                    row.id.equals(id) &
                    row.novelId.equals(sourceNovelId) &
                    row.path.equals(sourcePath) &
                    row.inLibrary.equals(true) &
                    row.deletedAt.equals(notDeletedSentinel),
              ))
              .write(
                AssetsCompanion(
                  novelId: const Value(null),
                  path: Value(sharedPath),
                  updatedAt: Value(now),
                ),
              );
      if (updated == 1 && movedPaths.isNotEmpty) {
        await (update(assets)..where(
              (row) => row.id.isNotValue(id) & row.path.isIn(movedPaths),
            ))
            .write(
              AssetsCompanion(path: Value(sharedPath), updatedAt: Value(now)),
            );
      }
      return updated == 1;
    } catch (error, stack) {
      _log.error(
        '[DB] assets UPDATE share id=$id',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  /// 导演台导出按操作落到固定路径，续跑时按路径找回已登记的资产。
  Future<AssetRow?> findByPath(String path) =>
      (select(assets)..where(
            (t) => t.path.equals(path) & t.deletedAt.equals(notDeletedSentinel),
          ))
          .getSingleOrNull();

  /// 指定时间窗内新入库的生成图片，按入库顺序升序返回。
  ///
  /// 供聊天回合收尾时归档「本次任务产出的图片」。只取生成来源，
  /// 避免把同窗内用户上传或引用的图片算进本次产出。
  Future<List<AssetRow>> queryGeneratedImagesBetween({
    required String novelId,
    required DateTime from,
    required DateTime until,
  }) {
    if (until.isBefore(from)) {
      return Future.value(const []);
    }
    return (select(assets)
          ..where(
            (t) =>
                t.type.equals('image') &
                t.source.equals('generated') &
                t.novelId.equals(novelId) &
                t.deletedAt.equals(notDeletedSentinel) &
                t.createdAt.isBiggerOrEqualValue(from) &
                t.createdAt.isSmallerOrEqualValue(until),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
  }

  static void validate(AssetsCompanion asset) {
    if (!asset.type.present || !fileAssetTypes.contains(asset.type.value)) {
      throw ArgumentError('Unsupported asset type');
    }
    if (!asset.path.present ||
        asset.path.value?.trim().isNotEmpty != true ||
        asset.content.value is! MediaAssetContent ||
        (asset.content.value as MediaAssetContent).mimeType
                ?.trim()
                .isNotEmpty !=
            true) {
      throw ArgumentError('Media assets require path and mime type');
    }
    final content = asset.content.value;
    if (content != null) {
      if (content.kind != asset.type.value) {
        throw ArgumentError('Asset content type mismatch');
      }
      AssetContent.fromJson(content.toJson());
    }
    if (asset.type.value != 'image' &&
        asset.batchId.present &&
        asset.batchId.value != null) {
      throw ArgumentError('Non-image assets cannot join an image batch');
    }
  }
}
