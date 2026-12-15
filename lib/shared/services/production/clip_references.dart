// 职责: 汇总分镜实际引用的图片 / 语音 / 视频素材，供预览窗口的「引用素材」面板展示。
// 关联文件:
//   lib/desktop/features/production/clip_references_panel.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/voices.dart
//   lib/shared/models/production/input.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/error-handling.md
import 'dart:io';

import '../../database/app_database.dart' show AssetRow;
import '../../database/novel_content_database.dart';
import '../../models/production/asset_attributes.dart';
import '../../models/storyboard/prompt.dart';
import '../../models/video/request.dart';
import '../storyboard/service.dart';
import 'canvas_service.dart';
import 'voices.dart';

/// 预览「引用素材」面板里的一行：分镜实际引用的图片 / 语音 / 视频素材。
class ProductionClipReference {
  const ProductionClipReference({
    required this.assetId,
    required this.title,
    required this.type,
    required this.role,
    this.middleFrameIndex,
    this.asset,
    this.tag,
    this.missing = false,
  });

  /// 引用的资产；来源节点还没生成结果等情况下可能为 null。
  final String? assetId;

  /// 解析到的资产记录，供面板显示缩略图并打开预览；缺失时为 null。
  final AssetRow? asset;

  /// 图片素材的标签（技能 / 形象 / 生物 / 道具 / 场景）；未标记时为 null。
  final AssetMediaTag? tag;

  /// 素材标题（资产名；取不到时退回来源片段名或资产 id）。
  final String title;

  /// 素材类型：image / video / audio。
  final String type;

  /// 在本次生成里的用途（首帧 / 参考图 / 参考音频等）。
  final VideoInputRole role;

  /// 中间帧在输入里的 1 基序号。
  final int? middleFrameIndex;

  /// 引用的素材当前不可用（已删除或来源节点尚未生成），面板仍把它列出来。
  final bool missing;
}

extension ProductionClipReferences on ProductionCanvasService {
  /// 按输入顺序列出片段的全部引用素材；角色输入附带的参考语音紧跟在图片后。
  Future<List<ProductionClipReference>> clipReferences(
    ProductionClipRow clip,
  ) async {
    final references = <ProductionClipReference>[];
    final promptLabels = _promptReferenceLabels(clip.prompt);
    final inputs = clip.inputs;
    for (final input in inputs.where((input) => !input.isPrompt)) {
      AssetRow? asset;
      try {
        asset = await inputAsset(input);
      } on StoryboardException {
        asset = null;
      } on FileSystemException {
        asset = null;
      }
      references.add(
        ProductionClipReference(
          assetId:
              asset?.id ??
              (input.refType == ProductionInputType.asset ? input.refId : null),
          title: await _referenceTitle(
            input,
            asset,
            promptLabel: promptLabels[input.id],
          ),
          type: input.role.kind.name,
          role: input.role,
          middleFrameIndex: input.middleFrameIndex(inputs),
          asset: asset,
          tag: AssetAttributes.fromMetadata(asset?.metadataJson).tag,
          missing: asset == null,
        ),
      );
      final voiceAssetId = input.voiceAssetId;
      if (voiceAssetId != null) {
        references.add(await _voiceReference(input, voiceAssetId));
      }
    }
    return references;
  }

  /// 提示词里该输入对应的引用标签（用户看到的 @名称），与预览面板标题保持一致。
  Map<String, String> _promptReferenceLabels(String source) {
    final labels = <String, String>{};
    try {
      for (final part in StoryboardPrompt.parse(source).references) {
        final label = part.label?.trim() ?? '';
        if (label.isNotEmpty) {
          labels[part.identity] = label;
        }
      }
    } on FormatException {
      // 提示词里可能还留着不完整的标签；解析失败时按资产名 / 来源名兜底。
    }
    return labels;
  }

  /// 素材标题：优先提示词里的引用标签，其次资产名、来源片段标题，最后退回引用 id。
  Future<String> _referenceTitle(
    ProductionInput input,
    AssetRow? asset, {
    String? promptLabel,
  }) async {
    final label = promptLabel?.trim() ?? '';
    if (label.isNotEmpty) {
      return label;
    }
    final name = asset?.name.trim() ?? '';
    if (name.isNotEmpty) {
      return name;
    }
    if (input.refType == ProductionInputType.node) {
      final node = await db.canvasDao.getNodeById(input.refId);
      final clip = node?.clipId == null
          ? null
          : await shots.getShot(node!.clipId!);
      final title = clip?.title.trim() ?? '';
      if (title.isNotEmpty) {
        return title;
      }
    }
    return input.refId;
  }

  /// 角色参考语音：标题是「角色名 · 音色名」，取不到时退回音频资产名。
  Future<ProductionClipReference> _voiceReference(
    ProductionInput input,
    String voiceAssetId,
  ) async {
    String? title;
    AssetRow? asset;
    try {
      final character = await inputCharacter(input);
      final voice = (character?.voices ?? const <CharacterVoice>[])
          .where((voice) => voice.assetId == voiceAssetId)
          .firstOrNull;
      final resolved = await library.database.assetDao.getAsset(voiceAssetId);
      asset = resolved;
      final voiceName = voice != null && voice.name.isNotEmpty
          ? voice.name
          : resolved?.name;
      title = character == null || voiceName == null || voiceName.isEmpty
          ? voiceName
          : '${character.name} · $voiceName';
    } on StoryboardException {
      title = null;
    }
    final trimmed = title?.trim() ?? '';
    return ProductionClipReference(
      assetId: voiceAssetId,
      title: trimmed.isEmpty ? voiceAssetId : trimmed,
      type: 'audio',
      role: VideoInputRole.reference_audio,
      asset: asset,
      missing: title == null,
    );
  }
}
