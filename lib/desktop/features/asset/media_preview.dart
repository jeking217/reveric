// 职责: 预览单个媒体资产，支持复制图片和键盘控制视频，并管理播放生命周期。
// 关联文件:
//   lib/desktop/features/asset/media_region.dart
//   lib/desktop/features/asset/playback_controls.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/utils/image_clipboard.dart
//   lib/shared/components/dialog_feedback.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:super_clipboard/super_clipboard.dart' as clip;
import 'package:video_player/video_player.dart';
import '../../../shared/components/dialog_feedback.dart';
import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/providers/production_media.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/utils/image_clipboard.dart';
import '../../../shared/utils/media_palette.dart';
import 'playback_controls.dart';

final _log = AppLogger.forModule('MediaPreview');

/// 详情面板的固定宽度。
///
/// 底部面板（问题反馈 / 历史版本）要跟它右边界对齐时也引用这个值，
/// 上下两栏才不会一宽一窄。
const mediaPreviewDetailWidth = 340.0;

/// 媒体与详情面板之间的窄栏宽度（制作预览用来列引用素材）。
///
/// 窗口总宽保持不变：这栏从左边的舞台里让出同等宽度，视频等比缩窄居中。
const mediaPreviewReferencesWidth = 188.0;

/// 媒体下方的控制条与快捷键提示约占这么高，详情面板按它跟媒体列等高。
const _controlsGutter = 56.0;

/// 音频画面矮，详情面板至少给到这个高度，台词才不用挤着看。
const _detailMinHeight = 440.0;

/// 详情面板下方的问题反馈区，固定高度；有它时媒体高度让出这块空间。
const _footerHeight = 176.0;
const _footerGap = 12.0;

/// 弹窗相对窗口留出的边距，以及头部与内边距等固定开销，用于给底部面板预留空间。
const _windowInset = 96.0;
const _chromeExtent = 108.0;

class MediaPreviewDialog extends HookConsumerWidget {
  MediaPreviewDialog({
    super.key,
    required AssetRow asset,
    required this.pathResolver,
    this.clipboard,
    this.aside,
    this.detail,
    this.footer,
    this.onPrevious,
    this.onNext,
    this.showNavigation = false,
    this.placeholder,
    this.dragOffset,
  }) : path = asset.path!,
       type = asset.type,
       name = asset.name,
       autoplay = false,
       autoPlayNext = false,
       onAutoPlayNextChanged = null,
       temporary = false;
  const MediaPreviewDialog.file({
    super.key,
    required this.path,
    required this.type,
    required this.name,
    required this.pathResolver,
    this.autoplay = false,
    this.temporary = false,
    this.clipboard,
    this.aside,
    this.detail,
    this.footer,
    this.onPrevious,
    this.onNext,
    this.showNavigation = false,
    this.placeholder,
    this.dragOffset,
    this.autoPlayNext = false,
    this.onAutoPlayNextChanged,
  });

  /// 只有画面槽、没有媒体的预览：布局与普通预览完全一致，媒体区贴给定占位。
  ///
  /// 分镜还没生成结果时也走得进同一个窗口，提示词、问题与历史版本照样能用。
  const MediaPreviewDialog.placeholder({
    super.key,
    required this.name,
    required this.pathResolver,
    required this.placeholder,
    this.aside,
    this.detail,
    this.footer,
    this.onPrevious,
    this.onNext,
    this.showNavigation = false,
    this.dragOffset,
  }) : path = '',
       type = 'image',
       autoplay = false,
       autoPlayNext = false,
       onAutoPlayNextChanged = null,
       temporary = false,
       clipboard = null;
  final String path;
  final String type;
  final String name;
  final bool autoplay;

  /// 自动播放：当前视频播完后自动切到同列表的下一个片段。
  /// 状态由外层预览会话持有，切片段重建窗口后仍然保持。
  final bool autoPlayNext;

  /// 切换自动播放开关；为 null 时不显示开关（例如没有前后片段的预览）。
  final ValueChanged<bool>? onAutoPlayNextChanged;

  /// 缺省写入系统剪贴板；测试可传入替身。
  final clip.ClipboardWriter? clipboard;

  /// 应用自己生成的临时文件（如剪辑预览渲染），不在素材库内，直接按绝对路径打开。
  final bool temporary;

  /// 没有可读媒体时的画面槽（分镜还没生成结果）：有它就不碰播放器，
  /// 也不去解析空路径，原样画进媒体区，窗口其余部分不受影响。
  final Widget? placeholder;

  /// 媒体与详情面板之间的窄栏（制作预览用来列引用素材）；为 null 时不占位。
  final Widget? aside;

  /// 媒体右侧的详情面板（制作片段用来改提示词、看台词）；为 null 时只显示媒体。
  final Widget? detail;

  /// 媒体与详情下方的整行区域（制作片段用来提交问题、看问题记录）。
  final Widget? footer;

  /// 同列表里的上一个/下一个媒体；为 null 时对应按钮禁用。
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  /// 即使没有前后条目也显示切换按钮（置灰），让列表预览的位置感一致。
  final bool showNavigation;

  /// 窗口相对居中的拖动位移；由外层会话持有，切片段/换历史版本时
  /// 窗口整体重建也留在用户挪到的位置。为 null 时窗口自己记。
  final ValueNotifier<Offset>? dragOffset;

  /// 必选路径解析器，避免隐式耦合全局素材库，便于画廊沙箱与测试隔离。
  final MediaPathResolver pathResolver;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playbackServiceProvider);
    final owner = useMemoized(() => Object().hashCode.toString(), const []);
    // 拖动位置：没有外层会话（素材库预览）就本窗口自己记，随窗口销毁一起释放。
    final ownDrag = useMemoized(
      () => ValueNotifier<Offset>(Offset.zero),
      const [],
    );
    useEffect(
      () =>
          () => ownDrag.dispose(),
      [ownDrag],
    );
    final drag = dragOffset ?? ownDrag;
    final ready = useState(false);
    final failed = useState(false);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 只有占位时整条播放链路都不启动：没有路径可解析，也没有东西可播。
    final empty = placeholder != null;
    String resolveFilePath() =>
        temporary ? path : pathResolver.resolvePath(path);
    useEffect(() {
      var active = true;
      if (!empty && type != 'image') {
        Future<void>(() async {
          if (!active) {
            return;
          }
          try {
            await playback.open(
              owner: owner,
              path: resolveFilePath(),
              play: autoplay,
            );
            if (active) {
              ready.value = true;
            }
          } catch (error, stack) {
            _log.error(
              'open failed path=$path',
              error: error,
              stackTrace: stack,
            );
            if (active) {
              failed.value = true;
            }
          }
        });
      }
      return () {
        active = false;
        unawaited(playback.release(owner));
      };
    }, [path, playback, pathResolver, owner, autoplay, temporary, empty, type]);
    useOnAppLifecycleStateChange((previous, current) {
      if (current != AppLifecycleState.resumed) {
        if (ready.value) {
          unawaited(playback.player.pause());
        }
      }
    });
    final isImage = !empty && type == 'image';
    const double? storedAspect = null;
    final imageFile = useMemoized(
      () => isImage ? FileImage(File(resolveFilePath())) : null,
      [path, pathResolver, temporary, isImage],
    );
    // Older images may lack stored dimensions; read the decoded size so the
    // stage still matches the picture instead of falling back to 16:9.
    final decodedSize = useState<Size?>(null);
    useEffect(() {
      if (imageFile == null || storedAspect != null) {
        return null;
      }
      final stream = imageFile.resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener((info, _) {
        decodedSize.value = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
      }, onError: (_, _) {});
      stream.addListener(listener);
      return () => stream.removeListener(listener);
    }, [imageFile, storedAspect]);
    final isVideo = !empty && type == 'video';
    // 舞台底色先给默认的深色；取到图片（视频取首帧）主色后再渐变过去。
    final stageTint = useFuture(
      useMemoized(
        () => _stageBackdropTint(
          storedPath: path,
          file: empty ? null : File(resolveFilePath()),
          isVideo: isVideo,
          resolver: pathResolver,
        ),
        [path, empty, isVideo, pathResolver],
      ),
      preserveState: true,
    );
    final videoSize = ready.value ? playback.player.value.size : null;
    // Fit the stage to the media's own ratio so portrait clips are not
    // squeezed into a wide box with heavy letterboxing.
    final aspect =
        storedAspect ??
        _aspect(
          decodedSize.value?.width.round(),
          decodedSize.value?.height.round(),
        ) ??
        (ready.value
            ? _aspect(videoSize?.width.round(), videoSize?.height.round())
            : null) ??
        16 / 9;
    final screen = MediaQuery.sizeOf(context);
    // 详情面板占右侧固定宽度，媒体可用宽度相应让出，窄窗口下先保媒体比例。
    // 中间窄栏（引用素材）从舞台里让出同等宽度：窗口总宽不变，视频等比缩窄居中。
    final detailGutter = detail == null
        ? 0.0
        : mediaPreviewDetailWidth + RevericSpacing.lg;
    final asideGutter = aside == null
        ? 0.0
        : mediaPreviewReferencesWidth + RevericSpacing.lg;
    final maxWidth = math.min(
      RevericSizes.mediaPreviewMaxWidth,
      screen.width * 0.8 - detailGutter,
    );
    // 底部挂问题面板时先把它和固定开销从窗口高度里扣掉，媒体再按剩余空间收。
    final footerExtent = footer == null ? 0.0 : _footerHeight + _footerGap;
    final availableHeight = screen.height - _windowInset;
    final maxHeight = footer == null
        ? math.min(RevericSizes.mediaPreviewMaxHeight, screen.height * 0.6)
        : math.min(
            RevericSizes.mediaPreviewMaxHeight,
            math.max(
              200.0,
              availableHeight - _chromeExtent - footerExtent - _controlsGutter,
            ),
          );
    // 占位也按画面尺寸铺开：它代表的是这一镜的画面，不该缩成音频那么矮。
    final wideStage = isImage || isVideo || empty;
    // 前后切换：有回调才有用，showNavigation 时即使到头也要把按钮留住（置灰）。
    final hasNavigation =
        showNavigation || onPrevious != null || onNext != null;
    // 自动连播开关只出现在有前后切换的视频预览里；切到最后一段时开关
    // 仍然保留，避免按钮位置突然变化。
    final showAutoPlay =
        isVideo && hasNavigation && onAutoPlayNextChanged != null;
    // 右侧挂详情面板（制作片段的各个分类）时窗口尺寸固定成 16:9 分镜视频
    // 那一套：先按参考比例算一次舞台，素材只在舞台里按自身比例等比缩放，
    // 竖图不会把窗口挤窄，横图也不会把窗口撑宽。
    const referenceAspect = 16 / 9;
    final fixedStage = detail != null;
    final referenceWidth = math.min(maxWidth, maxHeight * referenceAspect);
    final referenceHeight = referenceWidth / referenceAspect;
    var mediaHeight = wideStage
        ? maxHeight
        : RevericSizes.mediaPreviewAudioHeight;
    var mediaWidth = wideStage
        ? mediaHeight * aspect
        : RevericSizes.dialogWidth;
    var stageWidth = math.max(mediaWidth, RevericSizes.dialogWidth);
    if (fixedStage) {
      // 中间窄栏从舞台上让出宽度，窗口总宽保持按 16:9 参考舞台算出的那一套。
      stageWidth = math.max(0.0, referenceWidth - asideGutter);
      // 视频下面还有一行播放控制条，画面让出这块；其他类型没有控制条，
      // 这块高度直接给画面，左侧预览区才和右侧面板一样高。
      final pictureExtent = isVideo
          ? referenceHeight
          : referenceHeight + _controlsGutter;
      if (wideStage) {
        // 先按高度铺满，超宽素材再按宽度收敛，始终等比。
        mediaWidth = math.min(stageWidth, pictureExtent * aspect);
        mediaHeight = mediaWidth / aspect;
      } else {
        // 音频没有画面比例：固定高度的条带居中，窗口尺寸仍与大画面一致。
        mediaWidth = math.min(stageWidth, RevericSizes.dialogWidth);
        mediaHeight = math.min(
          pictureExtent,
          RevericSizes.mediaPreviewAudioHeight,
        );
      }
    } else if (mediaWidth > maxWidth) {
      mediaWidth = maxWidth;
      mediaHeight = maxWidth / aspect;
      stageWidth = math.max(mediaWidth, RevericSizes.dialogWidth);
    }
    // 视频与音频下方有播放控制条；还没生成结果的片段有前后切换条。
    // 这几类在舞台外单独占一行，其余类型（图片）把这一行让给画面，
    // 切换按钮改浮在舞台角上——左侧整列高度对所有类型一致。
    final inlineControls =
        fixedStage &&
        (isVideo || (!empty && type == 'audio') || (empty && hasNavigation));
    final stageHeight = fixedStage
        ? (inlineControls ? referenceHeight : referenceHeight + _controlsGutter)
        : mediaHeight;
    // 左侧整列（舞台 + 控制条那一行）的总高，右侧面板按它对齐。
    final mediaColumnExtent =
        stageHeight + (inlineControls ? _controlsGutter : 0);
    // 舞台底色：默认用分镜视频预览那一套深色；素材取到主色后只染 38%，
    // 衬得住画面又不会把画面本身的颜色压掉。
    final tint = stageTint.data;
    final stageColor = tint == null
        ? colors.surfaceDim
        : Color.alphaBlend(tint.withValues(alpha: 0.38), colors.surfaceDim);
    // 音频没有画面，整块预览区都可以点击播放/暂停；视频同理，点留白也生效。
    final audio = !empty && type == 'audio';
    final tappable =
        !empty && ready.value && !failed.value && (isVideo || audio);
    final Widget media = empty
        ? placeholder!
        : isImage
        ? Image(
            image: imageFile!,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => RevericPlaceholder.error(
              title: context.t(LocaleKeys.mediaPreviewFailed),
            ),
          )
        : failed.value
        ? RevericPlaceholder.error(
            title: context.t(LocaleKeys.mediaPreviewFailed),
          )
        : !ready.value
        ? const Center(child: CircularProgressIndicator())
        : isVideo
        ? VideoPlayer(playback.player)
        : Center(
            // 音频只有一条声音：中间给播放/暂停，图标跟着播放器状态走。
            child: _AudioToggle(
              player: playback.player,
              onToggle: () => unawaited(playback.playOrPause()),
            ),
          );
    final dialog = Dialog(
      child: SizedBox(
        width: stageWidth + RevericSpacing.x2l * 2 + detailGutter + asideGutter,
        child: DialogFeedback.intrinsic(
          builder: (context) {
            Future<void> copy() async {
              try {
                // 写入原文件，而不是对话框里按窗口缩小后的画面。
                await copyImageToClipboard(
                  File(resolveFilePath()),
                  name: name,
                  clipboard: clipboard,
                );
                if (!context.mounted) {
                  return;
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: DialogToast(
                      variant: DialogToastVariant.success,
                      child: Text(context.t(LocaleKeys.commonCopied)),
                    ),
                  ),
                );
              } catch (error, stackTrace) {
                _log.error(
                  'copy image failed path=$path',
                  error: error,
                  stackTrace: stackTrace,
                );
                if (!context.mounted) {
                  return;
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: DialogToast(
                      variant: DialogToastVariant.error,
                      child: Text(context.t(LocaleKeys.commonCopyFailed)),
                    ),
                  ),
                );
              }
            }

            void openCopyMenu(Offset position) {
              unawaited(
                showRevericContextMenu(
                  context: context,
                  position: position,
                  entries: [
                    RevericMenuItem(
                      icon: RevericIcons.copy,
                      label: context.t(LocaleKeys.commonCopy),
                      onTap: () => unawaited(copy()),
                    ),
                  ],
                ),
              );
            }

            Future<void> togglePlayback() async {
              if (!ready.value ||
                  failed.value ||
                  playback.active.value != owner) {
                return;
              }
              if (playback.player.value.hasError) {
                return;
              }
              try {
                await playback.playOrPause();
              } catch (error, stackTrace) {
                _log.error(
                  'video shortcut failed',
                  error: error,
                  stackTrace: stackTrace,
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: DialogToast(
                        variant: DialogToastVariant.error,
                        child: Text(context.t(LocaleKeys.mediaPreviewFailed)),
                      ),
                    ),
                  );
                }
              }
            }

            // 拖标题栏挪窗口：整行都能抓，关闭键自己吃点击不受影响；
            // 限制窗口中心留在屏幕内，拖出去还能抓回来。
            void dragBy(Offset delta) {
              final screen = MediaQuery.sizeOf(context);
              final limitX = math.max(0.0, screen.width / 2 - 120);
              final limitY = math.max(0.0, screen.height / 2 - 120);
              drag.value = Offset(
                (drag.value.dx + delta.dx).clamp(-limitX, limitX),
                (drag.value.dy + delta.dy).clamp(-limitY, limitY),
              );
            }

            // 标题与关闭键横跨整行：右侧挂详情面板时不会被挤到中间。
            final header = MouseRegion(
              cursor: SystemMouseCursors.move,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) => dragBy(details.delta),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: typo.uiSemibold,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: RevericSpacing.sm),
                    RevericIconButton(
                      icon: RevericIcons.close,
                      tooltip: context.t(LocaleKeys.commonClose),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
            );
            final mediaColumn = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  // 音频没有画面、视频点留白也算：整块预览区都能播放/暂停。
                  onTap: tappable
                      ? () => unawaited(playback.playOrPause())
                      : null,
                  onSecondaryTapDown: isImage
                      ? (details) => openCopyMenu(details.globalPosition)
                      : null,
                  // 舞台尺寸固定（分镜视频那一套），画面按自身比例在其中居中：
                  // 整块舞台带边框与底色，图片（视频取首帧）有主色时染成主色，
                  // 取不到就是默认深色，两侧留白始终是舞台底色而不是窗口白底。
                  child: MouseRegion(
                    cursor: tappable
                        ? SystemMouseCursors.click
                        : MouseCursor.defer,
                    child: SizedBox(
                      height: stageHeight,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          color: stageColor,
                          borderRadius: BorderRadius.circular(
                            RevericRadius.x2l,
                          ),
                          border: Border.all(color: colors.border),
                        ),
                        // 没有播放控制条的预览（图片）把前后切换浮在舞台角上，
                        // 不额外占高度，舞台才能撑满和右侧面板对齐。
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Center(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  RevericRadius.large,
                                ),
                                child: SizedBox(
                                  width: mediaWidth,
                                  height: mediaHeight,
                                  child: media,
                                ),
                              ),
                            ),
                            if (!inlineControls &&
                                !empty &&
                                !ready.value &&
                                hasNavigation)
                              Positioned(
                                right: RevericSpacing.sm,
                                bottom: RevericSpacing.sm,
                                child: _StageNavigation(
                                  onPrevious: onPrevious,
                                  onNext: onNext,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (empty && hasNavigation)
                  // 还没生成结果时没有播放器，但同列表的前后切换照样给出来；
                  // 占住控制条那一行的高度，左侧整列与右侧面板等高。
                  SizedBox(
                    height: _controlsGutter,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        RevericIconButton(
                          icon: RevericIcons.skip_back,
                          tooltip: context.t(LocaleKeys.mediaPrevious),
                          onPressed: onPrevious,
                        ),
                        RevericIconButton(
                          icon: RevericIcons.skip_forward,
                          tooltip: context.t(LocaleKeys.mediaNext),
                          onPressed: onNext,
                        ),
                      ],
                    ),
                  ),
                // 播放器与缩略图还没就绪：先把控制条那一行空出来，避免加载完
                // 左侧整列比右侧面板矮一截、窗口高度也跟着跳。
                if (!empty && !ready.value && inlineControls)
                  const SizedBox(height: _controlsGutter),
                if (!empty && ready.value && !failed.value) ...[
                  const SizedBox(height: RevericSpacing.sm),
                  Row(
                    children: [
                      Expanded(
                        child: PlaybackControls(
                          player: playback.player,
                          onCompleted: isVideo && autoPlayNext && onNext != null
                              ? onNext
                              : null,
                        ),
                      ),
                      if (hasNavigation) ...[
                        const SizedBox(width: RevericSpacing.xs),
                        if (showAutoPlay)
                          RevericIconButton(
                            // 关闭态细线浅灰退到背景里，开启态换粗体黑字，一眼能分。
                            icon: autoPlayNext
                                ? RevericIcons.repeat_bold
                                : RevericIcons.repeat,
                            color: autoPlayNext
                                ? colors.textPrimary
                                : colors.textSubtle,
                            tooltip: context.t(
                              autoPlayNext
                                  ? LocaleKeys.mediaAutoPlayOff
                                  : LocaleKeys.mediaAutoPlay,
                            ),
                            onPressed: () =>
                                onAutoPlayNextChanged!(!autoPlayNext),
                          ),
                        RevericIconButton(
                          icon: RevericIcons.skip_back,
                          tooltip: context.t(LocaleKeys.mediaPrevious),
                          onPressed: onPrevious,
                        ),
                        RevericIconButton(
                          icon: RevericIcons.skip_forward,
                          tooltip: context.t(LocaleKeys.mediaNext),
                          onPressed: onNext,
                        ),
                      ],
                    ],
                  ),
                  if (isVideo)
                    Text(
                      context.t(LocaleKeys.mediaVideoShortcuts),
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                      textAlign: TextAlign.center,
                    ),
                ],
              ],
            );
            // 详情面板（以及中间窄栏）与媒体列等高：内容超出就在面板内部滚动。
            // 音频画面矮，面板单独给到可读高度，不跟着画面一起压扁；
            // 有底部面板时再按窗口剩余高度封顶，整窗不出现滚动条。
            final panelHeight = footer == null
                ? math.max(
                    mediaColumnExtent,
                    math.min(_detailMinHeight, screen.height * 0.55),
                  )
                : math.min(
                    math.max(
                      mediaColumnExtent,
                      math.min(_detailMinHeight, screen.height * 0.55),
                    ),
                    math.max(
                      260.0,
                      availableHeight - _chromeExtent - footerExtent,
                    ),
                  );
            final content = Padding(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.x2l,
                RevericSpacing.lg,
                RevericSpacing.x2l,
                RevericSpacing.x2l,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const SizedBox(height: RevericSpacing.md),
                  if (detail == null)
                    mediaColumn
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(child: mediaColumn),
                        if (aside case final asidePanel?) ...[
                          const SizedBox(width: RevericSpacing.lg),
                          SizedBox(
                            width: mediaPreviewReferencesWidth,
                            height: panelHeight,
                            child: asidePanel,
                          ),
                        ],
                        const SizedBox(width: RevericSpacing.lg),
                        SizedBox(
                          width: mediaPreviewDetailWidth,
                          height: panelHeight,
                          child: detail,
                        ),
                      ],
                    ),
                  if (footer case final footerWidget?) ...[
                    const SizedBox(height: _footerGap),
                    SizedBox(height: _footerHeight, child: footerWidget),
                  ],
                ],
              ),
            );
            if (!isVideo) {
              return content;
            }
            return CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.space,
                  includeRepeats: false,
                ): togglePlayback,
              },
              child: Focus(autofocus: true, child: content),
            );
          },
        ),
      ),
    );
    // 拖动只重绘位移这一层：播放器与右侧面板不跟着重建，挪窗不卡。
    return ValueListenableBuilder<Offset>(
      valueListenable: drag,
      builder: (context, offset, child) =>
          Transform.translate(offset: offset, child: child),
      child: dialog,
    );
  }
}

/// 音频预览中央的播放/暂停：图标只看播放器状态，点击由预览区统一处理。
class _AudioToggle extends HookWidget {
  const _AudioToggle({required this.player, required this.onToggle});
  final VideoPlayerController player;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final value = useValueListenable(player);
    final colors = RevericTheme.colorsOf(context);
    final playing = value.isPlaying;
    return GestureDetector(
      onTap: onToggle,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            // 半透明页面底色：主题色舞台偏深时，深色图标也能看清。
            color: colors.surface.withValues(alpha: 0.7),
            border: Border.all(color: colors.accent, width: 2),
          ),
          child: Center(
            // 三角形视觉重心偏左，未播放时右移几像素才落在圆心。
            child: Padding(
              padding: EdgeInsets.only(left: playing ? 0 : 3),
              child: RevericIcon(
                playing ? RevericIcons.pause : RevericIcons.play_arrow,
                size: 34,
                color: colors.accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 没有播放控制条的预览（图片）把前后切换浮在舞台右下角，不额外占列高。
class _StageNavigation extends StatelessWidget {
  const _StageNavigation({this.onPrevious, this.onNext});
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(RevericRadius.pill),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIconButton(
            icon: RevericIcons.skip_back,
            tooltip: context.t(LocaleKeys.mediaPrevious),
            onPressed: onPrevious,
          ),
          RevericIconButton(
            icon: RevericIcons.skip_forward,
            tooltip: context.t(LocaleKeys.mediaNext),
            onPressed: onNext,
          ),
        ],
      ),
    );
  }
}

/// 预览舞台的底色来源：图片直接取主色，视频取第 0 帧（与卡片缩略图共用
/// 同一份缓存）再取主色；取不到就把默认底色交给调用方。
Future<Color?> _stageBackdropTint({
  required String storedPath,
  required File? file,
  required bool isVideo,
  required MediaPathResolver resolver,
}) async {
  if (file == null) {
    return null;
  }
  try {
    if (!isVideo) {
      return await mediaBackdropColor(file.path);
    }
    // 视频缩略图按素材库相对路径抽帧，临时渲染文件不在库里会直接抛错。
    if (resolver is! MediaLibraryService) {
      return null;
    }
    final frame = await resolver.videoThumbnail(storedPath);
    return await mediaBackdropColor(frame.path);
  } catch (_) {
    // 底色只是装饰：抽帧失败、临时文件都退回默认色，不影响预览本身。
    return null;
  }
}

double? _aspect(int? width, int? height) =>
    width != null && height != null && width > 0 && height > 0
    ? width / height
    : null;
