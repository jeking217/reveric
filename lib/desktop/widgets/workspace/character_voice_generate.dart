// 职责: 人物「声音与语言」里用语音模型现场合成试音，试听满意后保存为该角色的参考音。
// 关联文件:
//   lib/desktop/widgets/workspace/character_voice_card.dart
//   lib/shared/services/screenplay/narration_service.dart
//   lib/shared/services/production/voices.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/text-input-ime.md
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/components/reveric_select.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/hooks/use_ai_providers.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/ai_provider.dart';
import '../../../shared/models/asset_purpose.dart';
import '../../../shared/models/audio/channels.dart';
import '../../../shared/models/narration.dart';
import '../../../shared/providers/narration.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/ffmpeg_runner.dart';
import '../../../shared/services/production/voices.dart';
import '../../../shared/theme/theme.dart';
import '../../features/narration/installed_voices.dart';
import '../../features/narration/voice.dart';
import '../../features/production/support.dart';
import '../../features/production/voice_preview.dart';
import '../../widgets/agent_management/ai_providers_page.dart';

/// 每次生成给一个独立试听 id：重新生成时才能从旧音频切到新音频，
/// 而不是被当成「再点一次正在播的条目」停掉。
String _previewIdFor(DateTime now) =>
    'character-voice-generated-${now.microsecondsSinceEpoch}';

Future<void> showCharacterVoiceGenerate(
  BuildContext context, {
  required ProductionCanvasService service,
  required String characterId,
  required String characterName,
  required String language,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => CharacterVoiceGenerateDialog(
    service: service,
    characterId: characterId,
    characterName: characterName,
    language: language,
  ),
);

/// 选模型 → 生成 → 试听 → 保存到该角色的参考音列表。
class CharacterVoiceGenerateDialog extends HookConsumerWidget {
  const CharacterVoiceGenerateDialog({
    super.key,
    required this.service,
    required this.characterId,
    required this.characterName,
    required this.language,
  });

  final ProductionCanvasService service;
  final String characterId;
  final String characterName;

  /// 人物资料里填写的语言/口音，作为演绎说明交给支持该参数的模型。
  final String language;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final database = ref.watch(appDatabaseProvider);
    final providers = useAiProviders(database);
    final busy = useState(false);
    final choosing = useState<(String, String)?>(null);
    final voice = useState('');
    final generated = useState<File?>(null);
    final previewId = useState<String?>(null);
    final abort = useRef(Completer<void>());
    final preview = useVoicePreview();

    final text = useTextEditingController(
      text: context.t(
        LocaleKeys.workspaceCharacterVoiceGenerateTextDefault,
        namedArgs: {'name': characterName},
      ),
    );

    // 退出弹窗时停掉试听、取消未完成的轮询，并清掉临时文件。
    useEffect(
      () => () {
        if (!abort.value.isCompleted) {
          abort.value.complete();
        }
        final file = generated.value;
        if (file != null) {
          unawaited(file.delete().catchError((_) => file));
        }
      },
      const [],
    );

    // 只列需要音色的语音模型，音乐、音效类模型不参与试音。
    final choices = [
      for (final provider in providers.data ?? const <AiProvider>[])
        if (provider.enabled)
          for (final id in provider.availableAudioModels)
            if (lookupAudioChannelModel(
                  provider.type,
                  id,
                  providerId: provider.id,
                )?.capabilities.requiresVoice ==
                true)
              (provider: provider, id: id),
    ];
    final selected =
        choices
            .where(
              (choice) =>
                  choosing.value == null ||
                  (choice.provider.id, choice.id) == choosing.value,
            )
            .firstOrNull ??
        choices.firstOrNull;
    final capability = selected == null
        ? null
        : lookupAudioChannelModel(
            selected.provider.type,
            selected.id,
            providerId: selected.provider.id,
          )!.capabilities;
    // 目录登记的是「可能有的音色」，只有引擎说得清这台机器真有哪些。
    final installed = useFreeVideoInstalledVoices(selected?.provider);
    final voices = _voiceChoices(capability?.voices, installed);
    final activeVoice = voice.value.trim().isEmpty
        ? (voices.firstOrNull ?? '')
        : voice.value;

    Future<void> run(Future<void> Function() action) async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      try {
        await productionRun(context, action);
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    Future<void> generate() => run(() async {
      final pick = selected;
      final body = text.text.trim();
      if (pick == null || body.isEmpty) {
        return;
      }
      final current = abort.value;
      final instructions =
          capability?.supportsInstructions == true && language.trim().isNotEmpty
          ? context.t(
              LocaleKeys.workspaceCharacterVoiceGenerateInstructions,
              namedArgs: {'language': language.trim()},
            )
          : '';
      final audio = await ref
          .read(narrationServiceProvider)
          .generate(
            NarrationSettings(
              providerId: pick.provider.id,
              modelId: pick.id,
              narrator: activeVoice,
            ),
            NarrationSegment(
              text: body,
              voice: activeVoice,
              sceneId: null,
              instructions: instructions,
            ),
            current.future,
          );
      if (!context.mounted || current.isCompleted) {
        return;
      }
      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'reveric_voice_${DateTime.now().microsecondsSinceEpoch}.'
        '${audio.extension}',
      );
      await file.writeAsBytes(audio.bytes, flush: true);
      final previous = generated.value;
      final id = _previewIdFor(DateTime.now());
      generated.value = file;
      previewId.value = id;
      if (context.mounted) {
        await preview.toggle(id, () async => VideoPlayerController.file(file));
      }
      // 切到新音频后旧解码器已释放，这时再删旧文件不会和播放器抢句柄。
      if (previous != null) {
        unawaited(previous.delete().catchError((_) => previous));
      }
    });

    Future<void> save() => run(() async {
      final file = generated.value;
      final pick = selected;
      if (file == null || pick == null) {
        return;
      }
      final asset = await service.library.importFile(
        file,
        name: context.t(
          LocaleKeys.workspaceCharacterVoiceGenerateName,
          namedArgs: {'name': characterName},
        ),
        novelId: service.novelId,
        purpose: AssetPurpose.production_generated,
        cancellation: MediaCancellation(),
        addToLibrary: true,
        source: 'generated',
        prompt: text.text.trim(),
        model: pick.id,
      );
      await service.addCharacterVoice(characterId, asset.id);
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    });

    return RevericDialog.panel(
      width: 480,
      title: Text(
        context.t(
          LocaleKeys.workspaceCharacterVoiceGenerateTitle,
          namedArgs: {'name': characterName},
        ),
      ),
      content: providers.hasError
          ? RevericPlaceholder.error(
              title: context.t(LocaleKeys.commonLoadFailed),
            )
          : !providers.hasData
          ? const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            )
          : choices.isEmpty
          ? RevericPlaceholder.empty(
              icon: RevericIcons.microphone,
              title: context.t(
                LocaleKeys.workspaceCharacterVoiceGenerateNoModels,
              ),
              description: context.t(
                LocaleKeys.workspaceCharacterVoiceGenerateNoModelsHint,
              ),
              action: RevericButton.secondary(
                label: context.t(
                  LocaleKeys.workspaceCharacterVoiceGenerateConfigure,
                ),
                onPressed: () => showAiProviderSettingsDialog(
                  context,
                  useRootNavigator: false,
                ),
              ),
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.t(LocaleKeys.workspaceCharacterVoiceGenerateHint),
                    style: typo.uiSmall.copyWith(color: colors.textMuted),
                  ),
                  const SizedBox(height: RevericSpacing.md),
                  RevericSelect<(String, String)>(
                    label: context.t(
                      LocaleKeys.workspaceCharacterVoiceGenerateModel,
                    ),
                    value: selected == null
                        ? null
                        : (selected.provider.id, selected.id),
                    enabled: !busy.value,
                    placeholder: context.t(
                      LocaleKeys.workspaceCharacterVoiceGenerateChooseModel,
                    ),
                    items: [
                      for (final choice in choices)
                        RevericSelectItem(
                          value: (choice.provider.id, choice.id),
                          label: choice.id,
                          subtitle: choice.provider.name,
                        ),
                    ],
                    onChanged: (value) {
                      choosing.value = value;
                      // 换模型后音色清单随之变化，清空让下一次构建取该模型的首个音色。
                      voice.value = '';
                    },
                  ),
                  const SizedBox(height: RevericSpacing.lg),
                  if (capability != null)
                    NarrationVoiceSelect(
                      label: context.t(
                        LocaleKeys.workspaceCharacterVoiceGenerateVoice,
                      ),
                      allowNarrator: false,
                      value: activeVoice,
                      voices: voices,
                      onChanged: (value) => voice.value = value,
                    ),
                  const SizedBox(height: RevericSpacing.lg),
                  RevericTextField(
                    controller: text,
                    label: context.t(
                      LocaleKeys.workspaceCharacterVoiceGenerateText,
                    ),
                    hintText: context.t(
                      LocaleKeys.workspaceCharacterVoiceGenerateTextHint,
                    ),
                    multiline: true,
                    minLines: 3,
                    maxLines: 6,
                    enabled: !busy.value,
                  ),
                  const SizedBox(height: RevericSpacing.md),
                  // 试听区：生成后自动播放一次，之后可反复停止/重播。
                  Row(
                    children: [
                      RevericIconButton(
                        icon:
                            previewId.value != null &&
                                preview.playing == previewId.value
                            ? RevericIcons.stop_rounded
                            : RevericIcons.play_arrow,
                        tooltip: context.t(
                          previewId.value != null &&
                                  preview.playing == previewId.value
                              ? LocaleKeys.commonStop
                              : LocaleKeys
                                    .workspaceCharacterVoiceGeneratePreview,
                        ),
                        onPressed:
                            previewId.value == null ||
                                generated.value == null ||
                                busy.value
                            ? null
                            : () => productionRun(
                                context,
                                () => preview.toggle(
                                  previewId.value!,
                                  () async => VideoPlayerController.file(
                                    generated.value!,
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(width: RevericSpacing.xs),
                      Expanded(
                        child: Text(
                          generated.value == null
                              ? context.t(
                                  LocaleKeys
                                      .workspaceCharacterVoiceGeneratePreviewEmpty,
                                )
                              : context.t(
                                  LocaleKeys
                                      .workspaceCharacterVoiceGeneratePreviewReady,
                                ),
                          style: typo.uiTiny.copyWith(color: colors.textMuted),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
        ),
        RevericButton.secondary(
          label: context.t(
            generated.value == null
                ? LocaleKeys.workspaceCharacterVoiceGenerateRun
                : LocaleKeys.workspaceCharacterVoiceGenerateAgain,
          ),
          loading: busy.value,
          onPressed: choices.isEmpty || selected == null ? null : generate,
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.workspaceCharacterVoiceGenerateSave),
          onPressed: generated.value == null || busy.value ? null : save,
        ),
      ],
    );
  }
}

List<String> _voiceChoices(List<String>? known, List<String>? installed) {
  final all = known ?? const <String>[];
  if (installed == null) {
    return all;
  }
  return [
    for (final id in all)
      if (installed.contains(id)) id,
    for (final id in installed)
      if (!all.contains(id)) id,
  ];
}
