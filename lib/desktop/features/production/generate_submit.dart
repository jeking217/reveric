// 职责: 保存后的制作片段按类型提交一次生成，视频额外检查参考图是否需先上传。
// 关联文件:
//   lib/desktop/features/production/composer.dart
//   lib/desktop/features/production/clip_preview_panel.dart
//   lib/desktop/features/production/clip_issue_panel.dart
//   lib/shared/services/production/generate_orchestrator.dart
//   lib/shared/services/production/image_generate_orchestrator.dart
//   lib/shared/services/production/audio_generate_orchestrator.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/models/video/request.dart';
import '../../../shared/providers/production_audio.dart';
import '../../../shared/providers/production_images.dart';
import '../../../shared/providers/video_tasks.dart';
import '../../../shared/services/production/audio_generate_orchestrator.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/generate_orchestrator.dart';
import '../../../shared/services/production/image_generate_orchestrator.dart';
import 'storage_dialog.dart' show ensureReferenceStorage;

/// 把片段当前草稿提交成一次生成任务；调用方负责先保存草稿。
///
/// 结果进入该片段的结果列表，采用仍由用户决定，与画布内生成一致。
Future<void> submitProductionGeneration(
  BuildContext context, {
  required ProductionCanvasService service,
  required String nodeId,
  required String kind,
  bool draft = false,
}) {
  return submitProductionGenerationDetached(
    ProviderScope.containerOf(context, listen: false),
    context: context,
    service: service,
    nodeId: nodeId,
    kind: kind,
    draft: draft,
  );
}

/// 不依赖界面提交一次生成，返回是否真的提交成功。
///
/// 问题反馈修完提示词要自动重新生成一次，而那时预览窗口可能已经关掉：
/// 服务都从 [container] 取，[context] 只用来弹参考素材上传确认——没有界面
/// 时直接放弃提交（返回 false），让调用方把「手动重新生成」写进问题结论。
Future<bool> submitProductionGenerationDetached(
  ProviderContainer container, {
  required ProductionCanvasService service,
  required String nodeId,
  required String kind,
  BuildContext? context,
  bool draft = false,
}) async {
  switch (kind) {
    case canvasNodeTypeImage:
      final preview = await ProductionImageGenerateOrchestrator().preview(
        service,
        nodeId,
      );
      await container
          .read(imageTaskServiceProvider)
          .submit(
            novelId: preview.novelId,
            sourceType: preview.sourceType,
            sourceId: preview.sourceId,
            request: preview.request,
          );
      return true;
    case canvasNodeTypeAudio:
      final preview = await ProductionAudioGenerateOrchestrator().preview(
        service,
        nodeId,
      );
      await container
          .read(audioTaskServiceProvider)
          .submit(
            novelId: preview.novelId,
            sourceType: preview.sourceType,
            sourceId: preview.sourceId,
            request: preview.request,
          );
      return true;
    default:
      final operation = ProductionGenerateOrchestrator();
      final preview = await operation.preview(service, nodeId, draft: draft);
      final tasks = await container.read(videoTaskServiceProvider.future);
      final needsStorage = await tasks.needsReferenceUpload(
        providerId: preview.providerId,
        modelId: preview.request.modelId,
        assetIds: preview.inputs.map((input) => input.assetId),
      );
      if (needsStorage) {
        final host = context;
        if (host == null || !host.mounted) {
          return false;
        }
        final ready = await ensureReferenceStorage(
          host,
          container.read(referenceStorageServiceProvider),
          providerId: preview.providerId,
          modelId: preview.request.modelId,
          inputs: preview.inputs
              .map(
                (input) => VideoInput(
                  role: input.role,
                  assetId: input.assetId,
                  mimeType: input.mimeType,
                ),
              )
              .toList(),
        );
        if (!ready) {
          return false;
        }
      }
      await operation.submit(
        service,
        tasks,
        preview,
        acknowledgeReferenceUpload: true,
      );
      return true;
  }
}
