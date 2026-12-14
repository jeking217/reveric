// 职责: 人物资料里的「声音与语言」卡片 — 维护说话语言/口音与角色共用的参考音（音色），
//       支持就地试听、设为默认参考音，并可用语音模型现场生成参考音。
// 关联文件:
//   lib/shared/services/production/voices.dart
//   lib/desktop/features/production/voices.dart
//   lib/desktop/widgets/workspace/character_voice_generate.dart
//   lib/shared/database/novel_content_database.dart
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

import '../../../shared/components/reveric_badge.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/character_profile.dart';
import '../../../shared/providers/production_media.dart'
    show mediaLibraryServiceProvider;
import '../../../shared/providers/storyboard.dart'
    show storyboardServiceProvider;
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/voices.dart';
import '../../../shared/theme/theme.dart';
import '../../features/production/support.dart';
import '../../features/production/voice_preview.dart';
import '../../features/production/voice_row.dart';
import '../../features/production/voices.dart';
import 'character_voice_generate.dart';

/// 语言/口音改动停顿这么久再落库，避免逐字符写库。
const _voiceLanguageSaveDelay = Duration(milliseconds: 600);

/// 卡片最多平铺几条参考音，其余只留计数，详细清单在管理弹窗里看。
const _voicePreviewCount = 4;

/// 试听用的固定条目 id：卡片里同一时间只播一条参考音。
const _previewIdPrefix = 'character-voice';

class CharacterVoiceCard extends HookConsumerWidget {
  const CharacterVoiceCard({
    super.key,
    required this.databasePath,
    required this.novelId,
    required this.characterId,
  });

  final String databasePath;
  final String novelId;

  /// 新建中还没有人物 ID 时为 null：先把人物存下来，再配声音。
  final String? characterId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final id = characterId;
    if (id == null) {
      return _Shell(
        child: Text(
          context.t(LocaleKeys.workspaceCharacterVoiceCreating),
          style: typo.uiSmall.copyWith(color: colors.textMuted),
        ),
      );
    }

    final library = ref.watch(mediaLibraryServiceProvider);
    final service = useMemoized(
      () => ProductionCanvasService(
        ref.watch(storyboardServiceProvider(databasePath, novelId: novelId)),
        library,
        novelId,
      ),
      [databasePath, novelId, library],
    );
    final character = useStream(
      useMemoized(() => service.watchVoiceCharacter(id), [service, id]),
      preserveState: true,
    );
    final language = useTextEditingController();
    final syncedLanguage = useState<String?>(null);
    final pending = useRef<Timer?>(null);
    final preview = useVoicePreview();
    final promoting = useState(false);

    // 首次读到人物时把语言填进输入框；之后不再覆盖用户正在输入的内容。
    useEffect(() {
      final data = character.data;
      if (data == null || syncedLanguage.value != null) {
        return null;
      }
      final value = data.normalizedVoiceLanguage;
      syncedLanguage.value = value;
      language.text = value;
      return null;
    }, [character.data]);

    useEffect(
      () =>
          () => pending.value?.cancel(),
      [pending],
    );

    void scheduleSave(String value) {
      pending.value?.cancel();
      pending.value = Timer(_voiceLanguageSaveDelay, () async {
        final trimmed = value.trim();
        if (trimmed == syncedLanguage.value) {
          return;
        }
        try {
          await service.setCharacterVoiceLanguage(id, trimmed);
          syncedLanguage.value = trimmed;
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  context.t(LocaleKeys.workspaceCharacterVoiceSaveFailed),
                ),
              ),
            );
          }
        }
      });
    }

    /// 就地试听：解出资产文件后交给统一的单条播放器。
    Future<void> playVoice(String assetId) =>
        preview.toggle('$_previewIdPrefix-$assetId', () async {
          final asset = await service.requireAsset(assetId);
          final file = await service.requireFile(asset.path!, type: 'audio');
          return VideoPlayerController.file(
            File(service.library.resolvePath(file.path)),
          );
        });

    Future<void> promote(String assetId) async {
      if (promoting.value) {
        return;
      }
      promoting.value = true;
      try {
        await productionRun(
          context,
          () => service.promoteCharacterVoice(id, assetId),
        );
      } finally {
        if (context.mounted) {
          promoting.value = false;
        }
      }
    }

    final data = character.data;
    final voices = data?.usableVoices ?? const <CharacterVoice>[];
    final shown = voices.take(_voicePreviewCount).toList();
    final hidden = voices.length - shown.length;

    return _Shell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RevericTextField(
            controller: language,
            label: context.t(LocaleKeys.workspaceCharacterVoiceLanguageLabel),
            hintText: context.t(LocaleKeys.workspaceCharacterVoiceLanguageHint),
            enabled: data != null,
            onChanged: scheduleSave,
            onTapOutside: (_) => scheduleSave(language.text),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 0,
              minHeight: 0,
            ),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: RevericSpacing.xs),
              child: RevericButton.text(
                label: context.t(
                  LocaleKeys.workspaceCharacterVoiceGenerateAction,
                ),
                icon: RevericIcons.microphone,
                size: RevericButtonSize.compact,
                onPressed: data == null
                    ? null
                    : () {
                        // 刚输入还没落库的语言也带上，试音说明立刻生效。
                        final typed = language.text.trim();
                        showCharacterVoiceGenerate(
                          context,
                          service: service,
                          characterId: id,
                          characterName: data.name,
                          language: typed.isEmpty
                              ? data.normalizedVoiceLanguage
                              : typed,
                        );
                      },
              ),
            ),
          ),
          const SizedBox(height: RevericSpacing.lg),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.workspaceCharacterVoiceReferenceLabel),
                  style: typo.uiSemibold.copyWith(color: colors.textSecondary),
                ),
              ),
              RevericButton.text(
                label: context.t(LocaleKeys.workspaceCharacterVoiceManage),
                icon: RevericIcons.music_notes,
                onPressed: data == null
                    ? null
                    : () => showProductionVoices(context, service, id),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.xxs),
          if (voices.isEmpty)
            Text(
              context.t(LocaleKeys.workspaceCharacterVoiceReferenceEmpty),
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            )
          else ...[
            for (final (index, voice) in shown.indexed)
              ProductionVoiceRow(
                key: ValueKey('character-voice-${voice.assetId}'),
                name: voice.name.isEmpty
                    ? context.t(LocaleKeys.commonUntitled)
                    : voice.name,
                playing:
                    preview.playing == '$_previewIdPrefix-${voice.assetId}',
                onPlay: () =>
                    productionRun(context, () => playVoice(voice.assetId)),
                trailing: [
                  if (index == 0)
                    Padding(
                      padding: const EdgeInsets.only(left: RevericSpacing.xs),
                      child: RevericBadge(
                        label: context.t(
                          LocaleKeys.workspaceCharacterVoiceDefault,
                        ),
                        color: colors.accent,
                      ),
                    )
                  else
                    RevericIconButton(
                      icon: RevericIcons.star,
                      tooltip: context.t(LocaleKeys.productionVoicesSetDefault),
                      onPressed: promoting.value
                          ? null
                          : () => promote(voice.assetId),
                    ),
                ],
              ),
            if (hidden > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: RevericSpacing.xs),
                  child: Text(
                    context.t(
                      LocaleKeys.workspaceCharacterVoiceMore,
                      namedArgs: {'count': '$hidden'},
                    ),
                    style: typo.uiTiny.copyWith(color: colors.textSubtle),
                  ),
                ),
              ),
            const SizedBox(height: RevericSpacing.xxs),
            Text(
              context.t(LocaleKeys.workspaceCharacterVoiceReferenceHint),
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _Shell extends StatelessWidget {
  const _Shell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.t(LocaleKeys.workspaceCharacterVoiceLabel),
          style: typo.uiSemibold.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: RevericSpacing.sm),
        child,
      ],
    );
  }
}
