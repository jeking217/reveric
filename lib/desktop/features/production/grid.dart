// 职责: 将同一制作画布的节点按内容顺序与类型平铺筛选，点击有结果的卡片直接预览、无结果时定位原节点。
// 关联文件:
//   lib/desktop/features/production/region.dart
//   lib/desktop/features/production/grid/card.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../../shared/components/reveric_filter_chip.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/theme/theme.dart';
import 'clip_preview.dart';
import 'grid/card.dart';
import 'support.dart' show previewProductionAsset, productionRun;
import 'task_status.dart';

String productionGridKind(CanvasNode node, ProductionClipRow? clip) =>
    clip?.sceneId != null
    ? 'segment'
    : clip?.characterId != null
    ? 'character'
    : clip?.locationId != null
    ? 'location'
    : clip?.itemId != null
    ? 'item'
    : node.type == canvasNodeTypeImage
    ? 'image'
    : node.type == canvasNodeTypeAudio
    ? 'audio'
    : node.type == canvasNodeTypeVideo
    ? 'video'
    : 'asset';

/// 列表卡片可直接预览的结果资产；软删、文件缺失或非媒体类型时返回 null，
/// 卡片退回「进入画布」，不在列表里开空窗。
String? productionPreviewAssetId(
  CanvasNode node,
  ProductionClipRow? clip,
  Map<String, AssetRow> assetsById,
) {
  final id = clip?.adoptedAssetId ?? node.mediaAssetId;
  if (id == null) {
    return null;
  }
  final asset = assetsById[id];
  if (asset == null || asset.path == null) {
    return null;
  }
  return switch (asset.type) {
    'image' || 'video' || 'audio' => id,
    _ => null,
  };
}

List<CanvasNode> sortProductionGrid(
  List<CanvasNode> nodes,
  Map<String, ProductionClipRow> clips,
  List<ProductionClipRow> segments,
) {
  const rank = {
    'segment': 0,
    'character': 1,
    'location': 2,
    'item': 3,
    'video': 4,
    'image': 5,
    'audio': 6,
    'asset': 7,
  };
  final positions = {
    for (var i = 0; i < segments.length; i++) segments[i].id: i,
  };
  return nodes.where((node) => node.type != canvasNodeTypeGroup).toList()
    ..sort((a, b) {
      final ka = productionGridKind(a, clips[a.clipId]),
          kb = productionGridKind(b, clips[b.clipId]);
      final order = rank[ka]!.compareTo(rank[kb]!);
      if (order != 0) {
        return order;
      }
      if (ka == 'segment') {
        return (positions[a.clipId] ?? segments.length).compareTo(
          positions[b.clipId] ?? segments.length,
        );
      }
      if (a.type == canvasNodeTypeStaging && b.type != canvasNodeTypeStaging) {
        return 1;
      }
      if (b.type == canvasNodeTypeStaging && a.type != canvasNodeTypeStaging) {
        return -1;
      }
      final time = a.createdAt.compareTo(b.createdAt);
      return time == 0 ? a.id.compareTo(b.id) : time;
    });
}

/// 列表顶部的场次分组标签：id 与显示名由宿主按当前集算好。
typedef ProductionSceneTag = ({String id, String label});

class ProductionNodeGrid extends HookWidget {
  const ProductionNodeGrid({
    super.key,
    required this.service,
    required this.canvasId,
    required this.segments,
    required this.onOpen,
    this.taskActions,
    this.sceneTags = const [],
    this.selectedSceneId,
    this.onSelectScene,
  });
  final ProductionCanvasService service;
  final String canvasId;
  final List<ProductionClipRow> segments;
  final ValueChanged<CanvasNode> onOpen;
  final ProductionTaskActions? taskActions;

  /// 当前集的场次分组；为空时不显示分组标签。
  final List<ProductionSceneTag> sceneTags;

  /// 左栏当前选中的场次，变化时列表自动切到这一场。
  final String? selectedSceneId;
  final ValueChanged<String>? onSelectScene;
  @override
  Widget build(BuildContext context) {
    final nodes = useStream(
      useMemoized(() => service.db.canvasDao.watchNodesByCanvas(canvasId), [
        service,
        canvasId,
      ]),
    );
    final clips = useStream(
      useMemoized(() => service.db.select(service.db.productionClips).watch(), [
        service,
      ]),
    );
    final edges = useStream(
      useMemoized(
        () => service.watchContent(canvasId).map((content) => content.edges),
        [service, canvasId],
      ),
    );
    // 预览判据用素材行：节点和片段只记资产 id，文件在素材表里。
    final assets = useStream(
      useMemoized(
        () => service.library.database.assetDao.watchAssets(
          novelId: service.novelId,
        ),
        [service],
      ),
    );
    final assetsById = {
      for (final asset in assets.data ?? <AssetRow>[]) asset.id: asset,
    };
    // 列表默认展示分镜；分镜标签排在最前面，其余类别按人物/地点/图鉴/视频/图片/音频排列。
    final filter = useState('segment');
    // null = 全部场次；只影响「分镜」类别。
    final sceneFilter = useState<String?>(null);
    final lastScene = useRef(selectedSceneId);
    useEffect(() {
      final sceneId = selectedSceneId;
      if (sceneId == null || sceneId == lastScene.value) {
        return null;
      }
      lastScene.value = sceneId;
      // 左栏点场次：直接切到该场的分镜，等价于在这里点分组标签。
      sceneFilter.value = sceneId;
      filter.value = 'segment';
      return null;
    }, [selectedSceneId]);
    final byId = {
      for (final clip in clips.data ?? <ProductionClipRow>[]) clip.id: clip,
    };
    // 场次节点只给画布定位场次，不作为列表条目。
    final sorted = sortProductionGrid(
      [
        for (final n in nodes.data ?? <CanvasNode>[])
          if (n.type != canvasNodeTypeScene) n,
      ],
      byId,
      segments,
    );
    String? sceneOf(CanvasNode node) => byId[node.clipId]?.sceneId;
    final segmentCounts = <String, int>{};
    for (final node in sorted) {
      if (productionGridKind(node, byId[node.clipId]) != 'segment') {
        continue;
      }
      final sceneId = sceneOf(node);
      if (sceneId == null) {
        continue;
      }
      segmentCounts.update(sceneId, (count) => count + 1, ifAbsent: () => 1);
    }
    final sceneTags = [
      for (final tag in this.sceneTags)
        if (segmentCounts[tag.id] != null) tag,
    ];
    // 切集后旧的场次过滤不再存在，按「全部场次」处理。
    final activeScene = sceneTags.any((tag) => tag.id == sceneFilter.value)
        ? sceneFilter.value
        : null;
    final visible = sorted.where((n) {
      final kind = productionGridKind(n, byId[n.clipId]);
      if (kind != filter.value) {
        return false;
      }
      return activeScene == null ||
          kind != 'segment' ||
          sceneOf(n) == activeScene;
    }).toList();
    // 预览窗口按这份顺序做上一个/下一个：所有片段都进，没生成结果的也能打开。
    final previewTargets = <ProductionPreviewTarget>[];
    final previewIndexByNode = <String, int>{};
    for (final node in visible) {
      final clip = byId[node.clipId];
      if (clip == null) {
        continue;
      }
      previewIndexByNode[node.id] = previewTargets.length;
      previewTargets.add((
        node: node,
        clip: clip,
        assetId: productionPreviewAssetId(node, clip, assetsById),
      ));
    }
    final filters = {
      'segment': LocaleKeys.productionAddSegment,
      'character': LocaleKeys.productionCharacter,
      'location': LocaleKeys.productionLocation,
      'item': LocaleKeys.workspaceSidebarCompendium,
      'video': LocaleKeys.productionVideoTag,
      'image': LocaleKeys.mediaImages,
      'audio': LocaleKeys.mediaAudio,
    };
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(RevericSpacing.lg),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: RevericSpacing.sm,
              runSpacing: RevericSpacing.sm,
              children: [
                for (final entry in filters.entries)
                  RevericFilterChip(
                    label: context.t(entry.value),
                    count: sorted
                        .where(
                          (n) =>
                              productionGridKind(n, byId[n.clipId]) ==
                              entry.key,
                        )
                        .length,
                    selected: filter.value == entry.key,
                    onTap: () => filter.value = entry.key,
                  ),
              ],
            ),
          ),
        ),
        if (filter.value == 'segment' && sceneTags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              RevericSpacing.lg,
              0,
              RevericSpacing.lg,
              RevericSpacing.lg,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    RevericFilterChip(
                      label: context.t(LocaleKeys.productionSceneAll),
                      count: sorted
                          .where(
                            (n) =>
                                productionGridKind(n, byId[n.clipId]) ==
                                'segment',
                          )
                          .length,
                      selected: activeScene == null,
                      onTap: () => sceneFilter.value = null,
                    ),
                    for (final tag in sceneTags) ...[
                      const SizedBox(width: RevericSpacing.sm),
                      RevericFilterChip(
                        label: tag.label,
                        count: segmentCounts[tag.id],
                        selected: activeScene == tag.id,
                        onTap: () {
                          sceneFilter.value = tag.id;
                          onSelectScene?.call(tag.id);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: nodes.hasError || clips.hasError
              ? Center(child: Text(context.t(LocaleKeys.productionFailed)))
              : GridView.builder(
                  padding: const EdgeInsets.all(RevericSpacing.lg),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 290,
                    mainAxisExtent: 236,
                    crossAxisSpacing: RevericSpacing.lg,
                    mainAxisSpacing: RevericSpacing.lg,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final node = visible[index];
                    final clip = byId[node.clipId];
                    final uses = (edges.data ?? <ProductionConnection>[])
                        .where((e) => e.sourceNodeId == node.id)
                        .length;
                    final rawTitle = clip?.title ?? node.title;
                    final ProductionGridEntry entry = (
                      node: node,
                      clip: clip,
                      title: rawTitle.isEmpty
                          ? context.t(filters[productionGridKind(node, clip)]!)
                          : rawTitle,
                      subtitle: clip == null
                          ? null
                          : clip.kind == 'audio'
                          ? (clip.modelId ?? '')
                          : '${clip.modelId ?? ''} · ${clip.ratio}${clip.kind == 'image' ? ' · ${clip.resolution}' : ''}',
                      uses: uses,
                      previewAssetId: productionPreviewAssetId(
                        node,
                        clip,
                        assetsById,
                      ),
                    );
                    // 有片段就走统一预览窗口（没结果也给空画面槽）；
                    // 直接引资产的节点退回普通媒体预览；都没有才只能进画布。
                    final previewIndex = previewIndexByNode[node.id];
                    final previewAssetId = entry.previewAssetId;
                    return ProductionGridCard(
                      service: service,
                      entry: entry,
                      taskActions: taskActions,
                      onOpen: () => onOpen(node),
                      onPreview: previewIndex != null
                          ? () => productionRun(
                              context,
                              () => previewProductionClip(
                                context,
                                service: service,
                                targets: previewTargets,
                                index: previewIndex,
                              ),
                            )
                          : previewAssetId == null
                          ? null
                          : () => productionRun(
                              context,
                              () => previewProductionAsset(
                                context,
                                service,
                                previewAssetId,
                              ),
                            ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
