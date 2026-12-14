// 职责: 登记 FreeVideo 语音（本机 CosyVoice3 / IndexTTS）与配乐（ACE-Step 1.5）
//       的型号、能力与预设。
// 关联文件:
//   lib/shared/models/audio/catalog.dart
//   lib/shared/models/audio/channels.dart
//   lib/shared/models/audio/config.dart
//   lib/shared/services/ai/audio/freevideo_music.dart
import 'config.dart';
import 'quiet.dart';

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

/// FreeVideo 本机配乐：引擎内置 ACE-Step 1.5（MIT），只出纯器乐。
///
/// 与语音共用 freevideo 渠道，靠型号分流到 [FreeVideoMusicClient]：语音走
/// Agent 的 `speech` 任务，配乐走剪辑页的 `/freevideo/editor/music` 任务。
const freeVideoMusicModel = 'freevideo-music';

/// 引擎侧写死的风格预设与情绪预设（freevideo_engine/editor_music.py 的
/// `STYLES` / `MOODS`）。只有提示词为空时引擎才会用到它们，因此这里只做
/// 枚举校验与文案映射，不在界面暴露成必填项。
const freeVideoMusicStyles = [
  'cinematic',
  'pop',
  'electronic',
  'piano',
  'folk',
  'ambient',
];
const freeVideoMusicMoods = ['calm', 'upbeat', 'tense', 'warm', 'sad'];

/// 引擎的时长边界：`MIN_SECONDS=10`、`MAX_SECONDS=600`，帧率固定 24（与 `quiet`
/// 的时间基相同，统一由 [musicQuietFps] 给出）。请求短于 10 秒时引擎仍按 10 秒
/// 生成，因此这里把下限抬到 240 帧，由业务侧按片段长度裁切，避免“要 5 秒得 10 秒”
/// 的静默差异。
const freeVideoMusicFps = musicQuietFps;
const freeVideoMusicMinFrames = 240;
const freeVideoMusicMaxFrames = 14400;

/// 配乐能力：无音色、无参考素材、纯器乐；提示词上限与引擎的 `MAX_TEXT=512` 一致。
/// 引擎在 `quiet` 区间把配乐压低 8 dB，因此允许请求携带对白避让区间。
const freeVideoMusicCapabilities = <String, AudioModelCapabilities>{
  freeVideoMusicModel: AudioModelCapabilities(
    maxPromptCharacters: 512,
    maxOutputDurationMs: ConfigValue(600000),
    supportsDialogueDucking: true,
  ),
};

/// 配乐时长跟随片段：优先用片段的时长设置，读不到时退回引擎下限（10 秒），
/// 避免「没设时长就点不动」的死角。
double freeVideoMusicSeconds(int? durationMs) {
  final seconds = (durationMs ?? 0) / 1000;
  return seconds > 0 ? seconds : freeVideoMusicMinFrames / freeVideoMusicFps;
}

