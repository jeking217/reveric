// 职责: 图片素材的附加属性编辑 — 标签（技能/形象/生物/道具/场景）、使用剧集与备注。
// 关联文件:
//   lib/desktop/features/asset/asset_detail_panel.dart
//   lib/shared/models/production/asset_attributes.dart
//   lib/shared/database/daos/asset_dao.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_filter_chip.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart'
    show ScreenplayEpisodeRow;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/production/asset_attributes.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/screenplay/labels.dart';

final _log = AppLogger.forModule('AssetAttributes');

/// 图片详情里的属性区：点选标签、勾选会用到它的剧集，并填写备注。
///
/// 每次改动立即写入资产元数据；备注输入停顿 600ms 或失焦时保存。
class AssetAttributesEditor extends HookConsumerWidget {
  const AssetAttributesEditor({
    super.key,
    required this.library,
    required this.asset,
    this.workId,
  });

  final MediaLibraryService library;
  final AssetRow asset;

  /// 用于列出「使用剧集」的作品；资产归属作品优先，共享资产退回当前作品。
  final String? workId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final attrs = useState(AssetAttributes.fromMetadata(asset.metadataJson));
    final noteController = useTextEditingController(text: attrs.value.note);
    final noteFocus = useFocusNode();
    final saveTimer = useRef<Timer?>(null);
    final lastAssetId = useRef(asset.id);

    // 编辑器按资产 key 重建；这里兜底处理同一实例更换资产时回填属性。
    useEffect(() {
      if (lastAssetId.value == asset.id) {
        return null;
      }
      lastAssetId.value = asset.id;
      final next = AssetAttributes.fromMetadata(asset.metadataJson);
      attrs.value = next;
      noteController.text = next.note;
      return null;
    }, [asset.id]);

    useEffect(() {
      return () {
        saveTimer.value?.cancel();
        final pending = noteController.text;
        if (pending != attrs.value.note) {
          unawaited(
            library.database.assetDao
                .setAttributes(asset.id, attrs.value.copyWith(note: pending))
                .catchError((Object _) {}),
          );
        }
      };
    }, const []);

    final novels = ref.watch(novelsProvider).asData?.value ?? const [];
    final work = workId == null
        ? null
        : novels.where((novel) => novel.id == workId).firstOrNull;
    final contentPath = work?.contentDatabasePath;
    final hasContentPath = contentPath != null && contentPath.isNotEmpty;
    final screenplay = hasContentPath
        ? ref.watch(screenplayRootProvider(contentPath)).asData?.value
        : null;
    final episodes = screenplay == null || contentPath == null
        ? const <ScreenplayEpisodeRow>[]
        : ref
                  .watch(
                    screenplayEpisodesOfScreenplayProvider(
                      contentPath,
                      screenplay.id,
                    ),
                  )
                  .asData
                  ?.value ??
              const <ScreenplayEpisodeRow>[];

    Future<void> persist(AssetAttributes next) async {
      attrs.value = next;
      try {
        await library.database.assetDao.setAttributes(asset.id, next);
      } catch (error, stack) {
        _log.error(
          'save asset attributes failed id=${asset.id}',
          error: error,
          stackTrace: stack,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
          );
        }
      }
    }

    void saveNoteNow() {
      saveTimer.value?.cancel();
      final text = noteController.text;
      if (text != attrs.value.note) {
        unawaited(persist(attrs.value.copyWith(note: text)));
      }
    }

    void onNoteChanged(String value) {
      saveTimer.value?.cancel();
      saveTimer.value = Timer(const Duration(milliseconds: 600), () {
        if (value != attrs.value.note) {
          unawaited(persist(attrs.value.copyWith(note: value)));
        }
      });
    }

    void toggleTag(AssetMediaTag tag) {
      final selected = attrs.value.tag == tag;
      unawaited(
        persist(
          selected
              ? attrs.value.copyWith(clearTag: true)
              : attrs.value.copyWith(tag: tag),
        ),
      );
    }

    void toggleEpisode(String episodeId) {
      final next = attrs.value.episodeIds.contains(episodeId)
          ? [
              for (final id in attrs.value.episodeIds)
                if (id != episodeId) id,
            ]
          : [...attrs.value.episodeIds, episodeId];
      unawaited(persist(attrs.value.copyWith(episodeIds: next)));
    }

    Widget sectionLabel(String icon, String label) => Row(
      children: [
        RevericIcon(icon, size: 13, color: colors.textSecondary),
        const SizedBox(width: RevericSpacing.xs),
        Text(
          label,
          style: typo.uiTinySemibold.copyWith(color: colors.textSecondary),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        sectionLabel(
          RevericIcons.label_outline,
          context.t(LocaleKeys.assetAttributeTag),
        ),
        const SizedBox(height: RevericSpacing.sm),
        Wrap(
          spacing: RevericSpacing.xs,
          runSpacing: RevericSpacing.xs,
          children: [
            for (final tag in AssetMediaTag.values)
              RevericFilterChip(
                label: context.t(tag.labelKey),
                selected: attrs.value.tag == tag,
                onTap: () => toggleTag(tag),
              ),
          ],
        ),
        const SizedBox(height: RevericSpacing.lg),
        sectionLabel(
          RevericIcons.movie_outlined,
          context.t(LocaleKeys.assetAttributeEpisodes),
        ),
        const SizedBox(height: RevericSpacing.sm),
        if (episodes.isEmpty)
          Text(
            context.t(LocaleKeys.assetAttributeEpisodesEmpty),
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          )
        else
          Wrap(
            spacing: RevericSpacing.xs,
            runSpacing: RevericSpacing.xs,
            children: [
              for (final episode in episodes)
                RevericFilterChip(
                  label: _episodeLabel(context, episode),
                  selected: attrs.value.episodeIds.contains(episode.id),
                  onTap: () => toggleEpisode(episode.id),
                ),
            ],
          ),
        const SizedBox(height: RevericSpacing.lg),
        sectionLabel(
          RevericIcons.note,
          context.t(LocaleKeys.assetAttributeNote),
        ),
        const SizedBox(height: RevericSpacing.sm),
        RevericTextField(
          controller: noteController,
          focusNode: noteFocus,
          multiline: true,
          minLines: 2,
          maxLines: 6,
          hintText: context.t(LocaleKeys.assetAttributeNoteHint),
          style: typo.uiSmall,
          onChanged: onNoteChanged,
          onTapOutside: (_) => saveNoteNow(),
        ),
      ],
    );
  }

  /// 剧集标签：集号 + 自定义标题（没有标题时只显示集号）。
  String _episodeLabel(BuildContext context, ScreenplayEpisodeRow episode) {
    final number = screenplayEpisodeNumberLabel(context, episode);
    final title = episode.title.trim();
    return title.isEmpty ? number : '$number · $title';
  }
}
