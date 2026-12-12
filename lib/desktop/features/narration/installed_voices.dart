// 职责: 朗读与配音里「这台机器实际能用的音色」——按 FreeVideo 引擎回报的预设清单收窄静态型号清单。
// 关联文件:
//   lib/shared/services/ai/freevideo_agent_client.dart
//   lib/shared/models/audio/freevideo.dart
//   lib/desktop/features/narration/setup.dart
//   lib/desktop/features/production/speech_options.dart
import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:http/http.dart' as http;

import '../../../shared/models/ai_provider.dart';
import '../../../shared/services/ai/freevideo_agent_client.dart';

/// 读取某台 FreeVideo 上真实存在的预设音色 id。
///
/// 返回 null 表示「不限制」：不是 FreeVideo、查询失败、或引擎没有回报任何音色时，
/// 都保留目录里的静态清单，避免把可用性判断压在一个可能拿不到的请求上。
/// 只有明确拿到非空清单才收窄，因此不会因为网络波动把音色选项清空。
List<String>? useFreeVideoInstalledVoices(AiProvider? provider) {
  final installed = useState<List<String>?>(null);
  final key = provider == null
      ? ''
      : '${provider.id}|${provider.effectiveBaseUrl}|${provider.effectiveApiKey}';

  useEffect(() {
    if (provider == null || provider.typeEnum != AiProviderType.freevideo) {
      installed.value = null;
      return null;
    }
    var live = true;
    final client = provider.createProxyClient() ?? http.Client();
    unawaited(() async {
      try {
        final voices = await FreeVideoAgentClient(
          httpClient: client,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
          token: provider.effectiveApiKey,
        ).discoverSpeechPresets();
        if (live) {
          installed.value = voices.isEmpty ? null : voices;
        }
      } catch (_) {
        if (live) {
          installed.value = null;
        }
      } finally {
        client.close();
      }
    }());
    return () {
      live = false;
    };
  }, [key]);

  return installed.value;
}
