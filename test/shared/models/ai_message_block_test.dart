// 职责: AI 消息块模型测试 — 验证思考块 signature 与图片资产 ID 的序列化保留
// 关联文件:
//   lib/shared/models/ai_message_block.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/ai_message_block.dart';

void main() {
  test('image asset survives patching and chat history serialization', () {
    const original = AiImageBlock(id: 'image', prompt: 'portrait');
    final updated = original.copyWith(
      assetId: 'asset-1',
      localFilePath: 'images/a.png',
      status: AiImageStatus.success,
    );
    final restored = AiMessageBlock.fromJson(updated.toJson()) as AiImageBlock;
    expect(restored.assetId, 'asset-1');
    expect(restored.copyWith(prompt: 'edited').assetId, 'asset-1');
    expect(
      (AiMessageBlock.fromJson(original.toJson()) as AiImageBlock).assetId,
      isNull,
    );
  });
  group('AiThinkingBlock', () {
    test('serializes and restores signature and encrypted contents', () {
      const block = AiThinkingBlock(
        id: 'thinking_1',
        text: 'reasoning',
        signature: 'sig123',
        encryptedContents: ['enc_a', 'enc_b'],
      );

      final json = block.toJson();
      expect(json['kind'], 'thinking');
      expect(json['text'], 'reasoning');
      expect(json['signature'], 'sig123');
      expect(json['encryptedContents'], ['enc_a', 'enc_b']);

      final restored = AiMessageBlock.fromJson(json);
      expect(restored, isA<AiThinkingBlock>());
      final thinking = restored as AiThinkingBlock;
      expect(thinking.text, 'reasoning');
      expect(thinking.signature, 'sig123');
      expect(thinking.encryptedContents, ['enc_a', 'enc_b']);
    });
  });

  group('AiImageGalleryBlock', () {
    test('图片快照与基本信息在会话历史里完整往返', () {
      const block = AiImageGalleryBlock(
        id: 'gallery_1',
        items: [
          AiGalleryImageItem(
            assetId: 'ast_1',
            name: '苏晚｜定妆四视图｜校医院-1.jpg',
            path: 'file_workspaces/scr_1/images/gen_1-0.jpg',
            width: 896,
            height: 1152,
            bytes: 299558,
            model: 'qwen-image-2.1-turbo',
            prompt: '视觉风格：真人都市生活剧影像',
            createdAt: 1796997239,
          ),
          AiGalleryImageItem(
            assetId: 'ast_2',
            name: '林越｜状态｜拳场打完满头汗-1.jpg',
            createdAt: 1796995938,
          ),
        ],
      );

      final json = block.toJson();
      expect(json['kind'], 'image_gallery');

      final restored = AiMessageBlock.fromJson(json) as AiImageGalleryBlock;
      expect(restored.id, 'gallery_1');
      expect(restored.items, hasLength(2));
      final first = restored.items.first;
      expect(first.assetId, 'ast_1');
      expect(first.name, '苏晚｜定妆四视图｜校医院-1.jpg');
      expect(first.path, 'file_workspaces/scr_1/images/gen_1-0.jpg');
      expect(first.width, 896);
      expect(first.height, 1152);
      expect(first.bytes, 299558);
      expect(first.model, 'qwen-image-2.1-turbo');
      expect(first.prompt, '视觉风格：真人都市生活剧影像');
      expect(first.createdAt, 1796997239);
      // 缺省字段不写进 JSON，回放时仍是 null 而不是 0。
      expect(first.toJson().containsKey('path'), isTrue);
      expect(restored.items.last.width, isNull);
      expect(restored.items.last.path, isNull);
    });
  });
}
