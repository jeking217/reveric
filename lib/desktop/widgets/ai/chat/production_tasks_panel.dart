// 职责: 对话侧栏的「制作任务」面板 — 汇总本作品全部图片/视频/语音生成任务，可按状态与类型筛选、分页加载并预览已完成的结果。
// 关联文件:
//   lib/desktop/widgets/ai/chat/chat_side_panel.dart
//   lib/shared/database/daos/generation_task_dao.dart
//   lib/shared/components/reveric_badge.dart
//   lib/shared/components/reveric_filter_chip.dart
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/production/generate_submit.dart
//   lib/desktop/features/production/task_status.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/performance.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../shared/components/reveric_badge.dart';
import '../../../../shared/components/reveric_button.dart';
import '../../../../shared/components/reveric_filter_chip.dart';
import '../../../../shared/components/reveric_icon_button.dart';
import '../../../../shared/database/app_database.dart'
    show AssetRow, GenerationKind, GenerationTask, GenerationTaskStatus;
import '../../../../shared/database/novel_content_database.dart';
import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/providers/novel_providers.dart'
    show novelContentDatabaseProvider;
import '../../../../shared/providers/production_media.dart'
    show mediaLibraryServiceProvider;
import '../../../../shared/providers/storyboard.dart'
    show storyboardServiceProvider;
import '../../../../shared/services/production/canvas_service.dart';
import '../../../../shared/theme/theme.dart';
import '../../../features/production/clip_preview.dart';
import '../../../features/production/generate_submit.dart';
import '../../../features/production/node_card.dart' show ProductionAssetThumb;
import '../../../features/production/support.dart';
import '../../../features/production/task_status.dart';

/// 只在侧栏出现的任务口径：图片、视频、语音。转写属于加工，不算制作任务。
const _productionKinds = {
  GenerationKind.image,
  GenerationKind.video,
  GenerationKind.audio,
};

/// 一页 20 条：侧栏一屏放得下十来行，够翻两屏不显得空，也不至于一次读全量。
const _pageSize = 20;

/// 距底部还有两行左右时开始续页，滚动不会在末尾卡一下。
const _loadMoreThreshold = 160.0;

/// 侧栏筛选 chip 高度：默认紧凑 chip 还有 30px，任务列表头部要再压扁一些，
/// 给任务行留出更多空间。
const _filterChipHeight = 24.0;

/// 状态分组：未终结都算「进行中」（含待确认/需处理），失败组只装真正没出结果的。
enum _TaskFilter { all, active, done, failed }

/// 类型筛选：单选；不选就是全部类型，所以不需要「全部」这一项。
enum _TaskFilterKind { video, image, audio }

GenerationKind _kindOf(_TaskFilterKind kind) => switch (kind) {
  _TaskFilterKind.video => GenerationKind.video,
  _TaskFilterKind.image => GenerationKind.image,
  _TaskFilterKind.audio => GenerationKind.audio,
};

String _kindFilterLabelKey(_TaskFilterKind kind) => switch (kind) {
  _TaskFilterKind.video => LocaleKeys.productionVideoTag,
  _TaskFilterKind.image => LocaleKeys.mediaImages,
  _TaskFilterKind.audio => LocaleKeys.mediaAudio,
};

/// 只装「完成」的任务；其余筛选不加状态条件。
Set<GenerationTaskStatus>? _includedStatuses(_TaskFilter filter) =>
    switch (filter) {
      _TaskFilter.done => const {GenerationTaskStatus.completed},
      _TaskFilter.failed => const {
        GenerationTaskStatus.failed,
        GenerationTaskStatus.expired,
        GenerationTaskStatus.cancelled,
      },
      _TaskFilter.all || _TaskFilter.active => null,
    };

/// 进行中＝所有未终结状态，用排除法而不是穷举，新增状态不会被漏掉。
Set<GenerationTaskStatus>? _excludedStatuses(_TaskFilter filter) =>
    filter == _TaskFilter.active
    ? const {
        GenerationTaskStatus.completed,
        GenerationTaskStatus.failed,
        GenerationTaskStatus.cancelled,
        GenerationTaskStatus.expired,
      }
    : null;

bool _isDone(GenerationTask task) =>
    task.status == GenerationTaskStatus.completed;

bool _isFailed(GenerationTask task) => const {
  GenerationTaskStatus.failed,
  GenerationTaskStatus.expired,
  GenerationTaskStatus.cancelled,
}.contains(task.status);

/// 只有真跑坏或结果过期才值得重来；已取消是用户主动停的，再给重试入口只会误触。
bool _isRetryable(GenerationTask task) => const {
  GenerationTaskStatus.failed,
  GenerationTaskStatus.expired,
}.contains(task.status);

/// 缩略图与结果预览都靠这份资产路径，没有文件的任务不给预览入口。
bool _hasResultFile(GenerationTask task, Map<String, AssetRow> assetsById) {
  final assetId = task.resultAssetId;
  if (assetId == null) {
    return false;
  }
  return assetsById[assetId]?.path != null;
}

/// 提交时间统一带年份，跨年翻看时不用猜是哪一年的活。
String _timeLabel(DateTime? time) {
  if (time == null) {
    return '';
  }
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

class ChatProductionTasksPanel extends HookConsumerWidget {
  const ChatProductionTasksPanel({
    super.key,
    required this.novelId,
    this.databasePath,
  });

  final String novelId;

  /// 内容库路径。小说作品没有制作内容库时为 null，任务仍按作品列出但不带分镜信息。
  final String? databasePath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final path = databasePath;
    final library = ref.watch(mediaLibraryServiceProvider);
    final filter = useState(_TaskFilter.all);
    final kindFilter = useState<_TaskFilterKind?>(null);
    final limit = useState(_pageSize);

    // 换筛选条件就回到第一页，避免停在上一组条件的深页上。
    useEffect(() {
      limit.value = _pageSize;
      return null;
    }, [filter.value, kindFilter.value]);

    final kinds = kindFilter.value == null
        ? _productionKinds
        : {_kindOf(kindFilter.value!)};
    final dao = library.database.generationTaskDao;

    final tasks = useStream(
      useMemoized(
        () => dao.watchNovel(
          novelId,
          kinds: kinds,
          includeStatuses: _includedStatuses(filter.value),
          excludeStatuses: _excludedStatuses(filter.value),
          limit: limit.value,
        ),
        [dao, novelId, kindFilter.value, filter.value, limit.value],
      ),
      preserveState: true,
    );
    final total = useStream(
      useMemoized(
        () => dao.watchNovelCount(
          novelId,
          kinds: kinds,
          includeStatuses: _includedStatuses(filter.value),
          excludeStatuses: _excludedStatuses(filter.value),
        ),
        [dao, novelId, kindFilter.value, filter.value],
      ),
      preserveState: true,
    );
    // 「进行中」标签自带未终结任务数，口径与类型筛选一致，不受状态筛选影响。
    final activeCount = useStream(
      useMemoized(
        () => dao.watchNovelCount(
          novelId,
          kinds: kinds,
          excludeStatuses: _excludedStatuses(_TaskFilter.active),
        ),
        [dao, novelId, kindFilter.value],
      ),
      preserveState: true,
    );
    // 制作内容库按作品一份；路径为空时下面几条流都是空表。
    final db = path == null
        ? null
        : ref.watch(novelContentDatabaseProvider(path));
    final clips = useStream(
      useMemoized(
        () => db == null
            ? Stream.value(const <ProductionClipRow>[])
            : db.select(db.productionClips).watch(),
        [db],
      ),
      preserveState: true,
    );
    final episodes = useStream(
      useMemoized(
        () => db == null
            ? Stream.value(const <ScreenplayEpisodeRow>[])
            : db.select(db.screenplayEpisodes).watch(),
        [db],
      ),
      preserveState: true,
    );
    final nodes = useStream(
      useMemoized(
        () => db == null
            ? Stream.value(const <CanvasNode>[])
            : db.select(db.canvasNodes).watch(),
        [db],
      ),
      preserveState: true,
    );
    final assets = useStream(
      useMemoized(
        () => library.database.assetDao.watchAssets(novelId: novelId),
        [library, novelId],
      ),
      preserveState: true,
    );

    final shots = path == null
        ? null
        : ref.watch(storyboardServiceProvider(path, novelId: novelId));
    final service = useMemoized(
      () => shots == null
          ? null
          : ProductionCanvasService(shots, library, novelId),
      [shots, library, novelId],
    );

    final byClip = {
      for (final clip in clips.data ?? const <ProductionClipRow>[])
        clip.id: clip,
    };
    final nodeByClip = <String, CanvasNode>{
      for (final node in nodes.data ?? const <CanvasNode>[])
        if (node.clipId != null) node.clipId!: node,
    };
    final episodeNumbers = {
      for (final episode in episodes.data ?? const <ScreenplayEpisodeRow>[])
        episode.id: episode.episodeNumber,
    };
    final assetsById = {
      for (final asset in assets.data ?? const <AssetRow>[]) asset.id: asset,
    };

    final visible = tasks.data ?? const <GenerationTask>[];
    final totalCount = total.data ?? visible.length;
    final hasMore = visible.length < totalCount;

    // 预览窗按这份顺序做上一个/下一个：只装能真正打开文件的完成任务。
    final targets = <ProductionPreviewTarget>[];
    final indexByTask = <String, int>{};
    for (final task in visible) {
      if (!_isDone(task) || !_hasResultFile(task, assetsById)) {
        continue;
      }
      final clip = byClip[task.sourceId];
      final node = nodeByClip[task.sourceId];
      final assetId = task.resultAssetId;
      if (clip == null || node == null || assetId == null) {
        continue;
      }
      indexByTask[task.id] = targets.length;
      targets.add((node: node, clip: clip, assetId: assetId));
    }

    void openPreview(GenerationTask task) {
      final index = indexByTask[task.id];
      if (index == null || service == null) {
        return;
      }
      productionRun(
        context,
        () => previewProductionClip(
          context,
          service: service,
          targets: [...targets],
          index: index,
          // 点开的是一条具体结果，不跟随片段采用状态换素材。
          followAdopted: false,
        ),
      );
    }

    /// 失败任务的「重试」就是按片段当前的提示词与输入再提交一次生成，
    /// 与预览里的「重新生成」同一条链路，结果仍进该片段的结果列表。
    Future<void> retry(GenerationTask task) async {
      final node = nodeByClip[task.sourceId];
      if (node == null || service == null) {
        return;
      }
      await productionRun(
        context,
        () => submitProductionGeneration(
          context,
          service: service,
          nodeId: node.id,
          kind: node.type,
        ),
      );
    }

    Widget chip(_TaskFilter value, String key, {String? label}) {
      return RevericFilterChip(
        label: label ?? context.t(key),
        compact: true,
        height: _filterChipHeight,
        selected: filter.value == value,
        onTap: () => filter.value = value,
      );
    }

    Widget kindChip(_TaskFilterKind value) {
      final selected = kindFilter.value == value;
      return RevericFilterChip(
        label: context.t(_kindFilterLabelKey(value)),
        compact: true,
        height: _filterChipHeight,
        selected: selected,
        // 再点一次取消，取消即回到「所有类型」。
        onTap: () => kindFilter.value = selected ? null : value,
      );
    }

    // 有进行中的任务时把数量缀在标签后面（进行中/20），一眼看出还有多少在跑；
    // 没有就不加，回归单纯的「进行中」。
    final active = activeCount.data ?? 0;
    final activeLabel = active > 0
        ? '${context.t(LocaleKeys.productionTasksActive)}/$active'
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.lg,
            RevericSpacing.md,
            RevericSpacing.lg,
            RevericSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.productionTasksTitle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
              ),
              if (totalCount > 0)
                Text(
                  '$totalCount',
                  style: typo.uiTiny.copyWith(color: colors.textSubtle),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.lg,
            0,
            RevericSpacing.lg,
            RevericSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: RevericSpacing.xs,
                  runSpacing: RevericSpacing.xs,
                  children: [
                    chip(_TaskFilter.all, LocaleKeys.productionTasksAll),
                    chip(
                      _TaskFilter.active,
                      LocaleKeys.productionTasksActive,
                      label: activeLabel,
                    ),
                    chip(_TaskFilter.done, LocaleKeys.productionTasksDone),
                    chip(_TaskFilter.failed, LocaleKeys.productionTasksFailed),
                  ],
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              // 类型在右侧：不选任何一项就代表全部类型。
              Wrap(
                spacing: RevericSpacing.xs,
                runSpacing: RevericSpacing.xs,
                children: [
                  kindChip(_TaskFilterKind.video),
                  kindChip(_TaskFilterKind.image),
                  kindChip(_TaskFilterKind.audio),
                ],
              ),
            ],
          ),
        ),
        Divider(height: RevericSizes.dividerThickness, color: colors.border),
        Expanded(
          child: tasks.hasError
              ? _hint(context, context.t(LocaleKeys.productionFailed))
              : !tasks.hasData || !total.hasData
              ? const SizedBox.shrink()
              : visible.isEmpty
              ? _hint(context, context.t(LocaleKeys.productionTasksEmpty))
              : NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    // 只在上一页已经到齐时续页，避免一次滚动连加多页。
                    if (hasMore &&
                        visible.length >= limit.value &&
                        notification.metrics.extentAfter < _loadMoreThreshold) {
                      limit.value += _pageSize;
                    }
                    return false;
                  },
                  child: ListView.builder(
                    padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
                    itemCount: visible.length + (hasMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= visible.length) {
                        return _loadMore(
                          context,
                          () => limit.value += _pageSize,
                        );
                      }
                      final task = visible[index];
                      final clip = byClip[task.sourceId];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (index > 0) const _TaskRowDivider(),
                          _TaskRow(
                            key: ValueKey(task.id),
                            task: task,
                            clip: clip,
                            episodeNumber: clip == null
                                ? null
                                : episodeNumbers[clip.episodeId],
                            asset: task.resultAssetId == null
                                ? null
                                : assetsById[task.resultAssetId],
                            service: service,
                            onPreview: indexByTask.containsKey(task.id)
                                ? () => openPreview(task)
                                : null,
                            onRetry:
                                _isRetryable(task) &&
                                    nodeByClip.containsKey(task.sourceId)
                                ? () => retry(task)
                                : null,
                          ),
                        ],
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _loadMore(BuildContext context, VoidCallback onLoad) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
      child: Center(
        child: RevericButton.secondary(
          label: context.t(LocaleKeys.productionTasksLoadMore),
          size: RevericButtonSize.compact,
          onPressed: onLoad,
        ),
      ),
    );
  }

  Widget _hint(BuildContext context, String text) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      child: Align(
        alignment: Alignment.topLeft,
        child: Text(
          text,
          style: typo.uiSmall.copyWith(color: colors.textMuted),
        ),
      ),
    );
  }
}

/// 记录之间的浅色虚线：比实体分割线轻，但能把一屏任务分开。
class _TaskRowDivider extends StatelessWidget {
  const _TaskRowDivider();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
      child: SizedBox(
        height: RevericSizes.dividerThickness,
        width: double.infinity,
        child: CustomPaint(painter: _DashedLinePainter(colors.borderSubtle)),
      ),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter(this.color);

  final Color color;

  static const _dash = 3.0;
  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = size.height.clamp(1.0, 2.0)
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    var x = 0.0;
    while (x < size.width) {
      canvas.drawLine(
        Offset(x, y),
        Offset((x + _dash).clamp(0.0, size.width), y),
        paint,
      );
      x += _dash + _gap;
    }
  }

  @override
  bool shouldRepaint(_DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 一行任务：结果缩略图 / 类型字形 + 分镜名与状态 + 集号与提交时间 + 失败重试。
class _TaskRow extends HookWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.clip,
    required this.episodeNumber,
    required this.asset,
    required this.service,
    required this.onPreview,
    required this.onRetry,
  });

  final GenerationTask task;
  final ProductionClipRow? clip;
  final int? episodeNumber;
  final AssetRow? asset;
  final ProductionCanvasService? service;
  final VoidCallback? onPreview;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final hovered = useState(false);
    final done = _isDone(task);
    final failed = _isFailed(task);
    final statusColor = failed
        ? colors.error
        : done
        ? colors.additionBorder
        : colors.accent;
    final statusLabel = context.t(
      done
          ? LocaleKeys.productionTasksCompleted
          : productionTaskLabelKey(task.status.name),
    );
    final title = (clip?.title ?? '').trim();
    final kind = _kindLabel(context, task.kind);
    final meta = [
      if (episodeNumber != null)
        context.t(
          LocaleKeys.productionTasksEpisode,
          namedArgs: {'number': '$episodeNumber'},
        ),
      context.t(
        LocaleKeys.productionTasksSubmittedAt,
        namedArgs: {'time': _timeLabel(task.submittedAt ?? task.createdAt)},
      ),
    ].join(' · ');

    return MouseRegion(
      cursor: onPreview == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPreview,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.lg,
            vertical: RevericSpacing.sm,
          ),
          color: hovered.value && onPreview != null
              ? colors.surfaceContainerHigh
              : null,
          child: Row(
            // 状态徽标跟着标题行走：与两行文本居中的话会落到提交时间那一行。
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(RevericRadius.small),
                  child: ColoredBox(
                    color: colors.surfaceDim,
                    child: service != null && asset?.path != null
                        ? ProductionAssetThumb(service: service!, asset: asset)
                        : Center(
                            child: RevericIcon(
                              _kindIcon(task.kind),
                              size: 16,
                              color: colors.textMuted,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: title.isEmpty ? kind : '$kind · $title',
                      child: Text(
                        title.isEmpty
                            ? context.t(LocaleKeys.productionTasksUntitled)
                            : title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSmall.copyWith(color: colors.textPrimary),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiTiny.copyWith(color: colors.textSubtle),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: RevericSpacing.xs),
              // 状态竖排在右端：徽标在上，重试紧接着挂在徽标正下方，不与徽标并排。
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  RevericBadge(label: statusLabel, color: statusColor),
                  if (onRetry != null)
                    RevericIconButton(
                      icon: RevericIcons.arrow_clockwise,
                      tooltip: context.t(LocaleKeys.productionTasksRetry),
                      onPressed: onRetry,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _kindLabel(BuildContext context, GenerationKind kind) {
    return context.t(switch (kind) {
      GenerationKind.image => LocaleKeys.mediaImages,
      GenerationKind.video => LocaleKeys.productionVideoTag,
      GenerationKind.audio => LocaleKeys.mediaAudio,
      GenerationKind.transcription => LocaleKeys.productionTasksTranscription,
    });
  }

  static String _kindIcon(GenerationKind kind) {
    return switch (kind) {
      GenerationKind.image => RevericIcons.image_outlined,
      GenerationKind.video => RevericIcons.movie_outlined,
      _ => RevericIcons.music_notes,
    };
  }
}
