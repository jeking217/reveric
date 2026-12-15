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
    final episodesExpanded = useState(false);

    // 编辑器按资产 key 重建；这里兜底处理同一实例更换资产时回填属性。
    useEffect(() {
      if (lastAssetId.value == asset.id) {
        return null;
      }
      lastAssetId.value = asset.id;
      final next = AssetAttributes.fromMetadata(asset.metadataJson);
      attrs.value = next;
      noteController.text = next.note;
      episodesExpanded.value = false;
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
          _EpisodeChipWrap(
            entries: [
              for (final episode in [
                ...episodes,
              ]..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber)))
                (
                  id: episode.id,
                  label: context.t(
                    LocaleKeys.assetAttributeEpisodeShort,
                    namedArgs: {'number': '${episode.episodeNumber}'},
                  ),
                ),
            ],
            selectedIds: attrs.value.episodeIds,
            expanded: episodesExpanded.value,
            onToggle: toggleEpisode,
            onExpand: () => episodesExpanded.value = true,
            onCollapse: () => episodesExpanded.value = false,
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
}

/// 剧集快捷选择：只显示「1集」「2集」这类集号；超过三行时折叠成省略号，
/// 点击省略号展开全部，展开后末尾提供「收起」。
class _EpisodeChipWrap extends StatelessWidget {
  const _EpisodeChipWrap({
    required this.entries,
    required this.selectedIds,
    required this.expanded,
    required this.onToggle,
    required this.onExpand,
    required this.onCollapse,
  });

  final List<({String id, String label})> entries;
  final List<String> selectedIds;
  final bool expanded;
  final ValueChanged<String> onToggle;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (entries.isEmpty || maxWidth <= 0) {
          return const SizedBox.shrink();
        }
        final style = RevericTheme.typographyOf(context).uiTiny;
        final textDirection = Directionality.of(context);
        final textScaler = MediaQuery.textScalerOf(context);

        double chipWidth(String label) {
          final painter = TextPainter(
            text: TextSpan(text: label, style: style),
            textDirection: textDirection,
            textScaler: textScaler,
            maxLines: 1,
          )..layout();
          final width = painter.width;
          painter.dispose();
          return width + _episodeChipPadH * 2 + _episodeChipBorderWidth * 2;
        }

        final widths = [for (final entry in entries) chipWidth(entry.label)];

        Widget chipFor(int index) {
          final entry = entries[index];
          return _EpisodeChip(
            label: entry.label,
            selected: selectedIds.contains(entry.id),
            onTap: () => onToggle(entry.id),
          );
        }

        Widget chipRow(List<int> indices, {Widget? trailing}) => Wrap(
          spacing: _episodeChipGap,
          runSpacing: _episodeChipGap,
          children: [for (final index in indices) chipFor(index), ?trailing],
        );

        final allLines = _wrapEpisodeWidths(widths, maxWidth);
        final overflows = allLines.length > _episodeCollapsedLines;

        if (expanded) {
          return Wrap(
            spacing: _episodeChipGap,
            runSpacing: _episodeChipGap,
            children: [
              for (var i = 0; i < entries.length; i++) chipFor(i),
              if (overflows)
                _EpisodeChip(
                  label: context.t(LocaleKeys.assetAttributeEpisodeCollapse),
                  selected: false,
                  onTap: onCollapse,
                ),
            ],
          );
        }

        if (!overflows) {
          return chipRow([for (var i = 0; i < entries.length; i++) i]);
        }

        final ellipsisWidth =
            chipWidth(_episodeEllipsis) + _episodeChipGap; // 末行给省略号预留 chip 与间距
        final lines = <List<int>>[];
        var next = 0;
        for (var line = 0; line < _episodeCollapsedLines; line++) {
          final isLast = line == _episodeCollapsedLines - 1;
          final available = isLast ? maxWidth - ellipsisWidth : maxWidth;
          final indices = <int>[];
          var used = 0.0;
          while (next < widths.length) {
            final w = widths[next];
            final needed = indices.isEmpty ? w : used + _episodeChipGap + w;
            if (needed > available) {
              // 单个 chip 就超过可用宽度时，非末行仍强制放下，末行留给省略号。
              if (indices.isEmpty && !isLast) {
                indices.add(next);
                next++;
              }
              break;
            }
            indices.add(next);
            used = needed;
            next++;
          }
          if (indices.isNotEmpty || isLast) {
            lines.add(indices);
          }
          if (next >= widths.length) {
            break;
          }
        }

        final ellipsisChip = Tooltip(
          message: context.t(LocaleKeys.assetAttributeEpisodeExpand),
          child: _EpisodeChip(
            label: _episodeEllipsis,
            selected: false,
            onTap: onExpand,
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < lines.length; i++) ...[
              if (i > 0) const SizedBox(height: _episodeChipGap),
              chipRow(
                lines[i],
                trailing: i == lines.length - 1 ? ellipsisChip : null,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 把 chip 宽度序列按可用宽度折行，返回每行的条目下标。
List<List<int>> _wrapEpisodeWidths(List<double> widths, double maxWidth) {
  final lines = <List<int>>[];
  var current = <int>[];
  var used = 0.0;
  for (var i = 0; i < widths.length; i++) {
    final w = widths[i];
    final needed = current.isEmpty ? w : used + _episodeChipGap + w;
    if (current.isNotEmpty && needed > maxWidth) {
      lines.add(current);
      current = [i];
      used = w;
    } else {
      current.add(i);
      used = needed;
    }
  }
  if (current.isNotEmpty) {
    lines.add(current);
  }
  return lines;
}

class _EpisodeChip extends StatelessWidget {
  const _EpisodeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RevericRadius.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: _episodeChipPadH,
            vertical: _episodeChipPadV,
          ),
          decoration: BoxDecoration(
            color: selected ? colors.accent : colors.surface,
            borderRadius: BorderRadius.circular(RevericRadius.pill),
            border: Border.all(
              color: selected ? colors.accent : colors.borderSubtle,
              width: _episodeChipBorderWidth,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typo.uiTiny.copyWith(
              color: selected ? colors.onAccent : colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

// 剧集标签尽量紧凑：小内边距配小间距，一行能放更多集号。
const double _episodeChipPadH = RevericSpacing.xxs;
const double _episodeChipPadV = 2;
const double _episodeChipGap = RevericSpacing.xxs;
const double _episodeChipBorderWidth = 1;
const int _episodeCollapsedLines = 3;
const String _episodeEllipsis = '…';
