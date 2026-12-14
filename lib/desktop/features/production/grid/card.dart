// 职责: 列表视图的单张节点卡片 — 点击直接预览已采用的结果，悬停时给出进入画布的入口。
// 关联文件:
//   lib/desktop/features/production/grid.dart
//   lib/desktop/features/production/node_card.dart
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/production/task_status.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../../../shared/database/novel_content_database.dart';
import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/logger/app_logger.dart';
import '../../../../shared/services/production/canvas_service.dart';
import '../../../../shared/theme/theme.dart';
import '../node_card.dart';
import '../task_status.dart';

final _log = AppLogger.forModule('Production');

/// 列表条目：节点、所属片段、已解析的标题与副标题、被引用次数、可预览的结果资产。
typedef ProductionGridEntry = ({
  CanvasNode node,
  ProductionClipRow? clip,
  String title,
  String? subtitle,
  int uses,
  String? previewAssetId,
});

/// 列表卡片：有可预览结果时点击直接预览，没有结果时点击进入画布继续生成。
class ProductionGridCard extends HookWidget {
  const ProductionGridCard({
    super.key,
    required this.service,
    required this.entry,
    required this.onOpen,
    this.onPreview,
    this.taskActions,
  });
  final ProductionCanvasService service;
  final ProductionGridEntry entry;
  final VoidCallback onOpen;

  /// 有可预览结果时的入口；由列表统一传入，才能在同列表里前后切换。
  final VoidCallback? onPreview;
  final ProductionTaskActions? taskActions;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final hovered = useState(false);
    final node = entry.node;
    final clip = entry.clip;
    final assetId = entry.previewAssetId;
    // 只有「已采用结果的片段」才谈得上预览；其余一律进画布，不在这里开空窗。
    final previewable = assetId != null && onPreview != null;
    final radius = BorderRadius.circular(RevericRadius.large);
    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: Material(
        key: ValueKey('production-grid-${node.id}'),
        color: colors.surfaceContainerHigh,
        borderRadius: radius,
        child: InkWell(
          onTap: () {
            _log.debug(
              'grid card tap node=${node.id} clip=${clip?.id} '
              'asset=${assetId ?? 'none'} action=${previewable ? 'preview' : 'canvas'}',
            );
            if (previewable) {
              onPreview!();
              return;
            }
            onOpen();
          },
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      node.type == canvasNodeTypeStaging
                          ? Center(
                              child: RevericIcon(
                                RevericIcons.cube,
                                color: colors.textMuted,
                              ),
                            )
                          : ProductionAdoptedFrame(
                              service: service,
                              assetId:
                                  clip?.adoptedAssetId ?? node.mediaAssetId,
                              node: node.isGenerationNode ? node : null,
                            ),
                      // 有结果时悬停才让位给预览；还没结果的卡片常显「进入画布」，
                      // 免得点下去不知道会进画布还是弹东西。
                      if (hovered.value || !previewable)
                        Positioned(
                          right: RevericSpacing.xxs,
                          bottom: RevericSpacing.xxs,
                          child: _OpenCanvasAction(
                            tooltip: context.t(
                              LocaleKeys.productionOpenInCanvas,
                            ),
                            onTap: onOpen,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: RevericSpacing.sm),
                Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold,
                ),
                if (entry.subtitle case final subtitle?)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                Row(
                  children: [
                    if (clip != null)
                      Expanded(
                        child: ProductionTaskStatus(
                          shots: service.shots,
                          database: service.library.database,
                          novelId: service.novelId,
                          clipId: clip.id,
                          actions: taskActions,
                          compact: true,
                        ),
                      )
                    else
                      const Spacer(),
                    if (entry.uses > 0)
                      Row(
                        children: [
                          RevericIcon(
                            RevericIcons.flow_arrow,
                            size: 12,
                            color: colors.textMuted,
                          ),
                          Text('${entry.uses}', style: typo.uiTiny),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 画面角落的迷你动作：从列表进入画布。
class _OpenCanvasAction extends StatelessWidget {
  const _OpenCanvasAction({required this.tooltip, required this.onTap});
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final radius = BorderRadius.circular(RevericRadius.small);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: colors.surface.withValues(alpha: 0.9),
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            padding: const EdgeInsets.all(RevericSpacing.xs),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: colors.borderSubtle),
            ),
            child: RevericIcon(
              RevericIcons.flow_arrow,
              size: 14,
              color: colors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
