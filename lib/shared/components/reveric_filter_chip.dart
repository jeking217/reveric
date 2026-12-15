// 职责: 统一列表筛选项的可选计数、选中与禁用状态及平台触控区域。
// 关联文件:
//   lib/shared/entity_graph/entity_list_section.dart
//   lib/desktop/widgets/sidebar/sections.dart
//   lib/shared/theme/theme.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// [FilterChip] 内部最小内容高 32，[compact] 的密度扣掉 4 后的自然高度。
/// 外部再压高度时，按差值把文字上移回视觉中心。
const double _compactChipHeight = 30;

/// [compact] 模式左右内边距收窄，保证侧栏一行能排下四个带计数的类型标签。
const double _compactChipLabelPaddingH = 3;

/// 列表筛选 chip，支持无计数标签；选中态沿用 accent 实色。
///
/// [compact] 用于侧栏这类密度较高的面板：压缩上下内边距与点击密度，
/// 让一排筛选 chip 不会比列表内容还显眼。
class RevericFilterChip extends StatelessWidget {
  const RevericFilterChip({
    super.key,
    required this.label,
    this.count,
    required this.selected,
    required this.onTap,
    this.compact = false,
    this.height,
  });

  final String label;
  final int? count;
  final bool selected;
  final VoidCallback? onTap;
  final bool compact;

  /// 固定外框高度：桌面高密度面板（如侧栏筛选条）里压扁标签用。
  /// 移动端需要 48px 触控区，不要在移动布局传这个值。
  final double? height;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final mobile = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    final labelText = Text(count == null ? label : '$label $count');
    final chip = FilterChip(
      label: compact && height != null
          // 芯片底色按外部高度绘制，但文字仍按内部内容高排版，压矮后要手动居中。
          ? Transform.translate(
              offset: Offset(0, (height! - _compactChipHeight) / 2),
              child: labelText,
            )
          : labelText,
      selected: selected,
      onSelected: onTap == null ? null : (_) => onTap!(),
      showCheckmark: false,
      labelStyle: typo.uiTiny.copyWith(
        color: onTap == null
            ? colors.textSubtle
            : selected
            ? colors.onAccent
            : colors.textMuted,
      ),
      backgroundColor: colors.surface,
      selectedColor: colors.accent,
      disabledColor: colors.surfaceDim,
      side: BorderSide(
        color: selected && onTap != null ? colors.accent : colors.borderSubtle,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RevericRadius.pill),
      ),
      padding: EdgeInsets.symmetric(vertical: compact ? 0 : RevericSpacing.xxs),
      labelPadding: EdgeInsets.symmetric(
        horizontal: compact ? _compactChipLabelPaddingH : RevericSpacing.sm,
      ),
      materialTapTargetSize: mobile
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
      visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
    );
    return height == null ? chip : SizedBox(height: height, child: chip);
  }
}
