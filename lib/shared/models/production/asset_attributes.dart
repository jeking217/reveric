// 职责: 图片素材的附加属性（标签、使用剧集、备注）模型与元数据序列化。
// 关联文件:
//   lib/shared/database/daos/asset_dao.dart
//   lib/desktop/features/asset/asset_attributes_editor.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
import '../../localization/locale_keys.dart';

/// 图片素材的标签分类：技能、形象、生物、道具、场景。
enum AssetMediaTag { skill, appearance, creature, prop, scene }

extension AssetMediaTagLocale on AssetMediaTag {
  String get labelKey => switch (this) {
    AssetMediaTag.skill => LocaleKeys.assetAttributeTagSkill,
    AssetMediaTag.appearance => LocaleKeys.assetAttributeTagAppearance,
    AssetMediaTag.creature => LocaleKeys.assetAttributeTagCreature,
    AssetMediaTag.prop => LocaleKeys.assetAttributeTagProp,
    AssetMediaTag.scene => LocaleKeys.assetAttributeTagScene,
  };
}

/// 图片素材的附加属性，存进 `assets.metadata_json` 的 `attributes` 键，
/// 不占用其它模块已在元数据里保存的字段（如地图识别快照）。
class AssetAttributes {
  const AssetAttributes({
    this.tag,
    this.episodeIds = const <String>[],
    this.note = '',
  });

  /// `metadata_json` 中保存附加属性的键。
  static const metadataKey = 'attributes';

  /// 标签；未设置时为 null。
  final AssetMediaTag? tag;

  /// 该物品预计会用到的剧集 ID 列表。
  final List<String> episodeIds;

  /// 备注：说明物品是谁用的、有什么作用。
  final String note;

  factory AssetAttributes.fromMetadata(Map<String, dynamic>? metadata) {
    final raw = metadata?[metadataKey];
    if (raw is! Map) {
      return const AssetAttributes();
    }
    return AssetAttributes(
      tag: _tagFromName(raw['tag']),
      episodeIds: [
        if (raw['episode_ids'] is List)
          for (final id in raw['episode_ids'] as List)
            if (id is String && id.isNotEmpty) id,
      ],
      note: raw['note'] is String ? raw['note'] as String : '',
    );
  }

  Map<String, dynamic> toJson() => {
    if (tag != null) 'tag': tag!.name,
    'episode_ids': episodeIds,
    'note': note,
  };

  AssetAttributes copyWith({
    AssetMediaTag? tag,
    bool clearTag = false,
    List<String>? episodeIds,
    String? note,
  }) => AssetAttributes(
    tag: clearTag ? null : (tag ?? this.tag),
    episodeIds: episodeIds ?? this.episodeIds,
    note: note ?? this.note,
  );

  static AssetMediaTag? _tagFromName(Object? name) {
    if (name is! String) {
      return null;
    }
    for (final tag in AssetMediaTag.values) {
      if (tag.name == name) {
        return tag;
      }
    }
    return null;
  }
}
