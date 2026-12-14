// 职责: 列表视图的单张节点卡片 — 点击一律先开预览（没有结果也给空画面槽），
//       缩略图右下角常显「在画布中打开」入口。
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

/// 列表卡片：点击先开这一条的预览窗口；缩略图右下角常显进入画布的入口。
///
/// 预览窗口对所有类别同一套布局与功能，没有生成结果时媒体区显示空画面槽，
/// 因此「点卡片」到哪儿不再取决于有没有结果，进入画布改由角落按钮明确触发。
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

  /// 预览入口；为 null（没有片段也没有可读素材）时点卡片才会进画布。
  final VoidCallback? onPreview;
  final ProductionTaskActions? taskActions;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final node = entry.node;
    final clip = entry.clip;
    final assetId = entry.previewAssetId;
    final previewable = onPreview != null;
    final radius = BorderRadius.circular(RevericRadius.large);
    return Material(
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
                            assetId: clip?.adoptedAssetId ?? node.mediaAssetId,
                            node: node.isGenerationNode ? node : null,
                          ),
                    // 点卡片只开预览，进画布改由这个角落按钮明确触发，常显。
                    Positioned(
                      right: RevericSpacing.xxs,
                      bottom: RevericSpacing.xxs,
                      child: _OpenCanvasAction(
                        tooltip: context.t(LocaleKeys.productionOpenInCanvas),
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
