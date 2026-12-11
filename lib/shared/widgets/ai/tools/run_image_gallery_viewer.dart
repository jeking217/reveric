// 职责: 回合图片查看器 —— 左列表右大图逐个查看，另提供网格模式批量浏览与图片基本信息。
// 关联文件:
//   lib/shared/models/ai_message_block.dart
//   lib/shared/widgets/ai/tools/run_image_gallery_card.dart
//   lib/shared/widgets/media_asset_image.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/ai.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_icon_button.dart';
import '../../../components/reveric_segmented_control.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../models/ai_message_block.dart';
import '../../../theme/theme.dart';
import '../../media_asset_image.dart';

enum _ViewerMode { single, grid }

/// 打开图片查看器；[initialIndex] 越界时退到第一张。
Future<void> showRunImageGalleryViewer(
  BuildContext context, {
  required List<AiGalleryImageItem> items,
  int initialIndex = 0,
}) {
  if (items.isEmpty) {
    return Future.value();
  }
  return showDialog<void>(
    context: context,
    builder: (_) =>
        _RunImageGalleryViewer(items: items, initialIndex: initialIndex),
  );
}

class _RunImageGalleryViewer extends StatefulWidget {
  const _RunImageGalleryViewer({
    required this.items,
    required this.initialIndex,
  });

  final List<AiGalleryImageItem> items;
  final int initialIndex;

  @override
  State<_RunImageGalleryViewer> createState() => _RunImageGalleryViewerState();
}

class _RunImageGalleryViewerState extends State<_RunImageGalleryViewer> {
  late int _index = widget.initialIndex.clamp(0, widget.items.length - 1);
  _ViewerMode _mode = _ViewerMode.single;

  AiGalleryImageItem get _current => widget.items[_index];

  void _select(int index) {
    setState(() {
      _index = index.clamp(0, widget.items.length - 1);
      _mode = _ViewerMode.single;
    });
  }

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.items.length) {
      return;
    }
    _select(next);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _step(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(1120.0, screen.width - RevericSpacing.x6l * 2);
    final height = math.min(740.0, screen.height - RevericSpacing.x6l * 2);

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding: const EdgeInsets.all(RevericSpacing.x4l),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RevericRadius.x2l),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        height: height,
        child: Focus(
          autofocus: true,
          onKeyEvent: _handleKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context, colors, typo),
              Container(height: 1, color: colors.borderSubtle),
              Expanded(
                child: _mode == _ViewerMode.single
                    ? _buildSingle(context, colors, typo)
                    : _buildGrid(context, colors, typo),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        RevericSpacing.lg,
        RevericSpacing.lg,
        RevericSpacing.lg,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.t(
                LocaleKeys.aiRunGalleryTitle,
                namedArgs: {'count': '${widget.items.length}'},
              ),
              style: typo.uiSemibold.copyWith(color: colors.textPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
            width: 168,
            child: RevericSegmentedControl<_ViewerMode>(
              segments: [
                RevericSegment(
                  value: _ViewerMode.single,
                  label: context.t(LocaleKeys.aiRunGalleryModeSingle),
                ),
                RevericSegment(
                  value: _ViewerMode.grid,
                  label: context.t(LocaleKeys.aiRunGalleryModeGrid),
                ),
              ],
              selected: _mode,
              onChanged: (mode) => setState(() => _mode = mode),
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          RevericIconButton(
            icon: RevericIcons.close_rounded,
            tooltip: context.t(LocaleKeys.commonClose),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _buildSingle(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    // 窄屏（移动端）不留列表栏：两栏挤在一起谁都看不清，用网格模式批量浏览。
    final compact = MediaQuery.sizeOf(context).width < 820;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...[
          SizedBox(width: 236, child: _buildThumbList(context, colors, typo)),
          Container(width: 1, color: colors.borderSubtle),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _buildPreview(colors)),
              Container(height: 1, color: colors.borderSubtle),
              SizedBox(
                height: 214,
                child: _buildInfoPanel(context, colors, typo),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildThumbList(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return ListView.separated(
      padding: const EdgeInsets.all(RevericSpacing.sm),
      itemCount: widget.items.length,
      separatorBuilder: (_, _) => const SizedBox(height: RevericSpacing.xxs),
      itemBuilder: (context, index) {
        final item = widget.items[index];
        final selected = index == _index;
        return InkWell(
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          onTap: () => _select(index),
          child: Container(
            padding: const EdgeInsets.all(RevericSpacing.xs),
            decoration: BoxDecoration(
              color: selected ? colors.selected : Colors.transparent,
              borderRadius: BorderRadius.circular(RevericRadius.medium),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  height: 48,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(RevericRadius.small),
                    child: MediaAssetImage(
                      assetId: item.assetId,
                      fit: BoxFit.cover,
                      cacheWidth: 144,
                      placeholder: ColoredBox(color: colors.surfaceDim),
                    ),
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSmall.copyWith(
                          color: selected
                              ? colors.textPrimary
                              : colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _formatTime(item.createdAt),
                        style: typo.uiTiny.copyWith(color: colors.textSubtle),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPreview(RevericColors colors) {
    return ColoredBox(
      color: colors.surfaceDim,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.all(RevericSpacing.md),
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4,
              child: Center(
                child: MediaAssetImage(
                  key: ValueKey(_current.assetId),
                  assetId: _current.assetId,
                  fit: BoxFit.contain,
                  placeholder: Center(
                    child: RevericIcon(
                      RevericIcons.broken_image_outlined,
                      size: 40,
                      color: colors.textSubtle,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.items.length > 1) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: _navButton(
                icon: RevericIcons.keyboard_arrow_left,
                enabled: _index > 0,
                onPressed: () => _step(-1),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: _navButton(
                icon: RevericIcons.keyboard_arrow_right,
                enabled: _index < widget.items.length - 1,
                onPressed: () => _step(1),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _navButton({
    required String icon,
    required bool enabled,
    required VoidCallback onPressed,
  }) {
    final colors = RevericTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
      child: Material(
        color: colors.surface.withValues(alpha: 0.82),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          child: Padding(
            padding: const EdgeInsets.all(RevericSpacing.xs),
            child: RevericIcon(
              icon,
              size: 20,
              color: enabled ? colors.textPrimary : colors.textSubtle,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInfoPanel(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    final item = _current;
    final rows = <(String, String)>[
      (context.t(LocaleKeys.aiRunGalleryName), item.name),
      (
        context.t(LocaleKeys.aiRunGalleryDimensions),
        item.width != null && item.height != null
            ? '${item.width} × ${item.height}'
            : '—',
      ),
      (context.t(LocaleKeys.aiRunGalleryFileSize), _formatBytes(item.bytes)),
      (context.t(LocaleKeys.aiRunGalleryModel), item.model ?? '—'),
      (
        context.t(LocaleKeys.aiRunGalleryCreatedAt),
        _formatTime(item.createdAt),
      ),
      (context.t(LocaleKeys.aiRunGalleryPath), item.path ?? '—'),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        RevericSpacing.lg,
        RevericSpacing.x3l,
        RevericSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 72,
                    child: Text(
                      label,
                      style: typo.uiSmall.copyWith(color: colors.textSubtle),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      value,
                      style: typo.uiSmall.copyWith(color: colors.textPrimary),
                      maxLines: 2,
                    ),
                  ),
                  if (label == context.t(LocaleKeys.aiRunGalleryPath) &&
                      item.path != null)
                    RevericIconButton(
                      icon: RevericIcons.copy,
                      tooltip: context.t(LocaleKeys.commonCopy),
                      onPressed: () =>
                          Clipboard.setData(ClipboardData(text: item.path!)),
                    ),
                ],
              ),
            ),
          if (item.prompt != null && item.prompt!.trim().isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.xs),
            Text(
              context.t(LocaleKeys.aiRunGalleryPrompt),
              style: typo.uiSmall.copyWith(color: colors.textSubtle),
            ),
            const SizedBox(height: RevericSpacing.xxs),
            SelectableText(
              item.prompt!,
              style: typo.uiSmall.copyWith(color: colors.textSecondary),
              maxLines: 3,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGrid(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return GridView.builder(
      padding: const EdgeInsets.all(RevericSpacing.x3l),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 236,
        mainAxisSpacing: RevericSpacing.lg,
        crossAxisSpacing: RevericSpacing.lg,
        childAspectRatio: 0.78,
      ),
      itemCount: widget.items.length,
      itemBuilder: (context, index) {
        final item = widget.items[index];
        return InkWell(
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          onTap: () => _select(index),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(RevericRadius.medium),
                  child: MediaAssetImage(
                    assetId: item.assetId,
                    fit: BoxFit.cover,
                    cacheWidth: 480,
                    placeholder: ColoredBox(color: colors.surfaceDim),
                  ),
                ),
              ),
              const SizedBox(height: RevericSpacing.xs),
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiSmall.copyWith(color: colors.textSecondary),
              ),
              Text(
                _formatTime(item.createdAt),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiTiny.copyWith(color: colors.textSubtle),
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatTime(int seconds) {
    if (seconds <= 0) {
      return '—';
    }
    return DateFormat(
      'yyyy-MM-dd HH:mm',
    ).format(DateTime.fromMillisecondsSinceEpoch(seconds * 1000));
  }

  String _formatBytes(int? bytes) {
    if (bytes == null || bytes <= 0) {
      return '—';
    }
    if (bytes < 1024) {
      return '$bytes B';
    }
    final kb = bytes / 1024;
    if (kb < 1024) {
      return '${kb.toStringAsFixed(0)} KB';
    }
    return '${(kb / 1024).toStringAsFixed(1)} MB';
  }
}
