// 职责: 问题详情弹窗 — 查看问题原文、处理状态与智能体处理结论，并可再次处理。
// 关联文件:
//   lib/desktop/features/production/clip_issue_panel.dart
//   lib/shared/services/production/issue_service.dart
//   lib/shared/localization/locale_keys.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/issue_service.dart';
import '../../../shared/theme/theme.dart';
import 'clip_issue_status.dart';

/// 打开一条问题记录：内容与处理结论文本可选中复制，未处理时可直接处理。
Future<void> showProductionIssueDetail(
  BuildContext context, {
  required ProductionCanvasService service,
  required ProductionClipRow clip,
  required String issueId,
  required ValueChanged<ProductionClipIssueRow> onHandle,
}) {
  final screen = MediaQuery.sizeOf(context);
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      child: SizedBox(
        width: math.min(620, screen.width * 0.7),
        height: math.min(520, screen.height * 0.7),
        child: _IssueDetailBody(
          service: service,
          clip: clip,
          issueId: issueId,
          onHandle: onHandle,
        ),
      ),
    ),
  );
}

class _IssueDetailBody extends HookWidget {
  const _IssueDetailBody({
    required this.service,
    required this.clip,
    required this.issueId,
    required this.onHandle,
  });
  final ProductionCanvasService service;
  final ProductionClipRow clip;
  final String issueId;
  final ValueChanged<ProductionClipIssueRow> onHandle;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 订阅整段的问题列表：处理状态变化时弹窗里的结论立刻跟着更新。
    final issues = useStream(
      useMemoized(() => service.issues.watch(clip.id), [service, clip.id]),
    );
    final issue = (issues.data ?? const <ProductionClipIssueRow>[])
        .where((row) => row.id == issueId)
        .firstOrNull;
    if (issue == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final status = productionIssueStatusStyle(context, issue.status);
    final processing = issue.status == ProductionIssueService.statusProcessing;
    final result = issue.result.trim();
    return Padding(
      padding: const EdgeInsets.all(RevericSpacing.x2l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RevericIcon(
                RevericIcons.bug_beetle_outlined,
                size: 16,
                color: colors.textSecondary,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Text(
                context.t(LocaleKeys.productionPreviewIssueDetailTitle),
                style: typo.uiSemibold,
              ),
              const SizedBox(width: RevericSpacing.sm),
              Text(
                status.label,
                style: typo.uiTiny.copyWith(color: status.color),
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
          Text(
            context.t(LocaleKeys.productionPreviewIssueContent),
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.xs),
          _TextBox(child: SelectableText(issue.content, style: typo.uiSmall)),
          const SizedBox(height: RevericSpacing.md),
          Text(
            context.t(LocaleKeys.productionPreviewIssueResult),
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.xs),
          Expanded(
            child: _TextBox(
              child: result.isEmpty
                  ? Text(
                      context.t(LocaleKeys.productionPreviewIssueNoResult),
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    )
                  : SingleChildScrollView(
                      child: SelectableText(
                        result,
                        style: typo.uiSmall.copyWith(height: 1.7),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: RevericSpacing.md),
          Row(
            children: [
              if (processing) ...[
                const SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                ),
                const SizedBox(width: RevericSpacing.xs),
                Text(
                  context.t(LocaleKeys.productionPreviewIssueProcessing),
                  style: typo.uiTiny.copyWith(color: colors.accent),
                ),
              ],
              const Spacer(),
              RevericButton.secondary(
                label: context.t(LocaleKeys.commonClose),
                onPressed: () => Navigator.pop(context),
              ),
              const SizedBox(width: RevericSpacing.sm),
              RevericButton.primary(
                icon: RevericIcons.auto_awesome,
                label: context.t(
                  issue.status == ProductionIssueService.statusResolved
                      ? LocaleKeys.productionPreviewIssueRetry
                      : LocaleKeys.productionPreviewIssueHandle,
                ),
                size: RevericButtonSize.compact,
                onPressed: processing ? null : () => onHandle(issue),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TextBox extends StatelessWidget {
  const _TextBox({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.all(RevericSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Align(alignment: Alignment.topLeft, child: child),
    );
  }
}
