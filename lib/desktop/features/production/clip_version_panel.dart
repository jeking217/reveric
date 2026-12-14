// 职责: 预览窗口的「历史版本」栏 — 列出这一镜每次生成保留下来的结果，可切换采用或删除。
// 关联文件:
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/production/clip_issue_panel.dart
//   lib/shared/database/daos/generation_task_dao.dart
//   lib/shared/services/production/canvas_service.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/dialog_feedback.dart';
import '../../../shared/components/reveric_badge.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/database/app_database.dart'
    show GenerationTask, GenerationTaskStatus;
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/theme/theme.dart';
import 'node_card.dart' show ProductionAssetThumb;
import 'support.dart' show productionRun;

/// 一镜的历史版本：每次重新生成的结果都留在这里，采用哪一条由用户决定。
///
/// 列表只认「已完成且已保存结果」的任务；切走或删掉一条都不会影响其他版本。
/// 点一行就在当前预览窗口里换成这一条（[onPreview] 由预览窗口给），看完再决定
/// 要不要「采用」；正在看的那条会高亮，抬头给出「回到当前」。
class ProductionClipVersionPanel extends HookConsumerWidget {
  const ProductionClipVersionPanel({
    super.key,
    required this.service,
    required this.node,
    required this.clip,
    this.viewingAssetId,
    this.onPreview,
    this.onBackToCurrent,
  });
  final ProductionCanvasService service;
  final CanvasNode node;
  final ProductionClipRow clip;

  /// 预览窗口正在看的素材；与片段采用的素材不同时整栏提示「正在查看 V6」。
  final String? viewingAssetId;

  /// 点历史版本时换成这一条结果；为 null 时整行不可点。
  final void Function(String assetId, int version)? onPreview;

  /// 从历史版本回到片段采用的素材；为 null 时不给这个入口。
  final VoidCallback? onBackToCurrent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final dao = service.library.database.generationTaskDao;
    final tasks = useStream(
      useMemoized(
        () => dao.watchSource(
          novelId: service.novelId,
          sourceType: 'production_clip',
          sourceId: clip.id,
        ),
        [dao, service.novelId, clip.id],
      ),
    );
    // 采用状态以库里的片段行为准：这一栏自己点了「采用」要立刻换「当前」标记。
    final live = useStream(
      useMemoized(
        () => (service.db.select(
          service.db.productionClips,
        )..where((table) => table.id.equals(clip.id))).watchSingleOrNull(),
        [service, clip.id],
      ),
    );
    final adopted = live.data?.adoptedAssetId ?? clip.adoptedAssetId;
    final versions = [
      for (final task in tasks.data ?? const <GenerationTask>[])
        if (task.status == GenerationTaskStatus.completed &&
            task.resultAssetId != null)
          task,
    ];
    // 正在看的版本号：按列表位置倒着数，与行上的 Vn 一致；看的那条被删了就落空。
    int? viewingVersion;
    if (viewingAssetId != null) {
      for (var i = 0; i < versions.length; i++) {
        if (versions[i].resultAssetId == viewingAssetId) {
          viewingVersion = versions.length - i;
          break;
        }
      }
    }
    // 看的正好是采用的这条时不算「看历史版本」，不用提示回退。
    final reviewing = viewingVersion != null && viewingAssetId != adopted;

    Future<void> adopt(GenerationTask task) => productionRun(context, () async {
      await service.adoptGenerated(node.id, task.id);
    });

    Future<void> remove(GenerationTask task) async {
      final assetId = task.resultAssetId;
      if (assetId == null) {
        return;
      }
      if (assetId == adopted) {
        // 删掉正在用的版本会让片段指向空素材，先切到别的版本再删。
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.warning,
              child: Text(
                context.t(LocaleKeys.productionVersionsDeleteCurrent),
              ),
            ),
          ),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(context.t(LocaleKeys.productionVersionsDeleteTitle)),
          content: Text(context.t(LocaleKeys.productionVersionsDeleteDetail)),
          actions: [
            RevericButton.text(
              label: context.t(LocaleKeys.commonCancel),
              onPressed: () => Navigator.pop(dialogContext, false),
            ),
            RevericButton.primary(
              label: context.t(LocaleKeys.commonDelete),
              onPressed: () => Navigator.pop(dialogContext, true),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) {
        return;
      }
      await productionRun(context, () async {
        // 只从这一栏里撤掉：资产可能已被角色图集引用，文件留在素材库按需清理。
        await dao.softDelete(task.id);
      });
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: DialogToast(
            variant: DialogToastVariant.success,
            child: Text(context.t(LocaleKeys.productionVersionsDeleted)),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            RevericIcon(
              RevericIcons.history_rounded,
              size: 14,
              color: colors.textSecondary,
            ),
            const SizedBox(width: RevericSpacing.xs),
            Text(
              context.t(LocaleKeys.productionVersionsTitle),
              style: typo.uiSemibold,
            ),
            if (versions.isNotEmpty) ...[
              const SizedBox(width: RevericSpacing.xs),
              Text(
                '${versions.length}',
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ],
            // 抬头标出正在看哪一版，右侧给一键回到采用的素材。
            if (reviewing) ...[
              const SizedBox(width: RevericSpacing.xs),
              RevericBadge(
                label: context.t(
                  LocaleKeys.productionVersionsNumber,
                  namedArgs: {'number': '$viewingVersion'},
                ),
                color: colors.accentAmber,
              ),
            ],
            const Spacer(),
            if (reviewing && onBackToCurrent != null)
              RevericButton.text(
                label: context.t(LocaleKeys.productionVersionsBackToCurrent),
                size: RevericButtonSize.compact,
                onPressed: onBackToCurrent,
              ),
          ],
        ),
        const SizedBox(height: RevericSpacing.xs),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: versions.isEmpty
                ? Center(
                    child: Text(
                      context.t(LocaleKeys.productionVersionsEmpty),
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(
                      vertical: RevericSpacing.xxs,
                    ),
                    itemCount: versions.length,
                    separatorBuilder: (_, _) =>
                        Divider(color: colors.borderSubtle, height: 1),
                    itemBuilder: (context, index) {
                      final task = versions[index];
                      final assetId = task.resultAssetId!;
                      final current = assetId == adopted;
                      final preview = onPreview;
                      return _VersionRow(
                        key: ValueKey(task.id),
                        service: service,
                        task: task,
                        // 最新的一条排在最前面，版本号按生成先后从 V1 编起。
                        version: versions.length - index,
                        current: current,
                        viewing: assetId == viewingAssetId,
                        onOpen: preview == null
                            ? null
                            : () => preview(assetId, versions.length - index),
                        onAdopt: current ? null : () => adopt(task),
                        onDelete: () => remove(task),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

/// 一行历史版本：缩略图 + 版本号 + 完整时间 + 当前标记 + 采用/删除。
///
/// 整行可点：在预览窗口里换成这一条结果，不改变片段采用的素材。正在看的
/// 那条用选中底色标出来；右侧的「采用」与删除各自吃掉自己的点击。
class _VersionRow extends HookWidget {
  const _VersionRow({
    super.key,
    required this.service,
    required this.task,
    required this.version,
    required this.current,
    required this.viewing,
    required this.onOpen,
    required this.onAdopt,
    required this.onDelete,
  });
  final ProductionCanvasService service;
  final GenerationTask task;

  /// 从最新往前排的版本号：最早的一条是 V1。
  final int version;
  final bool current;

  /// 预览窗口现在放的就是这一条。
  final bool viewing;
  final VoidCallback? onOpen;
  final VoidCallback? onAdopt;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final hovered = useState(false);
    return MouseRegion(
      cursor: onOpen == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onTap: onOpen,
        behavior: HitTestBehavior.opaque,
        child: ColoredBox(
          color: viewing
              ? colors.selected
              : hovered.value && onOpen != null
              ? colors.surfaceDim
              : Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.xs,
              vertical: RevericSpacing.xxs,
            ),
            // 行高与图标按钮一致：「当前」徽标和「采用」按钮两种行才一样高。
            child: SizedBox(
              height: 32,
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 28,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(RevericRadius.small),
                      child: ColoredBox(
                        color: colors.surfaceDim,
                        child: ProductionAssetThumb(
                          service: service,
                          assetId: task.resultAssetId!,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Text(
                    context.t(
                      LocaleKeys.productionVersionsNumber,
                      namedArgs: {'number': '$version'},
                    ),
                    style: typo.uiTiny.copyWith(
                      color: viewing
                          ? colors.textPrimary
                          : colors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  // 完整时间不省略年份：跨天的版本靠它才认得出是哪一次生成。
                  Expanded(
                    child: Text(
                      _stamp(task.completedAt ?? task.createdAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiTiny.copyWith(color: colors.textSubtle),
                    ),
                  ),
                  if (current)
                    RevericBadge(
                      label: context.t(LocaleKeys.productionVersionsCurrent),
                      color: colors.accent,
                    )
                  else
                    RevericButton.text(
                      label: context.t(LocaleKeys.productionVersionsAdopt),
                      size: RevericButtonSize.compact,
                      onPressed: onAdopt,
                    ),
                  RevericIconButton(
                    icon: RevericIcons.delete_outline,
                    tooltip: context.t(LocaleKeys.productionVersionsDeleteHint),
                    onPressed: onDelete,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 版本时间：`yyyy-MM-dd HH:mm`，年份不省。
String _stamp(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
