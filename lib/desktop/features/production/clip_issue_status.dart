// 职责: 片段问题处理状态的文案与语义色 — 问题面板与详情弹窗共用。
// 关联文件:
//   lib/desktop/features/production/clip_issue_panel.dart
//   lib/desktop/features/production/clip_issue_dialog.dart
//   lib/shared/services/production/issue_service.dart
//   lib/shared/localization/locale_keys.dart
// 遵循的 Rules:
//   .agents/rules/i18n.md
import 'package:material_ui/material_ui.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/production/issue_service.dart';
import '../../../shared/theme/theme.dart';

({String label, Color color}) productionIssueStatusStyle(
  BuildContext context,
  String status,
) {
  final colors = RevericTheme.colorsOf(context);
  return switch (status) {
    ProductionIssueService.statusProcessing => (
      label: context.t(LocaleKeys.productionPreviewIssueProcessing),
      color: colors.accent,
    ),
    ProductionIssueService.statusResolved => (
      label: context.t(LocaleKeys.productionPreviewIssueResolved),
      color: colors.success,
    ),
    ProductionIssueService.statusFailed => (
      label: context.t(LocaleKeys.productionPreviewIssueFailed),
      color: colors.deletionBorder,
    ),
    _ => (
      label: context.t(LocaleKeys.productionPreviewIssuePending),
      color: colors.textMuted,
    ),
  };
}
