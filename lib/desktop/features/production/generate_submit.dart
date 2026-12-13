// 职责: 保存后的制作片段按类型提交一次生成，视频额外检查参考图是否需先上传。
// 关联文件:
//   lib/desktop/features/production/composer.dart
//   lib/desktop/features/production/clip_preview_panel.dart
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
  required WidgetRef ref,
  required ProductionCanvasService service,
  required String nodeId,
  required String kind,
  bool draft = false,
}) async {
  switch (kind) {
    case canvasNodeTypeImage:
      final preview = await ProductionImageGenerateOrchestrator().preview(
        service,
        nodeId,
      );
      if (!context.mounted) {
        return;
      }
      await ref
          .read(imageTaskServiceProvider)
          .submit(
            novelId: preview.novelId,
            sourceType: preview.sourceType,
            sourceId: preview.sourceId,
            request: preview.request,
          );
    case canvasNodeTypeAudio:
      final preview = await ProductionAudioGenerateOrchestrator().preview(
        service,
        nodeId,
      );
      if (!context.mounted) {
        return;
      }
      await ref
          .read(audioTaskServiceProvider)
          .submit(
            novelId: preview.novelId,
            sourceType: preview.sourceType,
            sourceId: preview.sourceId,
            request: preview.request,
          );
    default:
      final operation = ProductionGenerateOrchestrator();
      final preview = await operation.preview(service, nodeId, draft: draft);
      if (!context.mounted) {
        return;
      }
      final tasks = await ref.read(videoTaskServiceProvider.future);
      final needsStorage = await tasks.needsReferenceUpload(
        providerId: preview.providerId,
        modelId: preview.request.modelId,
        assetIds: preview.inputs.map((input) => input.assetId),
      );
      if (needsStorage &&
          (!context.mounted ||
              !await ensureReferenceStorage(
                context,
                ref.read(referenceStorageServiceProvider),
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
              ))) {
        return;
      }
      await operation.submit(
        service,
        tasks,
        preview,
        acknowledgeReferenceUpload: true,
      );
  }
}
