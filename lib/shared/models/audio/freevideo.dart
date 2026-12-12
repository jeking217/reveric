// 职责: 登记 FreeVideo 语音（本机 CosyVoice3 / IndexTTS）的型号、能力与预设音色。
// 关联文件:
//   lib/shared/models/audio/catalog.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/audio/config.dart
import 'config.dart';

/// 三个哨兵型号：自动分流，以及固定某个引擎。
/// 后缀只决定提交时的 backend，合成能力与上限完全一致。
const freeVideoSpeechAutoModel = 'freevideo-speech';
const freeVideoSpeechCosyModel = 'freevideo-speech-cosy';
const freeVideoSpeechIndexModel = 'freevideo-speech-index';

const freeVideoSpeechModels = [
  freeVideoSpeechAutoModel,
  freeVideoSpeechCosyModel,
  freeVideoSpeechIndexModel,
];

/// 随语音包分发的预设音色（id 由 FreeVideo 侧 voices/manifest.json 给出）。
/// 清单不一致时仍可在「自定义音色 ID」里手填，因此这里只做显示与默认值。
const freeVideoSpeechVoices = [
  'zh.f.narrator.01',
  'zh.m.narrator.01',
  'zh.f.young.01',
  'zh.m.young.01',
  'zh.m.adult.01',
  'en.f.narrator.01',
  'en.m.narrator.01',
];

/// 参考录音：FreeVideo 只取前 29 秒，且需要一句逐字稿。
const _freeVideoSpeechReference = AudioReferenceLimits(
  maxCount: 1,
  maxBytes: 32 * 1024 * 1024,
  maxDurationMs: ConfigValue(29000),
  mimeTypes: {
    'audio/wav',
    'audio/x-wav',
    'audio/wave',
    'audio/mpeg',
    'audio/mp3',
    'audio/flac',
    'audio/x-flac',
    'audio/ogg',
    'audio/mp4',
    'audio/x-m4a',
    'audio/aac',
  },
);

/// 引擎要求每条台词二选一：预设音色，或一段带逐字稿的参考录音。
/// 因此 `requiresVoice` 为真——参考音在场时校验不会要求音色，朗读这类没有参考音
/// 的场景则必须选一个预设音色，与 `FreeVideoSpeechClient` 的提交校验一致。
const freeVideoSpeechCapabilities = <String, AudioModelCapabilities>{
  freeVideoSpeechAutoModel: AudioModelCapabilities(
    speech: true,
    requiresVoice: true,
    supportsInstructions: true,
    maxPromptCharacters: 2000,
    voices: freeVideoSpeechVoices,
    references: {'audio': _freeVideoSpeechReference},
  ),
  freeVideoSpeechCosyModel: AudioModelCapabilities(
    speech: true,
    requiresVoice: true,
    supportsInstructions: true,
    maxPromptCharacters: 2000,
    voices: freeVideoSpeechVoices,
    references: {'audio': _freeVideoSpeechReference},
  ),
  freeVideoSpeechIndexModel: AudioModelCapabilities(
    speech: true,
    requiresVoice: true,
    supportsInstructions: true,
    maxPromptCharacters: 2000,
    voices: freeVideoSpeechVoices,
    references: {'audio': _freeVideoSpeechReference},
  ),
};

/// 哨兵型号 → FreeVideo 的 backend 字段；自动分流时不发送，由引擎按语种与表演判定。
String? freeVideoSpeechBackend(String modelId) => switch (modelId) {
  freeVideoSpeechCosyModel => 'cosyvoice3',
  freeVideoSpeechIndexModel => 'index-tts-2.5',
  _ => null,
};
