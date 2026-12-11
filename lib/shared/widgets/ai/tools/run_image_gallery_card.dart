// 职责: 回合图片汇总卡片 —— 展示本次任务产出的图片缩略图，点击进入双栏查看器。
// 关联文件:
//   lib/shared/models/ai_message_block.dart
//   lib/shared/widgets/ai/tools/run_image_gallery_viewer.dart
//   lib/shared/widgets/media_asset_image.dart
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/ai.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../models/ai_message_block.dart';
import '../../../theme/theme.dart';
import '../../media_asset_image.dart';
import 'run_image_gallery_viewer.dart';

/// 卡片内最多直接铺开的缩略图数量；超出部分用「+N」入口进入查看器。
const _maxPreviewTiles = 8;

/// 单张缩略图的宽高比；竖版出图裁切成 4:3 反而丢失主体，这里保留 1:1。
const _tileAspect = 1.0;

class AiRunImageGalleryCard extends StatefulWidget {
  const AiRunImageGalleryCard({
    super.key,
    required this.block,
    this.readOnly = false,
  });

  final AiImageGalleryBlock block;

  /// 历史回放（只读会话）时不允许触发生成相关操作；浏览能力保持一致。
  final bool readOnly;

  @override
  State<AiRunImageGalleryCard> createState() => _AiRunImageGalleryCardState();
}

class _AiRunImageGalleryCardState extends State<AiRunImageGalleryCard> {
  bool _expanded = true;

  AiImageGalleryBlock get _block => widget.block;

  void _openViewer(int index) {
    showRunImageGalleryViewer(
      context,
      items: _block.items,
      initialIndex: index,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final items = _block.items;
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }
    final hidden = items.length - _maxPreviewTiles;
    final visible = hidden > 0
        ? items.take(_maxPreviewTiles - 1).toList(growable: false)
        : items;
    final overflowCount = hidden > 0 ? hidden + 1 : 0;

    return Container(
      margin: const EdgeInsets.only(bottom: RevericSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(RevericRadius.large),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: RevericSpacing.md,
                vertical: RevericSpacing.sm,
              ),
              child: Row(
                children: [
                  RevericIcon(
                    RevericIcons.image_outlined,
                    size: 16,
                    color: colors.textMuted,
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Expanded(
                    child: Text(
                      context.t(
                        LocaleKeys.aiRunGalleryTitle,
                        namedArgs: {'count': '${items.length}'},
                      ),
                      style: typo.uiSemibold.copyWith(
                        color: colors.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  RevericButton.text(
                    label: context.t(LocaleKeys.aiRunGalleryViewAll),
                    onPressed: () => _openViewer(0),
                    size: RevericButtonSize.compact,
                  ),
                  RevericIcon(
                    _expanded
                        ? RevericIcons.expand_less_rounded
                        : RevericIcons.expand_more_rounded,
                    size: 18,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.md,
                0,
                RevericSpacing.md,
                RevericSpacing.md,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 520 ? 4 : 3;
                  final tileWidth =
                      (constraints.maxWidth -
                          RevericSpacing.sm * (columns - 1)) /
                      columns;
                  final entries = <Widget>[
                    for (final (index, item) in visible.indexed)
                      _ThumbTile(
                        width: tileWidth,
                        item: item,
                        onTap: () => _openViewer(index),
                      ),
                    if (overflowCount > 0)
                      _ThumbTile(
                        width: tileWidth,
                        item: items[_maxPreviewTiles - 1],
                        overflowCount: overflowCount,
                        onTap: () => _openViewer(_maxPreviewTiles - 1),
                      ),
                  ];
                  return Wrap(
                    spacing: RevericSpacing.sm,
                    runSpacing: RevericSpacing.sm,
                    children: entries,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _ThumbTile extends StatelessWidget {
  const _ThumbTile({
    required this.width,
    required this.item,
    required this.onTap,
    this.overflowCount = 0,
  });

  final double width;
  final AiGalleryImageItem item;
  final VoidCallback onTap;
  final int overflowCount;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return SizedBox(
      width: width,
      child: AspectRatio(
        aspectRatio: _tileAspect,
        child: Material(
          color: colors.surfaceDim,
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MediaAssetImage(
                  assetId: item.assetId,
                  fit: BoxFit.cover,
                  cacheWidth: (width * 3).round(),
                  placeholder: Center(
                    child: RevericIcon(
                      RevericIcons.broken_image_outlined,
                      size: 20,
                      color: colors.textSubtle,
                    ),
                  ),
                ),
                if (overflowCount > 0)
                  ColoredBox(
                    color: colors.canvas.withValues(alpha: 0.62),
                    child: Center(
                      child: Text(
                        '+$overflowCount',
                        style: typo.uiSemibold.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
