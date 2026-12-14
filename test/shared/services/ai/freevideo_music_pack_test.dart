// 职责: 校验 FreeVideo 配乐模型包：状态解析、手动触发只发 action、失败状态码原样抛出。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/services/ai/freevideo_agent_client.dart';

FreeVideoAgentClient _agent(http.Client client) => FreeVideoAgentClient(
  httpClient: client,
  endpoint: Uri.parse('http://127.0.0.1:8188'),
  token: 'agent-token',
);

void main() {
  group('FreeVideoMusicPack', () {
    test('旧引擎的空响应按未就绪、可下载处理', () {
      final pack = FreeVideoMusicPack.fromJson({});
      expect(pack.ready, isFalse);
      expect(pack.running, isFalse);
      expect(pack.fraction, 0);
      expect(pack.bytes, 0);
      expect(pack.diskOk, isTrue);
      expect(pack.reason, isNull);
    });

    test('进度夹到 0–1，剩余字节不为负', () {
      final pack = FreeVideoMusicPack.fromJson({
        'ready': false,
        'running': true,
        'fraction': 1.4,
        'bytes': -1,
      });
      expect(pack.fraction, 1);
      expect(pack.bytes, 0);
      expect(pack.running, isTrue);
    });

    test('磁盘不足与剩余体积原样保留，由界面翻成文案', () {
      const remaining = 20 * 1024 * 1024 * 1024;
      final pack = FreeVideoMusicPack.fromJson({
        'ready': false,
        'running': false,
        'fraction': 0,
        'bytes': remaining,
        'disk_ok': false,
        'reason': 'disk_space',
      });
      expect(pack.diskOk, isFalse);
      expect(pack.reason, 'disk_space');
      expect(pack.bytes, remaining);
    });

    test('小数与整数进度都按 double 读取', () {
      expect(FreeVideoMusicPack.fromJson({'fraction': 0.42}).fraction, 0.42);
      expect(FreeVideoMusicPack.fromJson({'fraction': 1}).fraction, 1);
    });
  });

  group('手动触发下载', () {
    test('安装只发 action=install，且剪辑页路由不带 Agent 令牌', () async {
      final requests = <http.Request>[];
      final agent = _agent(
        MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'ready': false,
              'running': true,
              'fraction': 0.1,
              'bytes': 1024,
            }),
            200,
          );
        }),
      );

      final pack = await agent.installMusicPack();

      expect(pack.running, isTrue);
      expect(pack.fraction, 0.1);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/freevideo/editor/music-pack');
      expect(jsonDecode(request.body), {'action': 'install'});
      expect(request.headers['Authorization'], isNull);
    });

    test('取消只发 action=cancel', () async {
      final requests = <http.Request>[];
      final agent = _agent(
        MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'ready': false, 'running': false}), 200);
        }),
      );

      await agent.cancelMusicPack();

      expect(jsonDecode(requests.single.body), {'action': 'cancel'});
    });

    test('409 与 507 原样抛出状态码，由界面翻成“不支持”与“磁盘不足”', () async {
      for (final status in [409, 507]) {
        final agent = _agent(
          MockClient((_) async => http.Response('{}', status)),
        );
        await expectLater(
          agent.installMusicPack(),
          throwsA(
            isA<FreeVideoAgentException>().having(
              (error) => error.statusCode,
              'statusCode',
              status,
            ),
          ),
        );
      }
    });
  });

  group('取消远端任务', () {
    test('取消走剪辑页的 cancel 路由，body 只有 id', () async {
      final requests = <http.Request>[];
      final agent = _agent(
        MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
      );

      await agent.cancelMusic('m-0123456789abcdef');

      expect(requests.single.method, 'POST');
      expect(requests.single.url.path, '/freevideo/editor/music/cancel');
      expect(jsonDecode(requests.single.body), {'id': 'm-0123456789abcdef'});
    });
  });
}
