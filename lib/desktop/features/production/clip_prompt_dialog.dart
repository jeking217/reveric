// 职责: 放大编辑片段提示词 — 与预览面板同一套引用标签编辑器，可还原到初始文本。
// 关联文件:
//   lib/desktop/features/production/clip_preview_panel.dart
//   lib/desktop/features/production/prompt_field.dart
//   lib/shared/localization/locale_keys.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/theme/theme.dart';
import 'prompt_controller.dart';
import 'prompt_field.dart';

/// 打开放大编辑器；点「完成」返回编辑后的提示词，取消返回 null。
Future<String?> showProductionPromptEditor(
  BuildContext context, {
  required String prompt,
  required Set<String> inputIds,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PromptEditorDialog(prompt: prompt, inputIds: inputIds),
  );
}

class _PromptEditorDialog extends HookWidget {
  const _PromptEditorDialog({required this.prompt, required this.inputIds});
  final String prompt;
  final Set<String> inputIds;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final screen = MediaQuery.sizeOf(context);
    final controller = useMemoized(
      () => ProductionPromptController(prompt)..inputIds = inputIds,
      [prompt, inputIds],
    );
    useEffect(() => controller.dispose, [controller]);
    useListenable(controller);
    final edited = controller.source != prompt;

    void reset() {
      controller.text = controller.encode(prompt);
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
    }

    return Dialog(
      child: SizedBox(
        width: math.min(880, screen.width * 0.8),
        height: math.min(640, screen.height * 0.75),
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.x2l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  RevericIcon(
                    RevericIcons.text_fields_outlined,
                    size: 16,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Text(
                    context.t(LocaleKeys.productionPreviewPrompt),
                    style: typo.uiSemibold,
                  ),
                  const Spacer(),
                  if (edited)
                    RevericButton.text(
                      icon: RevericIcons.undo,
                      label: context.t(LocaleKeys.productionPreviewReset),
                      size: RevericButtonSize.compact,
                      onPressed: reset,
                    ),
                  const SizedBox(width: RevericSpacing.xs),
                  RevericIconButton(
                    icon: RevericIcons.close,
                    tooltip: context.t(LocaleKeys.commonClose),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.md),
              // 长提示词在框内滚动，弹窗本身不出滚动条。
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(RevericRadius.medium),
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(RevericSpacing.md),
                    child: SingleChildScrollView(
                      child: ProductionPromptField(
                        controller: controller,
                        maxLines: null,
                        footer: false,
                        autofocus: true,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: RevericSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t(LocaleKeys.productionPreviewExpandHint),
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  RevericButton.secondary(
                    label: context.t(LocaleKeys.commonCancel),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  RevericButton.primary(
                    label: context.t(LocaleKeys.commonDone),
                    onPressed: () => Navigator.pop(context, controller.source),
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
