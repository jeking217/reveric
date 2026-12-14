// 职责: 校验人物的语言/口音进入分镜提示词，以及 FreeVideo 参考生成的六段式结构。
// 关联文件:
//   lib/shared/services/production/generate_orchestrator.dart
//   lib/shared/models/character_profile.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/production/input.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/services/production/generate_orchestrator.dart';

const _shotPrompt =
    'integrated_multimodal_description: [Shot 1] '
    '<ref input_id="in_img" label="小九"/> 坐在窗边说话。\n\n'
    '<d>[Chinese] 你好呀，我是小九。</d>\n\n'
    'overall_soundscape: 室内安静，只有窗外的风声。\n\n'
    'non_diegetic_music: N/A';

AiProvider _provider(String type) =>
    aiProviderBuiltinById('openai')!.copyWith(type: type);

VideoRequest _request(String modelId) => VideoRequest(
  modelId: modelId,
  prompt: _shotPrompt,
  mode: VideoMode.reference,
  resolution: 'auto',
  ratio: '16:9',
  durationSeconds: 4,
);

List<ResolvedProductionInput> _inputs() => productionInputsWithVoices([
  const ProductionInput(
    id: 'in_img',
    refType: ProductionInputType.node,
    refId: 'node_img',
    role: VideoInputRole.reference_image,
    voiceAssetId: 'ast_voice',
  ),
]).map((input) => ResolvedProductionInput(input, input.refId)).toList();

void main() {
  test('FreeVideo 参考生成把参考音写进六段式', () {
    final request = compileProductionPrompt(
      _provider('freevideo'),
      _request('freevideo-video'),
      _inputs(),
      voiceCast: const {
        'in_img': ProductionVoiceCast(
          characterName: '小九',
          language: '成都话（川味普通话）',
        ),
      },
    );

    final prompt = request.prompt;
    expect(prompt, startsWith('subject_definitions:'));
    expect(prompt, contains('retention_analysis:'));
    expect(prompt, contains('detailed_description:'));
    expect(prompt, endsWith('non_diegetic_music: N/A'));
    expect(prompt, isNot(contains('integrated_multimodal_description:')));
    expect(prompt, contains('<Subject 1>'));
    expect(prompt, contains('<Audio 1>: reference'));
    expect(prompt, contains('成都话（川味普通话）'));
    // 台词原样保留，供模型按同一口音朗读。
    expect(prompt, contains('<d>[Chinese] 你好呀，我是小九。</d>'));
  });

  test('没有登记语言时只点名声线，不说口音', () {
    final request = compileProductionPrompt(
      _provider('freevideo'),
      _request('freevideo-video'),
      _inputs(),
      voiceCast: const {'in_img': ProductionVoiceCast(characterName: '小九')},
    );

    expect(request.prompt, contains('<Audio 1>: reference'));
    expect(request.prompt, isNot(contains('spoken in')));
    expect(request.prompt, contains('小九'));
  });

  test('其他渠道保留原提示词，只追加参考音声明', () {
    final request = compileProductionPrompt(
      _provider('qwen'),
      _request('wan2.5-i2v'),
      _inputs(),
      voiceCast: const {
        'in_img': ProductionVoiceCast(
          characterName: '小九',
          language: '成都话（川味普通话）',
        ),
      },
    );

    final prompt = request.prompt;
    expect(prompt, startsWith('integrated_multimodal_description:'));
    expect(prompt, contains('参考音频仅提供声线'));
    expect(prompt, contains('成都话（川味普通话）'));
    expect(prompt, isNot(contains('subject_definitions:')));
  });
}
