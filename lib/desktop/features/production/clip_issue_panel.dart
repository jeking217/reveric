// 职责: 片段预览底部的问题反馈与问题记录 — 保存只入库，提交同时驱动智能体处理，记录可删除。
// 关联文件:
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/desktop/features/production/clip_issue_dialog.dart
//   lib/shared/services/production/issue_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/dialog_feedback.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/ai_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/issue_service.dart';
import '../../../shared/theme/theme.dart';
import 'clip_issue_dialog.dart';
import 'clip_issue_status.dart';
import 'generate_submit.dart';
import 'support.dart' show productionRun;

/// 预览底部：左侧提交问题，右侧列出该片段的全部问题记录，两栏等宽。
///
/// 历史版本栏由预览窗口并排放在这个面板右边，按台词面板的宽度固定，
/// 右边界与上方台词面板对齐；问题反馈与记录分剩下的宽度。
/// 面板高度由预览窗口给定，问题记录列表在框内滚动。
class ProductionClipIssuePanel extends HookConsumerWidget {
  const ProductionClipIssuePanel({
    super.key,
    required this.service,
    required this.node,
    required this.clip,
  });
  final ProductionCanvasService service;
  final CanvasNode node;
  final ProductionClipRow clip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final issues = useStream(
      useMemoized(() => service.issues.watch(clip.id), [service, clip.id]),
    );
    final rows = issues.data ?? const <ProductionClipIssueRow>[];
    final controller = useTextEditingController();
    useListenable(controller);
    final submitting = useState(false);
    final aiClient = ref.watch(aiServiceAsyncProvider(null)).asData?.value;
    // 处理可能跑上一分多钟，预览那时也许已经关了：先把容器留下，
    // 重新生成就不依赖这一层 widget 还活着。
    final container = ProviderScope.containerOf(context, listen: false);

    // 智能体修复提示词走正常的画布保存链路：校验引用、记历史、刷新台词规则。
    Future<void> applyPromptFix(ProductionClipRow target, String prompt) {
      return service.saveDraft(
        nodeId: node.id,
        values: {...service.shots.snapshot(target), 'prompt': prompt},
        inputs: target.inputs,
        overlay: ref.read(
          workOverlayServiceProvider((
            path: service.db.contentDatabasePath,
            novelId: service.novelId,
          )),
        ),
      );
    }

    /// 修好提示词就按新提示词重新出片，结果进该片段的历史版本。
    Future<bool> regenerate() {
      return submitProductionGenerationDetached(
        container,
        // 预览还在就用它的 context 弹参考素材确认；关掉了就交给后台提交。
        context: context,
        service: service,
        nodeId: node.id,
        kind: node.type,
      );
    }

    /// 保存问题；[handleNow] 为 true 时紧接着让智能体立刻处理。
    Future<void> submit({required bool handleNow}) async {
      final text = controller.text.trim();
      if (text.isEmpty || submitting.value) {
        return;
      }
      submitting.value = true;
      try {
        String? issueId;
        await productionRun(context, () async {
          issueId = await service.issues.submit(clip.id, text);
        });
        final submittedId = issueId;
        if (submittedId == null) {
          return;
        }
        controller.clear();
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.success,
              child: Text(
                context.t(LocaleKeys.productionPreviewIssueSubmitted),
              ),
            ),
          ),
        );
        if (!handleNow) {
          return;
        }
        final client = aiClient;
        if (client == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: DialogToast(
                variant: DialogToastVariant.warning,
                child: Text(context.t(LocaleKeys.productionPreviewIssueNoAi)),
              ),
            ),
          );
          return;
        }
        // 问题已入库，处理在后台跑；状态与结果通过列表订阅回到界面。
        unawaited(
          service.issues.handle(
            submittedId,
            aiClient: client,
            applyPrompt: applyPromptFix,
            regenerate: regenerate,
          ),
        );
      } finally {
        if (context.mounted) {
          submitting.value = false;
        }
      }
    }

    void handle(ProductionClipIssueRow issue) {
      final client = aiClient;
      if (client == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.warning,
              child: Text(context.t(LocaleKeys.productionPreviewIssueNoAi)),
            ),
          ),
        );
        return;
      }
      // 状态先落成处理中，关掉预览也会继续跑完。
      unawaited(
        service.issues.handle(
          issue.id,
          aiClient: client,
          applyPrompt: applyPromptFix,
          regenerate: regenerate,
        ),
      );
    }

    void openDetail(ProductionClipIssueRow issue) {
      unawaited(
        showProductionIssueDetail(
          context,
          service: service,
          clip: clip,
          issueId: issue.id,
          onHandle: handle,
        ),
      );
    }

    /// 删掉一条不再需要的问题记录：只从列表里撤掉，片段与提示词都不动。
    Future<void> remove(ProductionClipIssueRow issue) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(context.t(LocaleKeys.productionPreviewIssueDeleteTitle)),
          content: Text(
            context.t(LocaleKeys.productionPreviewIssueDeleteDetail),
          ),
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
        await service.issues.remove(issue.id);
      });
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: DialogToast(
            variant: DialogToastVariant.success,
            child: Text(context.t(LocaleKeys.productionPreviewIssueDeleted)),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 反馈与记录等宽：两侧都靠内容撑，一宽一窄会显得记录表被挤在角落。
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SectionTitle(
                icon: RevericIcons.bug_beetle_outlined,
                label: context.t(LocaleKeys.productionPreviewIssueFeedback),
              ),
              const SizedBox(height: RevericSpacing.xs),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(RevericRadius.medium),
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 输入区自己撑满，底部留出按钮高度，文字不会被按钮压住。
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            RevericSpacing.sm,
                            RevericSpacing.xs,
                            RevericSpacing.sm,
                            36,
                          ),
                          child: TextField(
                            controller: controller,
                            maxLines: null,
                            expands: true,
                            textAlignVertical: TextAlignVertical.top,
                            style: typo.uiSmall,
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: context.t(
                                LocaleKeys.productionPreviewIssueFeedbackHint,
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 保存只入库等批量处理；提交入库后立刻让智能体处理。
                      Positioned(
                        right: RevericSpacing.xs,
                        bottom: RevericSpacing.xs,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: context.t(
                                LocaleKeys.productionPreviewIssueSaveHint,
                              ),
                              child: RevericButton.text(
                                label: context.t(
                                  LocaleKeys.productionPreviewIssueSave,
                                ),
                                size: RevericButtonSize.compact,
                                onPressed:
                                    controller.text.trim().isEmpty ||
                                        submitting.value
                                    ? null
                                    : () => submit(handleNow: false),
                              ),
                            ),
                            const SizedBox(width: RevericSpacing.xs),
                            Tooltip(
                              message: context.t(
                                LocaleKeys.productionPreviewIssueSubmitHint,
                              ),
                              child: RevericButton.primary(
                                icon: RevericIcons.arrow_upward_rounded,
                                label: context.t(
                                  LocaleKeys.productionPreviewIssueSubmit,
                                ),
                                size: RevericButtonSize.compact,
                                loading: submitting.value,
                                onPressed:
                                    controller.text.trim().isEmpty ||
                                        submitting.value
                                    ? null
                                    : () => submit(handleNow: true),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: RevericSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SectionTitle(
                icon: RevericIcons.clipboard_text,
                label: context.t(LocaleKeys.productionPreviewIssueRecords),
                trailing: rows.isEmpty ? null : '${rows.length}',
              ),
              const SizedBox(height: RevericSpacing.xs),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(RevericRadius.medium),
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  child: rows.isEmpty
                      ? Center(
                          child: Text(
                            context.t(LocaleKeys.productionPreviewIssueEmpty),
                            style: typo.uiTiny.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _IssueTableHeader(
                              indexLabel: context.t(
                                LocaleKeys.productionPreviewIssueIndex,
                              ),
                              summaryLabel: context.t(
                                LocaleKeys.productionPreviewIssueSummary,
                              ),
                              statusLabel: context.t(
                                LocaleKeys.productionPreviewIssueStatus,
                              ),
                              actionLabel: context.t(
                                LocaleKeys.productionPreviewIssueAction,
                              ),
                            ),
                            Divider(color: colors.borderSubtle, height: 1),
                            Expanded(
                              child: ListView.builder(
                                padding: EdgeInsets.zero,
                                itemCount: rows.length,
                                itemBuilder: (context, index) {
                                  final issue = rows[index];
                                  return _IssueRow(
                                    index: index,
                                    issue: issue,
                                    onTap: () => openDetail(issue),
                                    onHandle: () => handle(issue),
                                    onDelete: () => remove(issue),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 面板内的小标题：图标 + 标题 + 可选数量。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.label, this.trailing});
  final String icon;
  final String label;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      children: [
        RevericIcon(icon, size: 14, color: colors.textSecondary),
        const SizedBox(width: RevericSpacing.xs),
        Text(label, style: typo.uiSemibold),
        if (trailing case final text?) ...[
          const SizedBox(width: RevericSpacing.xs),
          Text(text, style: typo.uiTiny.copyWith(color: colors.textMuted)),
        ],
      ],
    );
  }
}

const double _indexWidth = 44;
const double _statusWidth = 60;

/// 操作列：处理 / 查看的文字按钮 + 删除图标，两者占一格，右侧对齐。
const double _actionWidth = 76;

class _IssueTableHeader extends StatelessWidget {
  const _IssueTableHeader({
    required this.indexLabel,
    required this.summaryLabel,
    required this.statusLabel,
    required this.actionLabel,
  });
  final String indexLabel;
  final String summaryLabel;
  final String statusLabel;
  final String actionLabel;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final style = RevericTheme.typographyOf(
      context,
    ).uiTiny.copyWith(color: colors.textMuted);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.sm,
        vertical: RevericSpacing.xs,
      ),
      child: Row(
        children: [
          SizedBox(
            width: _indexWidth,
            child: Text(indexLabel, style: style),
          ),
          Expanded(child: Text(summaryLabel, style: style)),
          SizedBox(
            width: _statusWidth,
            child: Text(statusLabel, style: style),
          ),
          SizedBox(
            width: _actionWidth,
            child: Text(actionLabel, style: style, textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}

/// 单条问题：整行可点开详情，右侧是处理 / 查看入口与删除。
class _IssueRow extends StatelessWidget {
  const _IssueRow({
    required this.index,
    required this.issue,
    required this.onTap,
    required this.onHandle,
    required this.onDelete,
  });
  final int index;
  final ProductionClipIssueRow issue;
  final VoidCallback onTap;
  final VoidCallback onHandle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final status = productionIssueStatusStyle(context, issue.status);
    final processing = issue.status == ProductionIssueService.statusProcessing;
    final handled = issue.status == ProductionIssueService.statusResolved;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.sm,
          vertical: RevericSpacing.xs,
        ),
        child: Row(
          children: [
            SizedBox(
              width: _indexWidth,
              child: Text(
                '${index + 1}',
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ),
            Expanded(
              child: Text(
                issue.content,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiSmall,
              ),
            ),
            SizedBox(
              width: _statusWidth,
              child: Text(
                status.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.uiTiny.copyWith(color: status.color),
              ),
            ),
            SizedBox(
              width: _actionWidth,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (processing)
                    const SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.6),
                    )
                  else
                    TextButton(
                      onPressed: handled ? onTap : onHandle,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 24),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        context.t(
                          handled
                              ? LocaleKeys.productionPreviewIssueView
                              : LocaleKeys.productionPreviewIssueHandle,
                        ),
                        style: typo.uiTiny.copyWith(
                          color: handled ? colors.textSecondary : colors.accent,
                        ),
                      ),
                    ),
                  const SizedBox(width: RevericSpacing.xxs),
                  // 处理中的记录不给删：智能体还等着把结论写回这一行。
                  Tooltip(
                    message: context.t(
                      processing
                          ? LocaleKeys.productionPreviewIssueDeleteBusy
                          : LocaleKeys.productionPreviewIssueDeleteHint,
                    ),
                    child: InkWell(
                      onTap: processing ? null : onDelete,
                      borderRadius: BorderRadius.circular(RevericRadius.small),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: RevericIcon(
                          RevericIcons.delete_outline,
                          size: 14,
                          color: processing
                              ? colors.textMuted
                              : colors.textSubtle,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
