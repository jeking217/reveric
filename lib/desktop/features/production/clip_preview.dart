// 职责: 打开制作片段的预览窗口 — 媒体播放，右侧带提示词编辑与台词清单，底部问题反馈与历史版本，支持前后切换。
// 关联文件:
//   lib/desktop/features/production/grid/card.dart
//   lib/desktop/features/production/clip_preview_panel.dart
//   lib/desktop/features/production/clip_references_panel.dart
//   lib/desktop/features/production/clip_issue_panel.dart
//   lib/desktop/features/production/clip_version_panel.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/services/production/canvas_service.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../asset/media_preview.dart';
import 'clip_issue_panel.dart';
import 'clip_preview_panel.dart';
import 'clip_references_panel.dart';
import 'clip_version_panel.dart';
import 'support.dart' show productionRun;
import 'upload.dart' show pickProductionResult, uploadProductionResult;

final _log = AppLogger.forModule('Production');

/// 预览可以在同一列表里前后切换的一条片段。
typedef ProductionPreviewTarget = ({
  CanvasNode node,
  ProductionClipRow clip,

  /// 这一条现在要放的素材；还没生成结果时为 null，窗口改画空画面槽。
  String? assetId,
});

/// 片段预览：标题用片段名，右侧面板展示这次生成的提示词与该段台词。
///
/// 人物 / 地点 / 图鉴 / 视频 / 图片 / 音频 / 分镜共用这一套窗口与功能，
/// 只有媒体区不同；还没生成结果的片段也能打开，媒体区画成空画面槽。
/// 同列表的片段靠底部按钮前后切换。
///
/// [followAdopted] 为 true 时跟随片段采用的素材（列表页语义）；从任务面板
/// 打开某一条生成结果时传 false，窗口停留在用户点开的那份结果上。
///
/// 看历史版本不再另开一层窗口：同一个窗口内换画面并标出「正在查看 V6」，
/// 关一次就能关掉，不会出现关一次只退一层的情况。
Future<void> previewProductionClip(
  BuildContext context, {
  required ProductionCanvasService service,
  required List<ProductionPreviewTarget> targets,
  required int index,
  bool followAdopted = true,
}) {
  if (index >= 0 && index < targets.length) {
    _log.debug(
      'preview clip open targets=${targets.length} index=$index '
      'clip=${targets[index].clip.id} asset=${targets[index].assetId} '
      'followAdopted=$followAdopted',
    );
  }
  return showDialog<void>(
    context: context,
    builder: (_) => _ClipPreviewFlow(
      service: service,
      targets: targets,
      index: index,
      followAdopted: followAdopted,
    ),
  );
}

/// 预览窗口本体：保留当前在同列表里的位置，切片段时重新解析文件。
class _ClipPreviewFlow extends StatefulWidget {
  const _ClipPreviewFlow({
    required this.service,
    required this.targets,
    required this.index,
    required this.followAdopted,
  });
  final ProductionCanvasService service;
  final List<ProductionPreviewTarget> targets;
  final int index;
  final bool followAdopted;

  @override
  State<_ClipPreviewFlow> createState() => _ClipPreviewFlowState();
}

class _ClipPreviewFlowState extends State<_ClipPreviewFlow> {
  /// 打开时的一份拷贝：生成结果写回后要就地更新当前片段的素材。
  late final List<ProductionPreviewTarget> _targets = [...widget.targets];
  late int _index = widget.index;
  late Future<_ResolvedTarget> _resolved = _resolve();

  /// 正在查看的历史版本（素材 id 与版本号）；为 null 时看的是片段采用的素材。
  String? _viewingAssetId;
  int? _viewingVersion;

  /// 上一个已解析好的片段：切片段时先留着旧画面，不闪一版加载中。
  _ResolvedTarget? _shown;

  /// 订阅当前片段行：重新生成完成后 adoptedAssetId 变化，预览直接换新素材。
  StreamSubscription<ProductionClipRow?>? _clipWatch;

  /// 拖动后的窗口位置：整个预览会话共用一个，切片段、换历史版本都不跳回中心。
  final ValueNotifier<Offset> _dragOffset = ValueNotifier(Offset.zero);

  /// 自动播放：开启后当前视频播完自动切到同列表的下一条；
  /// 整个预览会话共用，切片段重建窗口后保持开启。
  bool _autoPlay = false;

  @override
  void initState() {
    super.initState();
    _watchAdopted();
  }

  @override
  void dispose() {
    unawaited(_clipWatch?.cancel());
    _dragOffset.dispose();
    super.dispose();
  }

  Future<_ResolvedTarget> _resolve() async {
    final target = _targets[_index];
    final assetId = _viewingAssetId ?? target.assetId;
    if (assetId == null) {
      // 还没生成结果：窗口照样打开，媒体区交给空画面槽。
      return (target: target, file: null);
    }
    final asset = await widget.service.requireAsset(assetId);
    final file = await widget.service.requireFile(
      asset.path!,
      type: asset.type,
    );
    return (target: target, file: file);
  }

  /// 片段采用了新结果就换素材；窗口不关，用户能直接看到生成完的这一条。
  ///
  /// 任务面板点开的是一条具体结果，不跟随采用状态，免得看着看着被换成别的素材。
  void _watchAdopted() {
    unawaited(_clipWatch?.cancel());
    if (!widget.followAdopted) {
      return;
    }
    final clipId = _targets[_index].clip.id;
    _clipWatch =
        (widget.service.db.select(widget.service.db.productionClips)
              ..where((table) => table.id.equals(clipId)))
            .watchSingleOrNull()
            .listen((row) {
              final assetId = row?.adoptedAssetId;
              if (!mounted || row == null || assetId == null) {
                return;
              }
              // 切片段后旧订阅可能还在路上，按 id 再确认一次。
              final current = _targets[_index];
              if (current.clip.id != clipId || current.assetId == assetId) {
                return;
              }
              setState(() {
                _targets[_index] = (
                  node: current.node,
                  clip: row,
                  assetId: assetId,
                );
                // 正在看历史版本时先不换画面，只记下新的采用结果：
                // 「回到当前」按它解析，不会退回到旧素材。
                if (_viewingAssetId == null) {
                  _resolved = _resolve();
                }
              });
            });
  }

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= _targets.length) {
      return;
    }
    setState(() {
      _index = next;
      // 换片段就看新片段采用的素材，不带着上一镜的历史版本过去。
      _viewingAssetId = null;
      _viewingVersion = null;
      _resolved = _resolve();
    });
    _watchAdopted();
  }

  /// 点历史版本里的某一条：原地换成它，先看再决定要不要采用。
  ///
  /// 只在当前窗口内换画面，不叠一层新窗口：关一次就退出预览，
  /// 片段采用的素材也不会因为看片被改掉。
  void _viewVersion(String assetId, int version) {
    // 点的就是片段采用的那条：等同「回到当前」，不留正在查看的标记。
    if (assetId == _targets[_index].assetId) {
      _backToAdopted();
      return;
    }
    if (assetId == _viewingAssetId) {
      return;
    }
    setState(() {
      _viewingAssetId = assetId;
      _viewingVersion = version;
      _resolved = _resolve();
    });
  }

  /// 从历史版本回到片段当前采用的素材。
  void _backToAdopted() {
    if (_viewingAssetId == null) {
      return;
    }
    setState(() {
      _viewingAssetId = null;
      _viewingVersion = null;
      _resolved = _resolve();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ResolvedTarget>(
      future: _resolved,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Dialog(
            child: Padding(
              padding: const EdgeInsets.all(RevericSpacing.x2l),
              child: Text(
                context.t(LocaleKeys.productionFailed),
                style: RevericTheme.typographyOf(context).uiSmall,
              ),
            ),
          );
        }
        final resolved = snapshot.data;
        if (resolved != null) {
          _shown = resolved;
        }
        final visible = resolved ?? _shown;
        if (visible == null) {
          return const Dialog(
            child: SizedBox(
              width: 160,
              height: 120,
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        final target = visible.target;
        final file = visible.file;
        final clip = target.clip;
        final title = clip.title.trim();
        // 看历史版本时在标题后缀上版本号，一眼看出现在放的不是采用的那条。
        final viewing = _viewingVersion;
        final versionTag = viewing == null
            ? null
            : context.t(
                LocaleKeys.productionVersionsNumber,
                namedArgs: {'number': '$viewing'},
              );
        final baseName = title.isEmpty
            ? context.t(LocaleKeys.productionPreviewUntitled)
            : title;
        // 所有类别共用这一套窗口：右侧提示词与台词、底部问题与历史版本；
        // 差别只在媒体区放的是什么，图片按自身比例等比显示。
        final detail = ProductionClipPreviewPanel(
          service: widget.service,
          node: target.node,
          clip: clip,
        );
        // 媒体与详情面板之间的「引用素材」窄栏：窗口总宽不变，舞台让出这一栏。
        final referencesPanel = ProductionClipReferencesPanel(
          service: widget.service,
          clip: clip,
        );
        final footer = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 问题反馈与记录占媒体那一列的宽度；历史版本按右侧台词面板的宽度
            // 固定一栏，右边界与上方的台词面板对齐，正好落在它下面。
            Expanded(
              child: ProductionClipIssuePanel(
                service: widget.service,
                node: target.node,
                clip: clip,
              ),
            ),
            const SizedBox(width: RevericSpacing.lg),
            SizedBox(
              width: mediaPreviewDetailWidth,
              child: ProductionClipVersionPanel(
                service: widget.service,
                node: target.node,
                clip: clip,
                viewingAssetId: _viewingAssetId,
                onPreview: _viewVersion,
                onBackToCurrent: _viewingAssetId == null
                    ? null
                    : _backToAdopted,
              ),
            ),
          ],
        );
        final onPrevious = _index > 0 ? () => _step(-1) : null;
        final onNext = _index < _targets.length - 1 ? () => _step(1) : null;
        if (file == null) {
          // 还没生成结果也进同一个窗口：媒体区换成空画面槽，其余照旧可用。
          return MediaPreviewDialog.placeholder(
            key: ValueKey('production-clip-empty-${clip.id}'),
            name: versionTag == null ? baseName : '$baseName · $versionTag',
            pathResolver: widget.service.library,
            placeholder: _ClipPreviewEmptyStage(
              service: widget.service,
              node: target.node,
            ),
            aside: referencesPanel,
            detail: detail,
            footer: footer,
            showNavigation: true,
            onPrevious: onPrevious,
            onNext: onNext,
            dragOffset: _dragOffset,
          );
        }
        return MediaPreviewDialog.file(
          // 切片段、换历史版本都要整体重建：播放器、面板按新素材重新初始化。
          key: ValueKey(file.path),
          path: file.path,
          type: file.type,
          name: versionTag == null ? baseName : '$baseName · $versionTag',
          autoplay: file.type == 'video',
          autoPlayNext: file.type == 'video' && _autoPlay,
          onAutoPlayNextChanged: (value) {
            if (value != _autoPlay) {
              setState(() => _autoPlay = value);
            }
          },
          pathResolver: widget.service.library,
          aside: referencesPanel,
          detail: detail,
          footer: footer,
          showNavigation: true,
          onPrevious: onPrevious,
          onNext: onNext,
          dragOffset: _dragOffset,
        );
      },
    );
  }
}

/// 还没生成结果时的画面槽：沿用卡片空态的上传 / 资产库入口，再补一句说明。
///
/// 空槽就是这一镜现在没有画面，做了上传或采用之后预览会跟着换上新素材。
class _ClipPreviewEmptyStage extends StatelessWidget {
  const _ClipPreviewEmptyStage({required this.service, required this.node});
  final ProductionCanvasService service;
  final CanvasNode node;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.all(RevericSpacing.x2l),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RevericIcon(
              node.type == canvasNodeTypeImage
                  ? RevericIcons.image
                  : RevericIcons.movie_outlined,
              size: 36,
              color: colors.textSubtle,
            ),
            const SizedBox(height: RevericSpacing.sm),
            Text(
              context.t(LocaleKeys.productionPreviewNoResult),
              style: typo.uiSemibold.copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: RevericSpacing.xxs),
            Text(
              context.t(LocaleKeys.productionPreviewNoResultHint),
              textAlign: TextAlign.center,
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: RevericSpacing.md),
            Wrap(
              spacing: RevericSpacing.xs,
              runSpacing: RevericSpacing.xs,
              alignment: WrapAlignment.center,
              children: [
                RevericButton.text(
                  icon: RevericIcons.upload,
                  label: context.t(LocaleKeys.commonUpload),
                  size: RevericButtonSize.compact,
                  onPressed: () => productionRun(
                    context,
                    () => uploadProductionResult(context, service, node),
                  ),
                ),
                RevericButton.text(
                  icon: RevericIcons.folder_outlined,
                  label: context.t(LocaleKeys.productionAssets),
                  size: RevericButtonSize.compact,
                  onPressed: () => productionRun(
                    context,
                    () => pickProductionResult(context, service, node),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

typedef _ResolvedTarget = ({
  ProductionPreviewTarget target,

  /// 这一条要放的媒体文件；还没生成结果时为 null，媒体区给空画面槽。
  ProductionMediaFile? file,
});
