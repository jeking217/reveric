// 职责: 制作片段预览的详情面板 — 展示并编辑生成提示词、提交重新生成，并列出该段台词。
// 关联文件:
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/production/clip_prompt_dialog.dart
//   lib/desktop/features/production/clip_dialogue_dialog.dart
//   lib/shared/services/production/dialogue_service.dart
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
import '../../../shared/database/daos/generation_task_dao.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/dialogue.dart';
import '../../../shared/providers/ai_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/dialogue_service.dart';
import '../../../shared/theme/theme.dart';
import 'clip_dialogue_dialog.dart';
import 'clip_prompt_dialog.dart';
import 'generate_submit.dart';
import 'prompt_controller.dart';
import 'prompt_field.dart';
import 'support.dart' show productionRun;

/// 预览弹窗右侧的片段详情：提示词可改可提交，台词只读。
///
/// 面板自身不滚动：父级给固定高度，提示词框和台词列表各自在框内滚动。
class ProductionClipPreviewPanel extends HookConsumerWidget {
  const ProductionClipPreviewPanel({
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
    final busy = useState(false);
    final extracting = useState(false);
    final syncing = useState(false);
    // 提示词可能被智能体改过（问题处理），面板跟着库里的最新值走。
    final liveClip = useStream(
      useMemoized(
        () => (service.db.select(
          service.db.productionClips,
        )..where((table) => table.id.equals(clip.id))).watchSingleOrNull(),
        [service, clip.id],
      ),
    );
    final current = liveClip.data ?? clip;
    final prompt = useMemoized(
      () =>
          ProductionPromptController(clip.prompt)
            ..inputIds = {for (final input in clip.inputs) input.id},
      [clip.id],
    );
    useEffect(() => prompt.dispose, [prompt]);
    useListenable(prompt);
    // 记录上一次从库里读到的提示词：库里的值变了、而用户没手动改过，就跟着更新。
    final baseline = useRef(clip.prompt);
    useEffect(() {
      final storedPrompt = current.prompt;
      if (storedPrompt == baseline.value) {
        return null;
      }
      if (prompt.source == baseline.value) {
        prompt.text = prompt.encode(storedPrompt);
        prompt.selection = TextSelection.collapsed(offset: prompt.text.length);
      }
      baseline.value = storedPrompt;
      return null;
    }, [current.prompt, prompt]);
    final edited = prompt.source != current.prompt;

    final dialogue = useMemoized(() => ProductionDialogueService(service.db), [
      service,
    ]);
    // 台词有存储就按存储显示；从没提取过的旧片段才按规范临时推算一份。
    // 提取出空结果会落一行空占位，表示这一镜确认没有台词，不再拿场次对白兜底。
    final stored = useStream(
      useMemoized(() => dialogue.watch(clip.id), [dialogue, clip.id]),
    );
    final fallbackLines = useState<List<ProductionDialogueLine>>(const []);
    final fallbackSource = useState<String?>(null);
    final computed = useState(false);
    final rows = stored.data ?? const <ProductionClipDialogueRow>[];
    // 有记录（含空占位）就说明这段已经提取过，不能退回场次对白。
    final storedKnown = rows.isNotEmpty;
    final storedRows = [
      for (final row in rows)
        if (row.content.trim().isNotEmpty) row,
    ];
    useEffect(() {
      if (!stored.hasData) {
        return null;
      }
      // 已经有记录：提示词可能又变过（人工改、重新生成），按同一套规则重算一遍。
      // 旧版解析留下的记录也在这里被校正；智能体提取过的那份服务里会保留。
      if (storedKnown) {
        unawaited(
          dialogue.refreshAfterPromptChange(current).catchError((Object _) {}),
        );
        return null;
      }
      var cancelled = false;
      dialogue.extract(current).then((result) {
        if (cancelled) {
          return;
        }
        fallbackLines.value = result.lines;
        fallbackSource.value = result.source;
        computed.value = true;
        // 规则解析出台词却没有记录：顺手补一份，历史片段不必逐条重存提示词。
        // 补库失败不影响这次显示，下次打开再补。
        if (result.lines.isNotEmpty &&
            result.source == ProductionDialogueService.sourcePrompt) {
          unawaited(
            dialogue.backfillFromPrompt(current).catchError((Object _) {}),
          );
        }
      });
      return () => cancelled = true;
    }, [dialogue, clip.id, current.prompt, stored.hasData, storedKnown]);

    final storedLines = <ProductionDialogueLine>[
      for (final row in storedRows)
        (
          characterId: row.characterId,
          character: row.speaker.isEmpty ? null : row.speaker,
          text: row.content,
        ),
    ];
    final lines = storedLines.isNotEmpty
        ? storedLines
        : storedKnown
        ? const <ProductionDialogueLine>[]
        : fallbackLines.value;
    final source = storedLines.isNotEmpty
        ? storedRows.first.source
        : fallbackSource.value;
    // 存储读到了、兜底也算完了，才算知道这段到底有没有台词。
    final dialogueKnown = stored.hasData && (storedKnown || computed.value);

    // 这段正在生成时不允许再提交，避免同片段叠两条任务。
    final runs = useStream(
      useMemoized(
        () => service.library.database.generationTaskDao.watchSource(
          novelId: service.novelId,
          sourceType: 'production_clip',
          sourceId: clip.id,
        ),
        [service, clip.id],
      ),
    );
    final running = runs.data?.any(GenerationTaskDao.blocksSource) ?? false;

    final aiClient = ref.watch(aiServiceAsyncProvider(null)).asData?.value;
    // 只有视频分镜的台词藏在提示词里，音频片段本身就是那句台词。
    // 提示词已声明本镜无台词时不再提示「自动提取」：这一镜本来就没有。
    final canExtract =
        dialogueKnown &&
        current.kind == 'video' &&
        lines.isEmpty &&
        current.prompt.trim().isNotEmpty &&
        !promptDeclaresSilent(current.prompt);
    // 手动同步：从提示词与场次对白重新提取，覆盖存储的台词（音频只有提示词）。
    final canSync =
        dialogueKnown &&
        current.kind != 'image' &&
        current.prompt.trim().isNotEmpty;

    String sourceLabel() => context.t(switch (source) {
      ProductionDialogueService.sourceAi =>
        LocaleKeys.productionPreviewDialogueAi,
      ProductionDialogueService.sourcePrompt =>
        LocaleKeys.productionPreviewDialoguePrompt,
      _ when current.kind == 'audio' =>
        LocaleKeys.productionPreviewDialogueAudio,
      _ => LocaleKeys.productionPreviewDialogueScene,
    });

    Future<void> submit() async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      final text = prompt.source;
      try {
        await productionRun(context, () async {
          await service.saveDraft(
            nodeId: node.id,
            values: {...service.shots.snapshot(current), 'prompt': text},
            inputs: current.inputs,
            overlay: ref.read(
              workOverlayServiceProvider((
                path: service.db.contentDatabasePath,
                novelId: service.novelId,
              )),
            ),
          );
          if (!context.mounted) {
            return;
          }
          await submitProductionGeneration(
            context,
            service: service,
            nodeId: node.id,
            kind: node.type,
          );
        });
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
      // 窗口不关：按钮左侧的「生成中」标签与任务订阅会接着显示进度，
      // 结果写回片段后预览素材自动换成新的一条。
    }

    Future<void> editExpanded() async {
      final next = await showProductionPromptEditor(
        context,
        prompt: prompt.source,
        inputIds: prompt.inputIds,
      );
      if (next == null) {
        return;
      }
      prompt.text = prompt.encode(next);
      prompt.selection = TextSelection.collapsed(offset: prompt.text.length);
    }

    /// 提取结果整体覆盖存储；空结果就是「这一镜没有台词」，同样落库覆盖。
    Future<void> persistDialogue(List<ProductionDialogueLine> lines) {
      return dialogue.saveExtracted(
        clip.id,
        lines,
        source: ProductionDialogueService.sourceAi,
      );
    }

    Future<void> extractWithAi() async {
      final client = aiClient;
      if (client == null || extracting.value) {
        return;
      }
      extracting.value = true;
      try {
        final extracted = await dialogue.extractWithAi(client, current);
        await persistDialogue(extracted);
        // 空结果直接清空，不再提示「未发现台词」。
        if (extracted.isEmpty || !context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.success,
              child: Text(
                context.t(LocaleKeys.productionPreviewDialogueExtracted),
              ),
            ),
          ),
        );
      } catch (_) {
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.error,
              child: Text(
                context.t(LocaleKeys.productionPreviewDialogueExtractFailed),
              ),
            ),
          ),
        );
      } finally {
        if (context.mounted) {
          extracting.value = false;
        }
      }
    }

    Future<void> syncDialogue() async {
      final client = aiClient;
      if (client == null || syncing.value) {
        return;
      }
      syncing.value = true;
      try {
        final extracted = await dialogue.syncWithAi(client, current);
        await persistDialogue(extracted);
        // 这一镜本就没有台词时静默清空面板，不弹「未发现台词」。
        if (extracted.isEmpty || !context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.success,
              child: Text(
                context.t(LocaleKeys.productionPreviewDialogueSynced),
              ),
            ),
          ),
        );
      } catch (_) {
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: DialogToast(
              variant: DialogToastVariant.error,
              child: Text(
                context.t(LocaleKeys.productionPreviewDialogueSyncFailed),
              ),
            ),
          ),
        );
      } finally {
        if (context.mounted) {
          syncing.value = false;
        }
      }
    }

    final showDialogue = current.kind != 'image';

    final promptBox = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.sm),
        child: SingleChildScrollView(
          child: ProductionPromptField(
            controller: prompt,
            maxLines: null,
            footer: false,
            lineHeight: 1.45,
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RevericIcon(
                RevericIcons.text_fields_outlined,
                size: 14,
                color: colors.textSecondary,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Text(
                context.t(LocaleKeys.productionPreviewPrompt),
                style: typo.uiSemibold,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Expanded(
                child: Text(
                  _specLabel(current) ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ),
              if (canExtract)
                _PanelAction(
                  icon: RevericIcons.auto_awesome,
                  label: context.t(LocaleKeys.productionPreviewDialogueExtract),
                  tooltip: context.t(
                    LocaleKeys.productionPreviewDialogueExtract,
                  ),
                  busy: extracting.value,
                  onPressed: aiClient == null || extracting.value
                      ? null
                      : extractWithAi,
                ),
              _PanelAction(
                icon: RevericIcons.open_in_full_rounded,
                tooltip: context.t(LocaleKeys.productionPreviewExpand),
                onPressed: editExpanded,
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          // 提示词通常比台词长得多：上方提示词区拿走大部分高度，
          // 台词区缩到下方约四分之一，行数多时在框内滚动。
          if (showDialogue)
            Expanded(flex: 3, child: promptBox)
          else
            Expanded(child: promptBox),
          const SizedBox(height: RevericSpacing.sm),
          Row(
            children: [
              if (running || busy.value)
                const _GeneratingTag()
              else if (edited)
                RevericButton.text(
                  icon: RevericIcons.undo,
                  label: context.t(LocaleKeys.productionPreviewReset),
                  size: RevericButtonSize.compact,
                  onPressed: () {
                    prompt.text = prompt.encode(current.prompt);
                    prompt.selection = TextSelection.collapsed(
                      offset: prompt.text.length,
                    );
                  },
                ),
              const Spacer(),
              RevericButton.primary(
                icon: RevericIcons.arrow_clockwise,
                label: context.t(LocaleKeys.productionPreviewRegenerate),
                size: RevericButtonSize.compact,
                loading: busy.value,
                onPressed: busy.value || running ? null : submit,
              ),
            ],
          ),
          if (showDialogue) ...[
            const SizedBox(height: RevericSpacing.md),
            Divider(color: colors.borderSubtle, height: 1),
            const SizedBox(height: RevericSpacing.md),
            Row(
              children: [
                RevericIcon(
                  RevericIcons.format_quote,
                  size: 14,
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
                const SizedBox(width: RevericSpacing.xs),
                Expanded(
                  child: Text(
                    // 台词还没读完时先留白，避免闪一版「未提取」。
                    !dialogueKnown
                        ? ''
                        : lines.isEmpty
                        ? context.t(
                            current.prompt.trim().isEmpty
                                ? LocaleKeys.productionPreviewDialogueNoPrompt
                                : promptDeclaresSilent(current.prompt)
                                ? LocaleKeys.productionPreviewDialogueSilent
                                : LocaleKeys.productionPreviewDialogueEmpty,
                          )
                        : sourceLabel(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ),
                if (canSync)
                  _PanelAction(
                    icon: RevericIcons.arrows_clockwise,
                    tooltip: context.t(
                      LocaleKeys.productionPreviewDialogueSync,
                    ),
                    busy: syncing.value,
                    onPressed:
                        aiClient == null || syncing.value || extracting.value
                        ? null
                        : syncDialogue,
                  ),
                if (lines.isNotEmpty)
                  _PanelAction(
                    icon: RevericIcons.open_in_full_rounded,
                    tooltip: context.t(LocaleKeys.productionPreviewExpand),
                    onPressed: () => showProductionDialogueViewer(
                      context,
                      lines: lines,
                      sourceLabel: sourceLabel(),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: RevericSpacing.sm),
            Expanded(
              flex: 1,
              child: lines.isEmpty
                  ? const SizedBox.shrink()
                  : ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: lines.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: RevericSpacing.sm),
                      itemBuilder: (context, index) {
                        final line = lines[index];
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 64,
                              child: Text(
                                line.character ??
                                    context.t(
                                      LocaleKeys
                                          .productionPreviewDialogueUnnamed,
                                    ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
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
                                style: typo.uiSmall.copyWith(height: 1.5),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 重新生成进行中的标签：窗口不关，靠它和任务订阅交代当前进度。
class _GeneratingTag extends StatelessWidget {
  const _GeneratingTag();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.sm,
        vertical: RevericSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: colors.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(RevericRadius.small),
        border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(
              strokeWidth: 1.4,
              color: colors.accent,
            ),
          ),
          const SizedBox(width: RevericSpacing.xxs),
          Text(
            context.t(LocaleKeys.productionPreviewGenerating),
            style: typo.uiTiny.copyWith(color: colors.accent),
          ),
        ],
      ),
    );
  }
}

/// 面板头部的小操作：图标 14px，和标题同一行也不撑高。
class _PanelAction extends StatelessWidget {
  const _PanelAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.label,
    this.busy = false,
  });
  final String icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final String? label;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final foreground = onPressed == null
        ? colors.textMuted
        : colors.textSecondary;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.xs,
            vertical: RevericSpacing.xxs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: colors.accent,
                  ),
                )
              else
                RevericIcon(icon, size: 14, color: foreground),
              if (label case final text?) ...[
                const SizedBox(width: 2),
                Text(text, style: typo.uiTiny.copyWith(color: foreground)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 生成规格：模型 · 比例 · 分辨率；音频只给模型与采样率。
String? _specLabel(ProductionClipRow clip) {
  final model = clip.modelId ?? '';
  final parts = switch (clip.kind) {
    'audio' => [model, clip.resolution],
    'image' => [model, clip.ratio, clip.resolution],
    _ => [model, clip.ratio],
  };
  final kept = parts.where((part) => part.isNotEmpty).toList();
  return kept.isEmpty ? null : kept.join(' · ');
}
