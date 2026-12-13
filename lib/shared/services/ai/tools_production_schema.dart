// 职责: 声明按集制片画布和片段生成记录的静态资源契约。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/ai/tools_production.dart
part of 'tools.dart';

const _productionJson = _ValueSchema(
  _ValueType.object,
  additionalProperties: true,
);
const _productionRead = _ResourceOperation(
  _ResourceTool.read,
  _ResourceTargetKind.resource,
);
const _productionList = _ResourceOperation(
  _ResourceTool.read,
  _ResourceTargetKind.listing,
);
const _productionWrite = _ResourceOperation(
  _ResourceTool.write,
  _ResourceTargetKind.resource,
  input: _ResourceInput(_ResourceInputKind.resource_fields),
);
const _productionCreate = _ResourceOperation(
  _ResourceTool.create,
  _ResourceTargetKind.listing,
  input: _ResourceInput(_ResourceInputKind.create_fields),
);
const _productionRemove = _ResourceOperation(
  _ResourceTool.remove,
  _ResourceTargetKind.resource,
);
const _productionId = _ResourceField(
  value: _ValueSchema(_ValueType.string),
  read: _FieldRead(listing: true, path: true),
);
const _productionNodes = _ResourceDefinition(
  segment: 'nodes',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'node_id'),
  description: '制片节点',
  group: contentKindScreenplay,
  hidden: true,
  listing: _ResourceListing(),
  fields: {
    ..._productionNodeFields,
    'type': _ResourceField(
      value: _ValueSchema(
        _ValueType.string,
        enumValues: ['video', 'image', 'audio', 'staging', 'media', 'text'],
      ),
      read: _FieldRead(listing: true, path: true),
      create: _FieldInputUse(
        required: true,
        value: _ValueSchema(
          _ValueType.string,
          enumValues: ['video', 'image', 'audio', 'staging', 'media', 'text'],
        ),
      ),
    ),
  },
  operations: [
    _productionRead,
    _productionList,
    _productionCreate,
    _productionWrite,
    _productionRemove,
  ],
);
const _productionEdges = _ResourceDefinition(
  segment: 'edges',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'edge_id'),
  description: '制片连线',
  group: contentKindScreenplay,
  hidden: true,
  listing: _ResourceListing(),
  fields: {
    'id': _productionId,
    'data': _ResourceField(
      value: _productionJson,
      read: _FieldRead(path: true),
    ),
  },
  operations: [_productionRead, _productionList],
);
const _productionCanvas = _ResourceDefinition(
  segment: 'canvas',
  optionalChild: true,
  address: _ResourceAddress(_AddressKind.singleton),
  description: '制片画布',
  group: contentKindScreenplay,
  hidden: true,
  fields: {
    'id': _productionId,
    'positions': _ResourceField(
      value: _ValueSchema(_ValueType.array, items: _productionJson),
      write: _FieldInputUse(),
    ),
    'remove_types': _ResourceField(
      value: _ValueSchema(
        _ValueType.array,
        items: _ValueSchema(
          _ValueType.string,
          enumValues: ['video', 'image', 'audio', 'staging', 'media', 'text'],
        ),
      ),
      write: _FieldInputUse(),
    ),
  },
  children: [_productionNodes, _productionEdges],
  operations: [_productionRead, _productionWrite],
);
const _episodeProductionDefinition = _ResourceDefinition(
  segment: 'production',
  address: _ResourceAddress(_AddressKind.singleton),
  description: '制片',
  group: contentKindScreenplay,
  hidden: true,
  discoverable: false,
  fields: {'id': _productionId},
  children: [_productionCanvas],
  operations: [_productionRead],
);

const _clipGenerations = _ResourceDefinition(
  segment: 'generations',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'task_id'),
  description: '生成记录',
  group: contentKindScreenplay,
  discoverable: false,
  listing: _ResourceListing(),
  fields: _clipGenerationFields,
  operations: [_productionRead, _productionList],
);

const _productionNodeFields = {
  'id': _productionId,
  'content': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
    edit: _FieldEdit(),
    search: {_FieldSearch.body},
  ),
  'asset_id': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    create: _FieldInputUse(),
  ),
  'path': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    create: _FieldInputUse(),
  ),
  'ref_type': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
  ),
  'ref_id': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
  ),
  'panorama': _ResourceField(
    value: _ValueSchema(
      _ValueType.object,
      nullable: true,
      additionalProperties: true,
    ),
    read: _FieldRead(listing: true, path: true),
  ),
  'image_method': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
  ),
  'group': _ResourceField(
    value: _productionJson,
    read: _FieldRead(listing: true, path: true),
  ),
  'title': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
    search: {_FieldSearch.short_text},
  ),
  'x': _ResourceField(
    value: _ValueSchema(_ValueType.number),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'y': _ResourceField(
    value: _ValueSchema(_ValueType.number),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'width': _ResourceField(
    value: _ValueSchema(_ValueType.number, nullable: true),
    read: _FieldRead(listing: true, path: true),
  ),
  'height': _ResourceField(
    value: _ValueSchema(_ValueType.number, nullable: true),
    read: _FieldRead(listing: true, path: true),
  ),
};

const _productionClipFields = {
  'style_selection': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'kind': _ResourceField(
    value: _ValueSchema(
      _ValueType.string,
      enumValues: ['video', 'image', 'audio'],
    ),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(hasDefault: true, defaultValue: 'video'),
    query: _FieldQuery(),
  ),
  'id': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
  ),
  'title': _ResourceField(
    search: {_FieldSearch.short_text},
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
    edit: _FieldEdit(),
  ),
  'inputs': _ResourceField(
    value: _ValueSchema(
      _ValueType.array,
      items: _ValueSchema(
        _ValueType.object,
        properties: {
          'id': _ValueProperty(_ValueSchema(_ValueType.string), required: true),
          'ref_type': _ValueProperty(
            _ValueSchema(_ValueType.string, enumValues: ['asset', 'node']),
            required: true,
          ),
          'ref_id': _ValueProperty(
            _ValueSchema(_ValueType.string),
            required: true,
          ),
          'voice_asset_id': _ValueProperty(_ValueSchema(_ValueType.string)),
          'role': _ValueProperty(
            _ValueSchema(
              _ValueType.string,
              enumValues: [
                'prompt',
                'reference_image',
                'reference_video',
                'reference_audio',
                'first_frame',
                'middle_frame',
                'last_frame',
              ],
            ),
            required: true,
          ),
        },
      ),
    ),
    read: _FieldRead(path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'adopted_asset_id': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
    write: _FieldInputUse(field: true),
  ),
  'prompt': _ResourceField(
    search: {_FieldSearch.body},
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true, requiredInListing: false),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
    edit: _FieldEdit(),
  ),
  'dialogue': _ResourceField(
    description:
        '片段级台词清单：这一镜实际能听到的台词，按听到顺序排列，说话人只写本镜出现的角色名。'
        '需与 prompt 同步，改台词时与 prompt 同一次提交；空数组表示这一镜确认无台词，'
        '提示词声明本镜无台词时必须为空；图片片段没有台词。',
    value: _ValueSchema(
      _ValueType.array,
      items: _ValueSchema(
        _ValueType.object,
        properties: {
          'character': _ValueProperty(
            _ValueSchema(_ValueType.string, nullable: true),
            required: true,
          ),
          'text': _ValueProperty(
            _ValueSchema(_ValueType.string),
            required: true,
          ),
        },
      ),
    ),
    read: _FieldRead(path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'provider_id': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'model_id': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'reference_mode': _ResourceField(
    value: _ValueSchema(
      _ValueType.string,
      enumValues: ['reference', 'first_last_frame'],
    ),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'duration_ms': _ResourceField(
    description: '视频生成的计划时长（毫秒），不是已生成媒体或整集成片的实测时长。',
    value: _ValueSchema(_ValueType.integer, nullable: true, minimum: 1),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'generate_audio': _ResourceField(
    description: '是否生成音频；null 跟随模型默认。',
    value: _ValueSchema(_ValueType.boolean, nullable: true),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'ratio': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
  'resolution': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(),
    write: _FieldInputUse(field: true),
  ),
};
const _productionClipOperations = [
  _ResourceOperation(
    _ResourceTool.read,
    _ResourceTargetKind.listing,
    parameters: {
      'view': _OperationParameter(
        _ValueSchema(_ValueType.string, enumValues: ['summary', 'full']),
        defaultValue: 'full',
        hasDefault: true,
        query: _FieldQuery(),
      ),
    },
    result: _ResourceResult(
      _ResourceResultKind.listing,
      references: ['entries[].path'],
    ),
  ),
  _ResourceOperation(
    _ResourceTool.read,
    _ResourceTargetKind.resource,
    result: _ResourceResult(_ResourceResultKind.entity, references: ['path']),
  ),
  _ResourceOperation(
    _ResourceTool.create,
    _ResourceTargetKind.listing,
    input: _ResourceInput(_ResourceInputKind.create_fields),
  ),
  _ResourceOperation(
    _ResourceTool.write,
    _ResourceTargetKind.resource,
    input: _ResourceInput(_ResourceInputKind.resource_fields),
  ),
];

const _canvasProductionNodes = _ResourceDefinition(
  segment: 'nodes',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'node_id'),
  description: '制作节点',
  group: contentKindCanvas,
  listing: _ResourceListing(),
  fields: {
    ..._productionNodeFields,
    'type': _ResourceField(
      value: _ValueSchema(
        _ValueType.string,
        enumValues: [
          'video',
          'image',
          'audio',
          'staging',
          'media',
          'text',
          'editing',
        ],
      ),
      read: _FieldRead(listing: true, path: true),
      create: _FieldInputUse(required: true),
    ),
  },
  operations: [
    _productionRead,
    _productionList,
    _productionCreate,
    _productionWrite,
    _productionRemove,
  ],
);
const _canvasProductionEdges = _ResourceDefinition(
  segment: 'edges',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'edge_id'),
  description: '制作连线',
  group: contentKindCanvas,
  listing: _ResourceListing(),
  fields: {
    'id': _productionId,
    'data': _ResourceField(
      value: _productionJson,
      read: _FieldRead(path: true),
    ),
  },
  operations: [_productionRead, _productionList],
);
const _canvasProductionCanvas = _ResourceDefinition(
  segment: 'canvas',
  address: _ResourceAddress(_AddressKind.singleton),
  description: '制作画布',
  group: contentKindCanvas,
  fields: {
    'id': _productionId,
    'positions': _ResourceField(
      value: _ValueSchema(_ValueType.array, items: _productionJson),
      write: _FieldInputUse(),
    ),
    'remove_types': _ResourceField(
      value: _ValueSchema(
        _ValueType.array,
        items: _ValueSchema(
          _ValueType.string,
          enumValues: [
            'video',
            'image',
            'audio',
            'staging',
            'media',
            'editing',
            'text',
          ],
        ),
      ),
      write: _FieldInputUse(),
    ),
  },
  children: [_canvasProductionNodes, _canvasProductionEdges],
  operations: [_productionRead, _productionWrite],
);
const _canvasProductionSettings = _ResourceDefinition(
  segment: 'settings',
  address: _ResourceAddress(_AddressKind.singleton),
  description: '制作默认设置',
  group: contentKindCanvas,
  fields: {
    'id': _productionId,
    'style_id': _ResourceField(
      value: _ValueSchema(_ValueType.string, nullable: true),
      read: _FieldRead(path: true),
      write: _FieldInputUse(field: true),
      edit: _FieldEdit(),
    ),
    'ratio': _ResourceField(
      value: _ValueSchema(
        _ValueType.string,
        enumValues: ProductionSettings.ratios,
      ),
      read: _FieldRead(path: true),
      write: _FieldInputUse(field: true),
      edit: _FieldEdit(),
    ),
    'resolution': _ResourceField(
      value: _ValueSchema(
        _ValueType.string,
        enumValues: ProductionSettings.resolutions,
      ),
      read: _FieldRead(path: true),
      write: _FieldInputUse(field: true),
      edit: _FieldEdit(),
    ),
  },
  operations: [_productionRead, _productionWrite],
);
const _canvasProductionClips = _ResourceDefinition(
  segment: 'clips',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'clip_id'),
  description: '制作片段',
  group: contentKindCanvas,
  listing: _ResourceListing(),
  fields: {
    ..._productionClipFields,
    'character_id': _ResourceField(
      value: _ValueSchema(
        _ValueType.string,
        nullable: true,
        referenceTarget: 'characters',
      ),
      read: _FieldRead(listing: true, path: true),
      create: _FieldInputUse(),
    ),
  },
  children: [_canvasClipGenerations],
  operations: _productionClipOperations,
);
const _canvasProductionDefinition = _ResourceDefinition(
  segment: 'production',
  address: _ResourceAddress(_AddressKind.singleton),
  description: '画布制作',
  group: contentKindCanvas,
  fields: {'id': _productionId},
  children: [
    _canvasProductionSettings,
    _canvasProductionCanvas,
    _canvasProductionClips,
    _canvasProductionIssues,
  ],
  operations: [_productionRead],
);

const _productionIssueFields = {
  'id': _ResourceField(
    value: _ValueSchema(_ValueType.string, referenceTarget: 'self'),
    read: _FieldRead(listing: true, path: true),
    description: '问题记录 ID',
  ),
  'clip_id': _ResourceField(
    value: _ValueSchema(_ValueType.string, referenceTarget: 'clips'),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(required: true),
    query: _FieldQuery(),
    description: '问题所属分镜（制作条目）ID',
  ),
  'clip_title': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    description: '所属分镜标题，只读；未命名时为空串',
  ),
  'scene_id': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
    query: _FieldQuery(),
    description: '所属场次 ID，只读；未编入场次时为空',
  ),
  'episode_id': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
    query: _FieldQuery(),
    description: '所属集 ID，只读',
  ),
  'content': _ResourceField(
    value: _ValueSchema(_ValueType.string, minLength: 1),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(required: true),
    write: _FieldInputUse(field: true),
    search: {_FieldSearch.body},
    description: '用户标注的问题原文；写入即修订问题描述',
  ),
  'status': _ResourceField(
    value: _ValueSchema(
      _ValueType.string,
      enumValues: ['pending', 'processing', 'resolved', 'failed'],
    ),
    read: _FieldRead(listing: true, path: true),
    create: _FieldInputUse(hasDefault: true, defaultValue: 'pending'),
    write: _FieldInputUse(field: true),
    query: _FieldQuery(),
    description:
        'pending 待处理、processing 处理中、resolved 已处理、failed 处理失败。'
        '处理完成前用 Write 置 processing，改完片段后置 resolved 并在 result 写结论',
  ),
  'result': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
    write: _FieldInputUse(field: true),
    description: '处理结论或失败原因；置 resolved / failed 时必须写清改了什么、还差什么',
  ),
  'created_at': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
  ),
  'updated_at': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
  ),
};
const _productionIssueOperations = [
  _ResourceOperation(
    _ResourceTool.read,
    _ResourceTargetKind.listing,
    result: _ResourceResult(
      _ResourceResultKind.listing,
      references: ['entries[].path'],
    ),
  ),
  _ResourceOperation(
    _ResourceTool.read,
    _ResourceTargetKind.resource,
    result: _ResourceResult(_ResourceResultKind.entity, references: ['path']),
  ),
  _ResourceOperation(
    _ResourceTool.create,
    _ResourceTargetKind.listing,
    input: _ResourceInput(_ResourceInputKind.create_fields),
  ),
  _ResourceOperation(
    _ResourceTool.write,
    _ResourceTargetKind.resource,
    input: _ResourceInput(_ResourceInputKind.resource_fields),
  ),
];
const _productionIssues = _ResourceDefinition(
  segment: 'issues',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'issue_id'),
  description: '分镜问题记录',
  group: contentKindScreenplay,
  hidden: false,
  listing: _ResourceListing(),
  fields: _productionIssueFields,
  operations: _productionIssueOperations,
);
const _canvasProductionIssues = _ResourceDefinition(
  segment: 'issues',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'issue_id'),
  description: '分镜问题记录',
  group: contentKindCanvas,
  listing: _ResourceListing(),
  fields: _productionIssueFields,
  operations: _productionIssueOperations,
);
const _clipGenerationFields = {
  'id': _productionId,
  'kind': _productionId,
  'status': _productionId,
  'cancel_requested_at': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
  ),
  'result_asset_id': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
  ),
  'result_file_path': _ResourceField(
    value: _ValueSchema(_ValueType.string, nullable: true),
    read: _FieldRead(listing: true, path: true),
  ),
  'result_applied': _ResourceField(
    value: _ValueSchema(_ValueType.boolean),
    read: _FieldRead(listing: true, path: true),
  ),
  'model_id': _productionId,
  'created_at': _ResourceField(
    value: _ValueSchema(_ValueType.string),
    read: _FieldRead(listing: true, path: true),
  ),
  'request': _ResourceField(
    value: _productionJson,
    read: _FieldRead(path: true),
  ),
};
const _canvasClipGenerations = _ResourceDefinition(
  segment: 'generations',
  address: _ResourceAddress(_AddressKind.id, itemToken: 'task_id'),
  description: '生成记录',
  group: contentKindCanvas,
  discoverable: false,
  listing: _ResourceListing(),
  fields: _clipGenerationFields,
  operations: [_productionRead, _productionList],
);
