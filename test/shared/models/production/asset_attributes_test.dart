// 职责: 验证图片素材附加属性（标签 / 使用剧集 / 备注）的元数据读写与缺省回退。
// 关联文件:
//   lib/shared/models/production/asset_attributes.dart
//   lib/shared/database/daos/asset_dao.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/asset_attributes.dart';

void main() {
  group('AssetAttributes', () {
    test('returns empty defaults when metadata has no attributes', () {
      for (final metadata in [
        null,
        <String, dynamic>{},
        {'recognition': 1},
      ]) {
        final attrs = AssetAttributes.fromMetadata(metadata);
        expect(attrs.tag, isNull);
        expect(attrs.episodeIds, isEmpty);
        expect(attrs.note, '');
      }
    });

    test('round-trips tag, episode ids and note', () {
      const source = AssetAttributes(
        tag: AssetMediaTag.prop,
        episodeIds: ['epi_1', 'epi_3'],
        note: '王德发用的名册，登记报名队伍。',
      );
      final metadata = <String, dynamic>{
        'recognition': {'cached': true},
        AssetAttributes.metadataKey: source.toJson(),
      };
      final parsed = AssetAttributes.fromMetadata(metadata);
      expect(parsed.tag, AssetMediaTag.prop);
      expect(parsed.episodeIds, ['epi_1', 'epi_3']);
      expect(parsed.note, '王德发用的名册，登记报名队伍。');
    });

    test('ignores unknown tag names and malformed episode ids', () {
      final parsed = AssetAttributes.fromMetadata({
        AssetAttributes.metadataKey: {
          'tag': 'unknown',
          'episode_ids': [1, '', 'epi_2'],
          'note': 42,
        },
      });
      expect(parsed.tag, isNull);
      expect(parsed.episodeIds, ['epi_2']);
      expect(parsed.note, '');
    });

    test('copyWith clears tag only when asked', () {
      const source = AssetAttributes(
        tag: AssetMediaTag.scene,
        episodeIds: ['epi_1'],
      );
      expect(source.copyWith(note: '备注').tag, AssetMediaTag.scene);
      expect(source.copyWith(note: '备注').episodeIds, ['epi_1']);
      expect(source.copyWith(clearTag: true).tag, isNull);
      expect(
        source.copyWith(tag: AssetMediaTag.skill).tag,
        AssetMediaTag.skill,
      );
    });

    test('assigns distinct localized label keys to every tag', () {
      final keys = AssetMediaTag.values.map((tag) => tag.labelKey).toSet();
      expect(keys, hasLength(AssetMediaTag.values.length));
    });
  });
}
