// 职责: 放大只读查看片段台词 — 长台词窗内滚动，不提供编辑。
// 关联文件:
//   lib/desktop/features/production/clip_preview_panel.dart
//   lib/shared/models/production/dialogue.dart
//   lib/shared/localization/locale_keys.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/dialogue.dart';
import '../../../shared/theme/theme.dart';

/// 台词放大查看；台词是提取结果，这里只读。
Future<void> showProductionDialogueViewer(
  BuildContext context, {
  required List<ProductionDialogueLine> lines,
  required String sourceLabel,
}) {
  final screen = MediaQuery.sizeOf(context);
  return showDialog<void>(
    context: context,
    builder: (context) {
      final colors = RevericTheme.colorsOf(context);
      final typo = RevericTheme.typographyOf(context);
      return Dialog(
        child: SizedBox(
          width: math.min(760, screen.width * 0.7),
          height: math.min(560, screen.height * 0.7),
          child: Padding(
            padding: const EdgeInsets.all(RevericSpacing.x2l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    RevericIcon(
                      RevericIcons.format_quote,
                      size: 16,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(width: RevericSpacing.xs),
                    Text(
                      context.t(
                        LocaleKeys.productionPreviewDialogue,
                        namedArgs: {'count': '${lines.length}'},
                      ),
                      style: typo.uiSemibold,
                    ),
                    const SizedBox(width: RevericSpacing.sm),
                    Flexible(
                      child: Text(
                        sourceLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                      ),
                    ),
                    const Spacer(),
                    RevericIconButton(
                      icon: RevericIcons.close,
                      tooltip: context.t(LocaleKeys.commonClose),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: RevericSpacing.md),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(RevericRadius.medium),
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: ListView.separated(
                      padding: const EdgeInsets.all(RevericSpacing.md),
                      itemCount: lines.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: RevericSpacing.md),
                      itemBuilder: (context, index) {
                        final line = lines[index];
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 96,
                              child: Text(
                                line.character ??
                                    context.t(
                                      LocaleKeys
                                          .productionPreviewDialogueUnnamed,
                                    ),
                                style: typo.uiSmall.copyWith(
                                  color: line.character == null
                                      ? colors.textMuted
                                      : colors.accentWarm,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: RevericSpacing.sm),
                            Expanded(
                              child: Text(
                                '「${line.text}」',
                                style: typo.bodySmall.copyWith(height: 1.7),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: RevericSpacing.md),
                Align(
                  alignment: Alignment.centerRight,
                  child: RevericButton.secondary(
                    label: context.t(LocaleKeys.commonClose),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
