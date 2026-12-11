// 职责: 验证 FreeVideo 认证、任务回执及成品地址约束。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/generation/provider_result.dart';
import 'package:reveric/shared/services/ai/freevideo_agent_client.dart';

void main() {
  test('preflights, submits and queries with stable authentication', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      expect(request.headers['authorization'], 'Bearer test-token');
      expect(request.followRedirects, isFalse);
      final path = request.url.path;
      if (path.endsWith('/plan')) {
        expect(jsonDecode(request.body)['kind'], 'image');
        return http.Response('{}', 200);
      }
      if (path.endsWith('/jobs')) {
        expect(request.headers['idempotency-key'], 'task-1');
        return http.Response('{"job":{"id":"j1"}}', 201);
      }
      return http.Response(
        '{"status":"succeeded","result":{"url":'
        '"/freevideo/agent/v1/media/input/test.jpg/file"}}',
        200,
      );
    });
    final agent = FreeVideoAgentClient(
      httpClient: client,
      endpoint: Uri.parse('http://127.0.0.1:8188/?freevideo_lang=zh'),
      token: 'test-token',
    );
    final submitted = await agent.submit({'kind': 'image'}, 'task-1');
    final result =
        await agent.query(
              ProviderQueryInput(
                submitted.remoteTaskId,
                state: submitted.state,
              ),
              video: false,
            )
            as ProviderSucceeded;
    expect(
      (result.outputs.single as ProviderUrlOutput).url,
      'http://127.0.0.1:8188/freevideo/agent/v1/media/input/test.jpg/file',
    );
    expect(paths, [
      '/freevideo/agent/v1/plan',
      '/freevideo/agent/v1/jobs',
      '/freevideo/agent/v1/jobs/j1',
    ]);
  });

  test('rejects foreign result URLs and a changed endpoint', () async {
    var requests = 0;
    final agent = FreeVideoAgentClient(
      httpClient: MockClient((_) async {
        requests++;
        return http.Response(
          '{"status":"succeeded","result":{"video":{"url":"https://elsewhere.invalid/x"}}}',
          200,
        );
      }),
      endpoint: Uri.parse('https://freevideo.example'),
      token: 'test-token',
    );
    expect(
      await agent.query(ProviderQueryInput('j1'), video: true),
      isA<ProviderFailed>(),
    );
    expect(requests, 0);
    await expectLater(
      agent.query(
        ProviderQueryInput(
          'j1',
          state: {'origin': 'https://freevideo.example'},
        ),
        video: true,
      ),
      throwsFormatException,
    );
  });

  test('uploads binary media without exposing its local path', () async {
    final directory = await Directory.systemTemp.createTemp(
      'reveric-freevideo-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/reference.jpg',
    ).writeAsBytes([1, 2, 3]);
    final agent = FreeVideoAgentClient(
      httpClient: MockClient((request) async {
        expect(request.url.path, '/freevideo/agent/v1/media');
        expect(
          request.headers['content-type'],
          startsWith('multipart/form-data'),
        );
        expect(request.body, contains('filename="reference.jpg"'));
        expect(request.body, isNot(contains(directory.path)));
        return http.Response('{"file":"freevideo/agent/assets/ref.jpg"}', 201);
      }),
      endpoint: Uri.parse('http://127.0.0.1:8188'),
      token: 'test-token',
    );
    expect(await agent.upload(file), 'freevideo/agent/assets/ref.jpg');
  });

  test('cancellation can remain pending before remote termination', () async {
    final calls = <String>[];
    final agent = FreeVideoAgentClient(
      httpClient: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.method == 'POST') {
          expect(jsonDecode(request.body), isEmpty);
          return http.Response('{}', 200);
        }
        return http.Response('{"status":"cancelling"}', 200);
      }),
      endpoint: Uri.parse('http://127.0.0.1:8188'),
      token: 'test-token',
    );
    final input = ProviderQueryInput(
      'j1',
      state: {'origin': 'http://127.0.0.1:8188'},
    );
    await agent.cancel(input);
    expect(await agent.query(input, video: true), isA<ProviderPending>());
    expect(calls, [
      'POST /freevideo/agent/v1/jobs/j1/cancel',
      'GET /freevideo/agent/v1/jobs/j1',
    ]);
  });

  test('resends the same submission after a lost response', () async {
    final sends = <(String?, String)>[];
    final agent = FreeVideoAgentClient(
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/plan')) {
          return http.Response('{}', 200);
        }
        sends.add((request.headers['idempotency-key'], request.body));
        if (sends.length == 1) {
          throw http.ClientException('Connection closed');
        }
        return http.Response('{"job":{"id":"j1"}}', 201);
      }),
      endpoint: Uri.parse('http://127.0.0.1:8188'),
      token: 'test-token',
    );
    final result = await agent.submit({'kind': 'generate'}, 'same-job');
    expect(result, isA<ProviderSubmitted>());
    expect(sends, hasLength(2));
    expect(sends.first, sends.last);
  });

  test(
    'replays the persisted request after restart only for the original installation',
    () async {
      Map<String, dynamic>? snapshot;
      final submitted = <String>[];
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/plan')) {
          return http.Response('{}', 200);
        }
        expect(
          snapshot,
          isNotNull,
          reason: 'Persist the snapshot before submitting',
        );
        submitted.add(request.body);
        expect(request.headers['idempotency-key'], 'task-1');
        return http.Response('{"job":{"id":"j1"}}', 201);
      });
      FreeVideoAgentClient agent(String token) => FreeVideoAgentClient(
        httpClient: transport,
        endpoint: Uri.parse('http://127.0.0.1:8188'),
        token: token,
      );
      const token = 'configured-token';
      await agent(token).submit(
        {
          'kind': 'image',
          'images': ['agent/reference.png'],
        },
        'task-1',
        beforeSubmit: (value) async {
          snapshot = jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
        },
      );
      expect(jsonEncode(snapshot), isNot(contains(token)));
      final recovered = await agent(
        token,
      ).replay(snapshot!, expectedKey: 'task-1');
      expect(recovered.remoteTaskId, 'j1');
      expect(submitted, hasLength(2));
      expect(submitted.first, submitted.last);
      await expectLater(
        agent('replacement-token').replay(snapshot!, expectedKey: 'task-1'),
        throwsFormatException,
      );
      expect(submitted, hasLength(2));
    },
  );

  test('discovers installed images independently of video readiness', () async {
    final requests = <String>[];
    final authenticated = <String, bool>{};
    final transport = MockClient((request) async {
      requests.add(request.url.path);
      authenticated[request.url.path] = request.headers.containsKey(
        'authorization',
      );
      switch (request.url.path) {
        case '/freevideo/agent/v1':
          return http.Response(
            '{"ready":false,"kinds":{"image":"Image","generate":"Video"}}',
            200,
          );
        case '/freevideo/agent/v1/schema':
          return http.Response(
            _imageContract(['minimax-h3-image', 'qwen-image-2.1-turbo']),
            200,
          );
        default:
          expect(request.url.path, '/freevideo/image-gen');
          return http.Response(
            jsonEncode({
              'models': [
                {'id': 'minimax-h3-image', 'ready': true, 'available': true},
                {
                  'id': 'qwen-image-2.1-turbo',
                  'ready': false,
                  'available': true,
                },
                {
                  'id': 'moss-image-sft',
                  'label': 'MOSS-Image',
                  'ready': true,
                  'available': true,
                },
              ],
            }),
            200,
          );
      }
    });
    final agent = FreeVideoAgentClient(
      httpClient: transport,
      endpoint: Uri.parse('http://127.0.0.1:8188'),
      token: 'configured-token',
    );
    expect(await agent.discoverModels(video: true), isEmpty);
    expect(await agent.discoverModels(video: false), ['minimax-h3-image']);
    // 已安装但不在 Agent 契约里的模型单独报告，不混进可选项。
    final discovery = await agent.discoverImageModels();
    expect(discovery.models, ['minimax-h3-image']);
    expect(discovery.blocked, ['MOSS-Image']);
    expect(requests, [
      '/freevideo/agent/v1',
      '/freevideo/agent/v1',
      '/freevideo/image-gen',
      '/freevideo/agent/v1/schema',
      '/freevideo/image-gen',
      '/freevideo/agent/v1/schema',
    ]);
    // 令牌只发往 Agent 前缀；页面只读路由不带凭据。
    expect(authenticated['/freevideo/agent/v1'], isTrue);
    expect(authenticated['/freevideo/agent/v1/schema'], isTrue);
    expect(authenticated['/freevideo/image-gen'], isFalse);
  });

  test('follows the image model enum the Agent contract publishes', () async {
    final transport = MockClient((request) async {
      if (request.url.path == '/freevideo/agent/v1/schema') {
        return http.Response(
          _imageContract([
            'minimax-h3-image',
            'qwen-image-2.1-turbo',
            'moss-image-sft',
          ]),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'models': [
            {
              'id': 'moss-image-sft',
              'label': 'MOSS-Image',
              'ready': true,
              'available': true,
            },
          ],
        }),
        200,
      );
    });
    final agent = FreeVideoAgentClient(
      httpClient: transport,
      endpoint: Uri.parse('http://127.0.0.1:8188'),
      token: 'configured-token',
    );
    final discovery = await agent.discoverImageModels();
    // 契约一旦开放 MOSS，无需改代码就会出现在可选项里。
    expect(discovery.models, ['moss-image-sft']);
    expect(discovery.blocked, isEmpty);
  });

  test(
    'falls back to the known image models when the schema route is absent',
    () async {
      final transport = MockClient((request) async {
        if (request.url.path == '/freevideo/agent/v1/schema') {
          return http.Response('{"error":"not_found"}', 404);
        }
        return http.Response(
          jsonEncode({
            'models': [
              {'id': 'qwen-image-2.1-turbo', 'ready': true, 'available': true},
              {
                'id': 'moss-image-sft',
                'label': 'MOSS-Image',
                'ready': true,
                'available': true,
              },
            ],
          }),
          200,
        );
      });
      final agent = FreeVideoAgentClient(
        httpClient: transport,
        endpoint: Uri.parse('http://127.0.0.1:8188'),
        token: 'configured-token',
      );
      final discovery = await agent.discoverImageModels();
      expect(discovery.models, ['qwen-image-2.1-turbo']);
      expect(discovery.blocked, ['MOSS-Image']);
    },
  );

  test('treats an unavailable image status route as no ready model', () async {
    final transport = MockClient((request) async {
      if (request.url.path == '/freevideo/agent/v1') {
        return http.Response('{"ready":true,"kinds":{"image":"Image"}}', 200);
      }
      return http.Response('{"error":"setup_required"}', 404);
    });
    final agent = FreeVideoAgentClient(
      httpClient: transport,
      endpoint: Uri.parse('http://127.0.0.1:8188'),
      token: 'configured-token',
    );
    expect(await agent.discoverModels(video: false), isEmpty);
  });
}

/// /schema 中图片模型发现依赖的部分：job.$defs.image.properties.model.enum。
String _imageContract(List<String> models) => jsonEncode({
  'job': {
    r'$defs': {
      'image': {
        'properties': {
          'model': {'enum': models},
        },
      },
    },
  },
});
