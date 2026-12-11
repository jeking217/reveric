// 职责: 将 Reveric 图片任务提交到 FreeVideo，并查询成品。
import '../../../models/ai_provider.dart';
import '../freevideo_agent_client.dart';
import 'client.dart';

class FreeVideoImageClient extends ImageClient {
  FreeVideoImageClient(super.config);

  FreeVideoAgentClient _agent() => FreeVideoAgentClient(
    httpClient: newImageHttpClient(),
    endpoint: Uri.parse(config.effectiveBaseUrl),
    token: config.effectiveApiKey,
  );

  @override
  Future<ProviderSubmitResult> submit(
    SubmitImageInput input,
    ImageOutputContext outputs,
  ) async {
    validatedChannel(input);
    final agent = _agent();
    try {
      final references = <String>[];
      for (final reference in input.references) {
        final source = reference.source;
        if (source is! ImageFileReference) {
          throw const ProviderFailure(
            code: 'invalid_request',
            message: 'FreeVideo requires a local reference file',
          );
        }
        references.add(
          await agent.upload(outputs.inputScope.resolve(source.handle).file),
        );
      }
      final ratio = input.aspectRatio;
      return await agent.submit(
        {
          'kind': 'image',
          'prompt': input.prompt,
          if (input.model != 'freevideo-image') 'model': input.model,
          if (ratio != null && ratio != 'auto') 'aspect': ratio,
          if (references.isNotEmpty) 'images': references,
        },
        outputs.inputScope.taskId,
        beforeSubmit: outputs.onFreeVideoSubmissionPrepared,
      );
    } finally {
      agent.httpClient.close();
    }
  }

  @override
  Future<ProviderQueryResult> query(
    ProviderQueryInput input,
    ImageOutputContext outputs,
  ) async {
    final agent = _agent();
    try {
      return await agent.query(input, video: false);
    } finally {
      agent.httpClient.close();
    }
  }
}
