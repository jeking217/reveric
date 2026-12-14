// 职责: 人物资料里的「声音与语言」卡片 — 维护说话语言/口音与角色共用的参考音（音色），供分镜提示词与视频生成沿用。
// 关联文件:
//   lib/shared/services/production/voices.dart
//   lib/desktop/features/production/voices.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/text-input-ime.md
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_badge.dart';
import '../../../shared/components/reveric_button.dart';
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
import '../../features/production/voices.dart';

/// 语言/口音改动停顿这么久再落库，避免逐字符写库。
const _voiceLanguageSaveDelay = Duration(milliseconds: 600);

/// 卡片最多平铺几条参考音，其余只留计数，详细清单在管理弹窗里看。
const _voicePreviewCount = 4;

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
            Wrap(
              spacing: RevericSpacing.xs,
              runSpacing: RevericSpacing.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (index, voice) in shown.indexed) ...[
                  Text(
                    voice.name.isEmpty
                        ? context.t(LocaleKeys.commonUntitled)
                        : voice.name,
                    style: typo.uiSmall.copyWith(color: colors.textPrimary),
                  ),
                  if (index == 0)
                    RevericBadge(
                      label: context.t(
                        LocaleKeys.workspaceCharacterVoiceDefault,
                      ),
                      color: colors.accent,
                    ),
                  if (index != shown.length - 1)
                    Text(
                      '·',
                      style: typo.uiSmall.copyWith(color: colors.textSubtle),
                    ),
                ],
                if (hidden > 0)
                  Text(
                    '+$hidden',
                    style: typo.uiTiny.copyWith(color: colors.textSubtle),
                  ),
              ],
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
