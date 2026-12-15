// 职责: 片段预览里位于媒体右侧的「引用素材」窄栏，按素材标题与角色列出本镜引用的图片 / 语音 / 视频。
// 关联文件:
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/services/production/clip_references.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/video/request.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/clip_references.dart';
import '../../../shared/theme/theme.dart';
import 'support.dart' show productionRole;

final _log = AppLogger.forModule('Production');

/// 预览窗口里的引用素材面板：表头「素材标题 / 角色」，逐条列出当前分镜
/// 引用的图片、语音与视频；引用为空时给出占位说明。
class ProductionClipReferencesPanel extends HookWidget {
  const ProductionClipReferencesPanel({
    super.key,
    required this.service,
    required this.clip,
  });

  final ProductionCanvasService service;
  final ProductionClipRow clip;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 提示词处理或画布保存可能改掉输入引用，面板跟着库里的最新片段行走。
    final liveClip = useStream(
      useMemoized(
        () => (service.db.select(
          service.db.productionClips,
        )..where((table) => table.id.equals(clip.id))).watchSingleOrNull(),
        [service, clip.id],
      ),
    );
    final current = liveClip.data ?? clip;
    final inputsKey = current.inputs
        .map(
          (input) =>
              '${input.id}:${input.refType.name}:${input.refId}:'
              '${input.roleName}:${input.voiceAssetId ?? ''}',
        )
        .join('|');
    final references = useState<List<ProductionClipReference>?>(null);
    useEffect(() {
      var cancelled = false;
      references.value = null;
      unawaited(
        service
            .clipReferences(current)
            .then(
              (value) {
                if (!cancelled) {
                  references.value = value;
                }
              },
              onError: (Object error, StackTrace stack) {
                _log.error(
                  'clip references resolve failed clipId=${clip.id}',
                  error: error,
                  stackTrace: stack,
                );
                if (!cancelled) {
                  references.value = const <ProductionClipReference>[];
                }
              },
            ),
      );
      return () => cancelled = true;
    }, [service, clip.id, inputsKey]);

    final items = references.value;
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
                RevericIcons.link,
                size: 14,
                color: colors.textSecondary,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Expanded(
                child: Text(
                  context.t(LocaleKeys.productionPreviewReferences),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold,
                ),
              ),
              if (items != null && items.isNotEmpty)
                Text(
                  '${items.length}',
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xxs),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.t(LocaleKeys.productionPreviewReferenceTitle),
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ),
                const SizedBox(width: RevericSpacing.xs),
                SizedBox(
                  width: _roleColumnWidth,
                  child: Text(
                    context.t(LocaleKeys.productionPreviewReferenceRole),
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.xxs),
          Divider(height: 1, thickness: 1, color: colors.borderSubtle),
          const SizedBox(height: RevericSpacing.xxs),
          Expanded(
            child: items == null
                ? const Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 1.6),
                    ),
                  )
                : items.isEmpty
                ? Center(
                    child: Text(
                      context.t(LocaleKeys.productionPreviewReferenceEmpty),
                      textAlign: TextAlign.center,
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.zero,
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: RevericSpacing.sm),
                    itemBuilder: (context, index) => _ReferenceRow(
                      reference: items[index],
                      mode: _videoMode(current),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 角色列的固定宽度：能放下「中间帧1」「参考音频」这类最长标签。
const double _roleColumnWidth = 60;

VideoMode? _videoMode(ProductionClipRow clip) {
  if (clip.kind != 'video') {
    return null;
  }
  for (final mode in VideoMode.values) {
    if (mode.name == clip.referenceMode) {
      return mode;
    }
  }
  return null;
}

class _ReferenceRow extends StatelessWidget {
  const _ReferenceRow({required this.reference, required this.mode});
  final ProductionClipReference reference;
  final VideoMode? mode;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final (icon, typeLabel) = switch (reference.type) {
      'video' => (
        RevericIcons.movie_outlined,
        LocaleKeys.productionPreviewReferenceTypeVideo,
      ),
      'audio' => (
        RevericIcons.microphone,
        LocaleKeys.productionPreviewReferenceTypeAudio,
      ),
      _ => (RevericIcons.image, LocaleKeys.productionPreviewReferenceTypeImage),
    };
    final role = productionRole(
      context,
      reference.role,
      mode: mode,
      middleFrameIndex: reference.middleFrameIndex,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: reference.title,
                  waitDuration: const Duration(milliseconds: 600),
                  child: Text(
                    reference.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiSmall.copyWith(
                      color: reference.missing
                          ? colors.textMuted
                          : colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    RevericIcon(icon, size: 11, color: colors.textMuted),
                    const SizedBox(width: 2),
                    Text(
                      context.t(typeLabel),
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: RevericSpacing.xs),
          SizedBox(
            width: _roleColumnWidth,
            child: Text(
              role,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: typo.uiTiny.copyWith(color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
