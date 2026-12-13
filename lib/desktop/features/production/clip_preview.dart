// 职责: 打开制作片段的预览窗口 — 媒体播放，右侧带提示词编辑与台词清单，底部提交问题。
// 关联文件:
//   lib/desktop/features/production/grid/card.dart
//   lib/desktop/features/production/clip_preview_panel.dart
//   lib/desktop/features/production/clip_issue_panel.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/shared/services/production/canvas_service.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:material_ui/material_ui.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../asset/media_preview.dart';
import 'clip_issue_panel.dart';
import 'clip_preview_panel.dart';

/// 片段预览：标题用片段名，右侧面板展示这次生成的提示词与该段台词。
///
/// 没有提示词的片段（人物/地点肖像这类由档案组装的）只当普通预览，不给空输入框。
Future<void> previewProductionClip(
  BuildContext context, {
  required ProductionCanvasService service,
  required CanvasNode node,
  required ProductionClipRow clip,
  required String assetId,
}) async {
  final asset = await service.requireAsset(assetId);
  final file = await service.requireFile(asset.path!, type: asset.type);
  if (!context.mounted) {
    return;
  }
  final title = clip.title.trim();
  final hasPrompt = clip.prompt.trim().isNotEmpty;
  await showDialog<void>(
    context: context,
    builder: (_) => MediaPreviewDialog.file(
      path: file.path,
      type: file.type,
      name: title.isEmpty ? file.name : title,
      autoplay: file.type == 'video',
      pathResolver: service.library,
      detail: hasPrompt
          ? ProductionClipPreviewPanel(service: service, node: node, clip: clip)
          : null,
      footer: ProductionClipIssuePanel(service: service, clip: clip),
    ),
  );
}
