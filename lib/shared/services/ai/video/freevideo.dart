// 职责: 将视频参考素材及任务映射到 FreeVideo Agent API。
import '../../../models/video/request.dart';
import '../../../models/video/task_result.dart';
import '../../plugins/files.dart';
import '../freevideo_agent_client.dart';
import 'client.dart';

class FreeVideoVideoClient extends VideoClient {
  FreeVideoVideoClient({
    required super.httpClient,
    required super.providerType,
    required super.endpoint,
    required super.apiKey,
    required this.taskId,
    this.beforeSubmit,
  }) : _agent = FreeVideoAgentClient(
         httpClient: httpClient,
         endpoint: endpoint,
         token: apiKey,
       );

  final String taskId;
  final Future<void> Function(Map<String, dynamic>)? beforeSubmit;
  final FreeVideoAgentClient _agent;

  @override
  String get createPath => 'jobs';

  @override
  String queryPath(String id) => 'jobs/$id';

  @override
  String submissionId(Map<String, dynamic> json) =>
      (json['job'] as Map)['id'] as String;

  @override
  VideoTaskResult decodeResult(Map<String, dynamic> json) =>
      throw UnsupportedError('Use the FreeVideo query method');

  @override
  Future<void> validateSubmission(
    SubmitVideoInput input,
    PluginFileScope files,
  ) async {
    final roles = input.references.map((reference) => reference.role).toList();
    final middle = roles.where((role) => role == VideoInputRole.middle_frame);
    if (middle.length > 3 ||
        (middle.isNotEmpty &&
            !(roles.contains(VideoInputRole.first_frame) &&
                roles.contains(VideoInputRole.last_frame)))) {
      throw const VideoException(
        VideoErrorCode.invalid_request,
        field: 'middle_frame_count',
      );
    }
    if (input.references.any(
      (reference) => reference.source['kind'] != 'file',
    )) {
      throw const ProviderFailure(
        code: 'invalid_request',
        message: 'FreeVideo requires local reference files',
      );
    }
  }

  @override
  Future<ProviderSubmitResult> submit(
    SubmitVideoInput input,
    PluginFileScope files,
  ) async {
    files.claim(
      pluginId: 'builtin:$providerType',
      providerId: files.providerId,
      taskId: taskId,
    );
    final references = <VideoReference>[];
    for (final reference in input.references) {
      final file = files.resolve(reference.source['handle'] as String).file;
      references.add(
        VideoReference(
          role: reference.role,
          url: await _agent.upload(file),
          mimeType: reference.mimeType,
          fileSize: reference.fileSize,
          mediaInfo: reference.mediaInfo,
        ),
      );
    }
    return _agent.submit(
      encode(input.request, references),
      taskId,
      beforeSubmit: beforeSubmit,
    );
  }

  @override
  Map<String, dynamic> encode(
    VideoRequest request,
    List<VideoReference> references,
  ) {
    final middle = references
        .where((r) => r.role == VideoInputRole.middle_frame)
        .toList();
    return {
      'kind': 'generate',
      'prompt': request.prompt,
      'seconds': request.durationSeconds,
      if (request.ratio != 'auto') 'aspect': request.ratio,
      if (references.isNotEmpty)
        'media': {
          for (final r in references)
            if (r.role == VideoInputRole.first_frame) 'first': r.url,
          for (final r in references)
            if (r.role == VideoInputRole.last_frame) 'last': r.url,
          if (middle.isNotEmpty)
            'middle': [
              for (final (index, r) in middle.indexed)
                {
                  'file': r.url,
                  'at': freeVideoMiddleFrameTime(
                    request.durationSeconds,
                    index + 1,
                    middle.length,
                  ),
                },
            ],
          if (request.mode == VideoMode.reference)
            'references': [for (final r in references) r.url],
        },
    };
  }

  Future<ProviderSubmitted> replay(Map<String, dynamic> snapshot) =>
      _agent.replay(snapshot, expectedKey: taskId);
  Future<void> cancelRemote(ProviderQueryInput input) => _agent.cancel(input);

  @override
  Future<ProviderQueryResult> query(ProviderQueryInput input) =>
      _agent.query(input, video: true);
}
