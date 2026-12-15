// 职责: 片段预览里位于媒体右侧的「引用素材」窄栏，逐条列出本镜引用的图片 / 语音 / 视频，
// 左侧显示素材基本信息，右侧缩略图点击后打开素材预览。
// 关联文件:
//   lib/desktop/features/production/clip_preview.dart
//   lib/desktop/features/asset/asset_library_card.dart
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

import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/production/asset_attributes.dart';
import '../../../shared/models/video/request.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/clip_references.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/theme/theme.dart';
import '../asset/asset_library_card.dart';
import '../asset/media_preview.dart';
import 'support.dart' show productionRole;

final _log = AppLogger.forModule('Production');

/// 预览窗口里的引用素材面板：逐条列出当前分镜引用的图片、语音与视频；
/// 每项左侧是素材标题、类型与用途，右侧缩略图点击预览；引用为空时给出占位说明。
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
                    separatorBuilder: (_, _) => const _ReferenceDivider(),
                    itemBuilder: (context, index) => _ReferenceRow(
                      library: service.library,
                      reference: items[index],
                      index: index,
                      mode: _videoMode(current),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 右侧预览缩略图的边长。
const double _previewSize = 48;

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
  const _ReferenceRow({
    required this.library,
    required this.reference,
    required this.index,
    required this.mode,
  });

  final MediaLibraryService library;
  final ProductionClipReference reference;
  final int index;
  final VideoMode? mode;

  Future<void> _openPreview(BuildContext context, AssetRow asset) async {
    if (asset.path == null) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => MediaPreviewDialog(asset: asset, pathResolver: library),
    );
  }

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
    // 图片的「参考图片」文案对用户没有信息量，改显示该图片的标签；未设置标签时只留类型。
    final tag = reference.tag;
    final metaLabel =
        reference.type == 'image' &&
            reference.role == VideoInputRole.reference_image
        ? (tag == null ? null : context.t(tag.labelKey))
        : role;
    final asset = reference.asset;
    final previewable = asset != null && asset.path != null;
    final preview = ClipRRect(
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: Container(
        width: _previewSize,
        height: _previewSize,
        decoration: BoxDecoration(
          color: colors.surfaceDim,
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          border: Border.all(color: colors.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: previewable
            ? AssetLibraryThumbnail(
                library: library,
                asset: asset,
                fit: BoxFit.cover,
              )
            : Center(
                child: RevericIcon(
                  asset == null ? RevericIcons.broken_image_outlined : icon,
                  size: 16,
                  color: colors.textSubtle,
                ),
              ),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.sm,
        vertical: RevericSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${index + 1}.',
                      style: typo.uiSmall.copyWith(color: colors.textMuted),
                    ),
                    const SizedBox(width: RevericSpacing.xxs),
                    Expanded(
                      child: Tooltip(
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
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: RevericSpacing.xs,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RevericIcon(icon, size: 11, color: colors.textMuted),
                        const SizedBox(width: 2),
                        Text(
                          context.t(typeLabel),
                          style: typo.uiTiny.copyWith(color: colors.textMuted),
                        ),
                      ],
                    ),
                    if (metaLabel != null)
                      Text(
                        metaLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiTiny.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          if (previewable)
            Tooltip(
              message: context.t(LocaleKeys.productionPreviewReferencePreview),
              child: InkWell(
                onTap: () => unawaited(_openPreview(context, asset)),
                borderRadius: BorderRadius.circular(RevericRadius.medium),
                child: preview,
              ),
            )
          else
            preview,
        ],
      ),
    );
  }
}

/// 素材信息块之间的淡虚线分隔。
class _ReferenceDivider extends StatelessWidget {
  const _ReferenceDivider();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: SizedBox(
        height: 1,
        width: double.infinity,
        child: CustomPaint(
          painter: _DashedLinePainter(
            color: colors.borderSubtle.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const dash = 4.0;
    const gap = 4.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = size.height;
    final y = size.height / 2;
    var x = 0.0;
    while (x < size.width) {
      final end = (x + dash).clamp(0.0, size.width).toDouble();
      canvas.drawLine(Offset(x, y), Offset(end, y), paint);
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}
