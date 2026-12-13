// 职责: 对话侧栏的「制作任务」面板 — 汇总本作品全部图片/视频/语音生成任务，可按状态筛选并预览已完成的结果。
// 关联文件:
//   lib/desktop/widgets/ai/chat/chat_side_panel.dart
//   lib/shared/database/daos/generation_task_dao.dart
//   lib/desktop/features/production/clip_preview.dart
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

import '../../../../shared/components/reveric_filter_chip.dart';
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
import '../../../features/production/node_card.dart' show ProductionAssetThumb;
import '../../../features/production/support.dart';
import '../../../features/production/task_status.dart';

/// 只在侧栏出现的任务口径：图片、视频、语音。转写属于加工，不算制作任务。
const _productionKinds = {
  GenerationKind.image,
  GenerationKind.video,
  GenerationKind.audio,
};

/// 状态分组：未终结都算「进行中」（含待确认/需处理），失败组只装真正没出结果的。
enum _TaskFilter { all, active, done, failed }

bool _isDone(GenerationTask task) =>
    task.status == GenerationTaskStatus.completed;

bool _isFailed(GenerationTask task) => const {
  GenerationTaskStatus.failed,
  GenerationTaskStatus.expired,
  GenerationTaskStatus.cancelled,
}.contains(task.status);

bool _isActive(GenerationTask task) => !task.status.isTerminal;

/// 缩略图与结果预览都靠这份资产路径，没有文件的任务不给预览入口。
bool _hasResultFile(GenerationTask task, Map<String, AssetRow> assetsById) {
  final assetId = task.resultAssetId;
  if (assetId == null) {
    return false;
  }
  return assetsById[assetId]?.path != null;
}

String _timeLabel(DateTime? time) {
  if (time == null) {
    return '';
  }
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.month)}-${two(time.day)} '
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

    final tasks = useStream(
      useMemoized(
        () => library.database.generationTaskDao.watchNovel(
          novelId,
          kinds: _productionKinds,
        ),
        [library, novelId],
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

    final all = tasks.data ?? const <GenerationTask>[];
    final visible = switch (filter.value) {
      _TaskFilter.all => all,
      _TaskFilter.active => all.where(_isActive).toList(),
      _TaskFilter.done => all.where(_isDone).toList(),
      _TaskFilter.failed => all.where(_isFailed).toList(),
    };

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

    Widget chip(_TaskFilter value, String key) {
      return RevericFilterChip(
        label: context.t(key),
        selected: filter.value == value,
        onTap: () => filter.value = value,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.lg,
            RevericSpacing.md,
            RevericSpacing.sm,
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
              if (all.isNotEmpty)
                Text(
                  '${all.length}',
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
          child: Wrap(
            spacing: RevericSpacing.xs,
            runSpacing: RevericSpacing.xxs,
            children: [
              chip(_TaskFilter.all, LocaleKeys.productionTasksAll),
              chip(_TaskFilter.active, LocaleKeys.productionTasksActive),
              chip(_TaskFilter.done, LocaleKeys.productionTasksDone),
              chip(_TaskFilter.failed, LocaleKeys.productionTasksFailed),
            ],
          ),
        ),
        Divider(height: RevericSizes.dividerThickness, color: colors.border),
        Expanded(
          child: tasks.hasError
              ? _hint(context, context.t(LocaleKeys.productionFailed))
              : !tasks.hasData
              ? const SizedBox.shrink()
              : visible.isEmpty
              ? _hint(context, context.t(LocaleKeys.productionTasksEmpty))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    vertical: RevericSpacing.xxs,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final task = visible[index];
                    final clip = byClip[task.sourceId];
                    return _TaskRow(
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
                    );
                  },
                ),
        ),
      ],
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

/// 一行任务：结果缩略图 / 类型字形 + 分镜名 + 集号与时间 + 状态。
class _TaskRow extends HookWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.clip,
    required this.episodeNumber,
    required this.asset,
    required this.service,
    required this.onPreview,
  });

  final GenerationTask task;
  final ProductionClipRow? clip;
  final int? episodeNumber;
  final AssetRow? asset;
  final ProductionCanvasService? service;
  final VoidCallback? onPreview;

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
      if (done)
        context.t(
          LocaleKeys.productionTasksFinishedAt,
          namedArgs: {'time': _timeLabel(task.completedAt ?? task.createdAt)},
        )
      else
        context.t(
          LocaleKeys.productionTasksSubmittedAt,
          namedArgs: {'time': _timeLabel(task.createdAt)},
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
            vertical: RevericSpacing.xs,
          ),
          color: hovered.value && onPreview != null
              ? colors.surfaceContainerHigh
              : null,
          child: Row(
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
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: meta,
                            style: typo.uiTiny.copyWith(
                              color: colors.textSubtle,
                            ),
                          ),
                          TextSpan(
                            text: ' · ',
                            style: typo.uiTiny.copyWith(
                              color: colors.textSubtle,
                            ),
                          ),
                          TextSpan(
                            text: statusLabel,
                            style: typo.uiTiny.copyWith(color: statusColor),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (onPreview != null)
                Padding(
                  padding: const EdgeInsets.only(left: RevericSpacing.xxs),
                  child: RevericIcon(
                    RevericIcons.open_in_full_rounded,
                    size: 14,
                    color: hovered.value ? colors.accent : colors.textSubtle,
                  ),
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
