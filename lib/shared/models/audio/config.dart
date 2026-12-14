// 职责: 定义音频模型与渠道共用的能力和请求默认值，并按字段合并覆盖项。
// 关联文件:
//   lib/shared/models/audio/catalog.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/audio/request.dart
//   lib/shared/models/model_config.dart
//   lib/shared/models/audio/quiet.dart

import '../model_config.dart';
import 'quiet.dart';
export '../model_config.dart' show ConfigValue;
export 'quiet.dart' show QuietSpan;

class AudioReferenceLimits {
  const AudioReferenceLimits({
    this._maxCount,
    this._mimeTypes,
    this._maxBytes,
    this._maxDurationMs,
  });

  final int? _maxCount;
  int get maxCount => _maxCount ?? 0;
  final Set<String>? _mimeTypes;
  Set<String> get mimeTypes => _mimeTypes ?? const {};
  final int? _maxBytes;
  int get maxBytes => _maxBytes ?? 0;
  final ConfigValue<int>? _maxDurationMs;
  int? get maxDurationMs => _maxDurationMs?.value;

  AudioReferenceLimits merge(AudioReferenceLimits overrides) =>
      AudioReferenceLimits(
        maxCount: overrides._maxCount ?? _maxCount,
        mimeTypes: overrides._mimeTypes ?? _mimeTypes,
        maxBytes: overrides._maxBytes ?? _maxBytes,
        maxDurationMs: overrides._maxDurationMs ?? _maxDurationMs,
      );
}

class AudioModelCapabilities {
  const AudioModelCapabilities({
    this._maxPromptCharacters,
    this._references,
    this._allowsMixedReferences,
    this._maxOutputDurationMs,
    this._supportsAudioReferencePlaceholders,
    this._speech,
    this._requiresVoice,
    this._requiresAudioReference,
    this._requiresInstructions,
    this._supportsInstructions,
    this._voices,
    this._supportsDialogueDucking,
  });

  final bool? _requiresInstructions;
  bool get requiresInstructions => _requiresInstructions ?? false;
  final bool? _requiresVoice;
  bool get requiresVoice => _requiresVoice ?? speech;
  final bool? _requiresAudioReference;
  bool get requiresAudioReference => _requiresAudioReference ?? false;
  final bool? _speech;
  bool get speech => _speech ?? false;
  final bool? _supportsInstructions;
  bool get supportsInstructions => _supportsInstructions ?? false;

  /// 引擎会在人说话的地方把配乐压低，请求可以带 [AudioRequestDefaults.quiet]。
  final bool? _supportsDialogueDucking;
  bool get supportsDialogueDucking => _supportsDialogueDucking ?? false;
  final List<String>? _voices;
  List<String> get voices => _voices ?? const [];

  final int? _maxPromptCharacters;
  int? get maxPromptCharacters => _maxPromptCharacters;

  /// 覆盖层中值为 null 的类型表示该渠道不接受这种参考素材。
  final Map<String, AudioReferenceLimits?>? _references;
  Map<String, AudioReferenceLimits> get references => {
    for (final MapEntry(:key, :value) in (_references ?? const {}).entries)
      key: ?value,
  };
  final bool? _allowsMixedReferences;
  bool get allowsMixedReferences => _allowsMixedReferences ?? false;
  final ConfigValue<int>? _maxOutputDurationMs;
  int? get maxOutputDurationMs => _maxOutputDurationMs?.value;
  final bool? _supportsAudioReferencePlaceholders;
  bool get supportsAudioReferencePlaceholders =>
      _supportsAudioReferencePlaceholders ?? false;

  AudioModelCapabilities merge(
    AudioModelCapabilities overrides,
  ) => AudioModelCapabilities(
    speech: overrides._speech ?? _speech,
    requiresVoice: overrides._requiresVoice ?? _requiresVoice,
    requiresAudioReference:
        overrides._requiresAudioReference ?? _requiresAudioReference,
    requiresInstructions:
        overrides._requiresInstructions ?? _requiresInstructions,
    supportsInstructions:
        overrides._supportsInstructions ?? _supportsInstructions,
    voices: overrides._voices ?? _voices,
    maxPromptCharacters: overrides._maxPromptCharacters ?? _maxPromptCharacters,
    references: mergeModelReferences(
      _references,
      overrides._references,
      (base, override) => base.merge(override),
    ),
    allowsMixedReferences:
        overrides._allowsMixedReferences ?? _allowsMixedReferences,
    maxOutputDurationMs: overrides._maxOutputDurationMs ?? _maxOutputDurationMs,
    supportsAudioReferencePlaceholders:
        overrides._supportsAudioReferencePlaceholders ??
        _supportsAudioReferencePlaceholders,
    supportsDialogueDucking:
        overrides._supportsDialogueDucking ?? _supportsDialogueDucking,
  );
}

class AudioRequestDefaults {
  const AudioRequestDefaults({
    this._voice,
    this._instructions,
    this._responseFormat,
    this._sampleRate,
    this._bitrate,
    this._seconds,
    this._quiet,
  });

  final ConfigValue<String>? _voice;
  String? get voice => _voice?.value;
  final ConfigValue<String>? _instructions;
  String? get instructions => _instructions?.value;
  final ConfigValue<String>? _responseFormat;
  String? get responseFormat => _responseFormat?.value;
  final ConfigValue<int>? _sampleRate;
  int? get sampleRate => _sampleRate?.value;
  final ConfigValue<int>? _bitrate;
  int? get bitrate => _bitrate?.value;

  /// 目标时长（秒）。只有明确需要对齐时长的协议（FreeVideo 语音）读它；
  /// 为 null 时由模型按自然语速说，不做拉伸。
  final ConfigValue<double>? _seconds;
  double? get seconds => _seconds?.value;

  /// 需要配乐避让的对白区间（毫秒，相对片段起点）。
  ///
  /// 只有支持对白避让的协议读它；其余渠道忽略，不参与请求编码。
  final List<QuietSpan>? _quiet;
  List<QuietSpan> get quiet => _quiet ?? const [];

  AudioRequestDefaults merge(AudioRequestDefaults overrides) =>
      AudioRequestDefaults(
        voice: overrides._voice ?? _voice,
        instructions: overrides._instructions ?? _instructions,
        responseFormat: overrides._responseFormat ?? _responseFormat,
        sampleRate: overrides._sampleRate ?? _sampleRate,
        bitrate: overrides._bitrate ?? _bitrate,
        seconds: overrides._seconds ?? _seconds,
        quiet: overrides._quiet ?? _quiet,
      );

  Map<String, dynamic> toJson() => {
    if (_voice != null) 'voice': voice,
    if (_instructions != null) 'instructions': instructions,
    if (_responseFormat != null) 'response_format': responseFormat,
    if (_sampleRate != null) 'sample_rate': sampleRate,
    if (_bitrate != null) 'bitrate': bitrate,
    if (_seconds != null) 'seconds': seconds,
    if (_quiet != null) 'quiet': [for (final span in _quiet) span.toJson()],
  };

  factory AudioRequestDefaults.fromJson(Map<String, dynamic> json) =>
      AudioRequestDefaults(
        voice: json.containsKey('voice')
            ? ConfigValue(json['voice'] as String?)
            : null,
        instructions: json.containsKey('instructions')
            ? ConfigValue(json['instructions'] as String?)
            : null,
        responseFormat: json.containsKey('response_format')
            ? ConfigValue(json['response_format'] as String?)
            : null,
        sampleRate: json.containsKey('sample_rate')
            ? ConfigValue(json['sample_rate'] as int?)
            : null,
        bitrate: json.containsKey('bitrate')
            ? ConfigValue(json['bitrate'] as int?)
            : null,
        seconds: json.containsKey('seconds')
            ? ConfigValue((json['seconds'] as num?)?.toDouble())
            : null,
        quiet: _quietFromJson(json['quiet']),
      );

  /// 旧快照里没有 `quiet` 字段，读成 null 表示「没要求避让」，不是空列表。
  static List<QuietSpan>? _quietFromJson(Object? value) {
    if (value is! List) {
      return null;
    }
    final spans = <QuietSpan>[];
    for (final item in value) {
      if (item is Map) {
        spans.add(QuietSpan.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return List.unmodifiable(spans);
  }
}
