// 职责: 制作片段预览的详情面板 — 展示并编辑生成提示词、提交重新生成，并列出该段台词。
// 关联文件:
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/production/prompt_field.dart
//   lib/desktop/features/production/generate_submit.dart
//   lib/shared/models/production/dialogue.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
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
import '../../../shared/models/screenplay_element.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/theme/theme.dart';
import 'generate_submit.dart';
import 'prompt_controller.dart';
import 'prompt_field.dart';
import 'support.dart' show productionRun;

/// 预览弹窗右侧的片段详情：提示词可改可提交，台词只读。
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
    final prompt = useMemoized(
      () =>
          ProductionPromptController(clip.prompt)
            ..inputIds = {for (final input in clip.inputs) input.id},
      [clip.id],
    );
    useEffect(() => prompt.dispose, [prompt]);
    useListenable(prompt);
    final edited = prompt.source != clip.prompt;

    final elements = useStream(
      useMemoized(
        () => clip.sceneId == null
            ? Stream<List<ScreenplayElement>>.value(const [])
            : service.db.screenplayDao.watchElements(clip.sceneId!),
        [service, clip.sceneId],
      ),
    );
    final profiles = useStream(
      useMemoized(() => service.db.characterProfileDao.watchAll(), [service]),
    );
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
    final names = {
      for (final profile in profiles.data ?? const <CharacterProfile>[])
        profile.id: profile.name,
    };
    // 场次或角色还没读到时先不出台词，免得先闪一版「从提示词识别 / 未标注」。
    final dialogueLoaded =
        profiles.hasData && (clip.sceneId == null || elements.hasData);
    final dialogue = dialogueLoaded
        ? _clipDialogue(clip, elements.data ?? const [], names)
        : (lines: const <ProductionDialogueLine>[], source: null);
    final lines = dialogue.lines;
    final source = dialogue.source;

    Future<void> submit() async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      var submitted = false;
      final text = prompt.source;
      try {
        await productionRun(context, () async {
          await service.saveDraft(
            nodeId: node.id,
            values: {...service.shots.snapshot(clip), 'prompt': text},
            inputs: clip.inputs,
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
            ref: ref,
            service: service,
            nodeId: node.id,
            kind: node.type,
          );
          submitted = true;
        });
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
      if (!submitted || !context.mounted) {
        return;
      }
      // 关窗回到列表，卡片上的任务状态接着显示「生成中」；提示发给宿主页面。
      final label = context.t(LocaleKeys.productionPreviewSubmitted);
      final messenger = DialogFeedback.hostMessengerOf(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: DialogToast(
            variant: DialogToastVariant.success,
            child: Text(label),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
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
              const Spacer(),
              if (_specLabel(clip) case final spec?)
                Flexible(
                  child: Text(
                    spec,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Padding(
              padding: const EdgeInsets.all(RevericSpacing.sm),
              child: ProductionPromptField(
                controller: prompt,
                maxLines: 8,
                footer: false,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          const SizedBox(height: RevericSpacing.sm),
          Row(
            children: [
              if (edited)
                RevericButton.text(
                  icon: RevericIcons.undo,
                  label: context.t(LocaleKeys.productionPreviewReset),
                  onPressed: busy.value
                      ? null
                      : () {
                          prompt.text = prompt.encode(clip.prompt);
                          prompt.selection = TextSelection.collapsed(
                            offset: prompt.text.length,
                          );
                        },
                ),
              const Spacer(),
              RevericButton.primary(
                icon: RevericIcons.arrow_clockwise,
                label: context.t(LocaleKeys.productionPreviewRegenerate),
                loading: busy.value,
                onPressed: busy.value || running ? null : submit,
              ),
            ],
          ),
          if (lines.isNotEmpty && source != null) ...[
            const SizedBox(height: RevericSpacing.lg),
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
                const Spacer(),
                Text(
                  context.t(switch (source) {
                    _DialogueSource.scene =>
                      LocaleKeys.productionPreviewDialogueScene,
                    _DialogueSource.prompt =>
                      LocaleKeys.productionPreviewDialoguePrompt,
                    _DialogueSource.audio =>
                      LocaleKeys.productionPreviewDialogueAudio,
                  }),
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ],
            ),
            const SizedBox(height: RevericSpacing.sm),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(
                        line.character ??
                            context.t(
                              LocaleKeys.productionPreviewDialogueUnnamed,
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
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 台词来源：场次剧本、提示词解析，或音频片段本身就是一句台词。
enum _DialogueSource { scene, prompt, audio }

/// 图片片段没有台词；音频片段只有挂了角色的才算台词语音。
({List<ProductionDialogueLine> lines, _DialogueSource? source}) _clipDialogue(
  ProductionClipRow clip,
  List<ScreenplayElement> elements,
  Map<String, String> characterNames,
) {
  switch (clip.kind) {
    case 'audio':
      final text = clip.prompt.trim();
      if (clip.characterId == null || text.isEmpty) {
        return (lines: const [], source: null);
      }
      return (
        lines: [
          (
            characterId: clip.characterId,
            character: characterNames[clip.characterId],
            text: text,
          ),
        ],
        source: _DialogueSource.audio,
      );
    case 'video':
      final scene = sceneDialogueLines(elements, characterNames);
      if (scene.isNotEmpty) {
        return (lines: scene, source: _DialogueSource.scene);
      }
      final parsed = promptDialogueLines(clip.prompt, characterNames);
      return (
        lines: parsed,
        source: parsed.isEmpty ? null : _DialogueSource.prompt,
      );
    default:
      return (lines: const [], source: null);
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
