// 职责: 打开制作片段的预览窗口 — 媒体播放，右侧带提示词编辑与台词清单，底部问题反馈与历史版本，支持前后切换。
// 关联文件:
//   lib/desktop/features/production/grid/card.dart
//   lib/desktop/features/production/clip_preview_panel.dart
//   lib/desktop/features/production/clip_issue_panel.dart
//   lib/desktop/features/production/clip_version_panel.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/services/production/canvas_service.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../asset/media_preview.dart';
import 'clip_issue_panel.dart';
import 'clip_preview_panel.dart';
import 'clip_version_panel.dart';

/// 预览可以在同一列表里前后切换的一条片段。
typedef ProductionPreviewTarget = ({
  CanvasNode node,
  ProductionClipRow clip,
  String assetId,
});

/// 片段预览：标题用片段名，右侧面板展示这次生成的提示词与该段台词。
///
/// 传入同列表里已采用结果的片段即可用底部按钮前后切换；没有提示词的片段
/// （人物/地点肖像这类由档案组装的）只当普通预览，不给空输入框。
///
/// [followAdopted] 为 true 时跟随片段采用的素材（列表页语义）；从任务面板
/// 打开某一条生成结果时传 false，窗口停留在用户点开的那份结果上。
Future<void> previewProductionClip(
  BuildContext context, {
  required ProductionCanvasService service,
  required List<ProductionPreviewTarget> targets,
  required int index,
  bool followAdopted = true,
}) {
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

  /// 上一个已解析好的片段：切片段时先留着旧画面，不闪一版加载中。
  _ResolvedTarget? _shown;

  /// 订阅当前片段行：重新生成完成后 adoptedAssetId 变化，预览直接换新素材。
  StreamSubscription<ProductionClipRow?>? _clipWatch;

  @override
  void initState() {
    super.initState();
    _watchAdopted();
  }

  @override
  void dispose() {
    unawaited(_clipWatch?.cancel());
    super.dispose();
  }

  Future<_ResolvedTarget> _resolve() async {
    final target = _targets[_index];
    final asset = await widget.service.requireAsset(target.assetId);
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
                _resolved = _resolve();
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
      _resolved = _resolve();
    });
    _watchAdopted();
  }

  /// 点历史版本里的某一条：先看它，别急着采用。
  ///
  /// 另开一层预览而不是直接换当前画面：关掉就回到原来那一条，
  /// 片段采用的素材不会被看片顺手改掉。
  void _openVersion(String assetId) {
    final target = _targets[_index];
    unawaited(
      previewProductionClip(
        context,
        service: widget.service,
        targets: [(node: target.node, clip: target.clip, assetId: assetId)],
        index: 0,
        followAdopted: false,
      ),
    );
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
        final hasPrompt = clip.prompt.trim().isNotEmpty;
        return MediaPreviewDialog.file(
          // 切片段要整体重建：播放器、面板都按新片段重新初始化。
          key: ValueKey(file.path),
          path: file.path,
          type: file.type,
          name: title.isEmpty ? file.name : title,
          autoplay: file.type == 'video',
          pathResolver: widget.service.library,
          detail: hasPrompt
              ? ProductionClipPreviewPanel(
                  service: widget.service,
                  node: target.node,
                  clip: clip,
                )
              : null,
          footer: Row(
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
                  onPreview: _openVersion,
                ),
              ),
            ],
          ),
          showNavigation: true,
          onPrevious: _index > 0 ? () => _step(-1) : null,
          onNext: _index < _targets.length - 1 ? () => _step(1) : null,
        );
      },
    );
  }
}

typedef _ResolvedTarget = ({
  ProductionPreviewTarget target,
  ProductionMediaFile file,
});
