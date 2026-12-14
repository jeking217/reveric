// 职责: 设置页的 FreeVideo 配乐模型包入口 —— 只在用户点击时手动下载，显示进度、
//       磁盘与失败原因；就绪后通知外层刷新型号列表。
// 关联文件:
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/services/ai/freevideo_agent_client.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/zh-CN/provider.json
//   assets/translations/en/provider.json
import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/ai_provider.dart';
import '../../services/ai/freevideo_agent_client.dart';
import '../../theme/theme.dart';

/// 配乐模型包卡片：约 20 GB，**不做自动下载**，必须用户点「下载模型包」。
///
/// 引擎只在 NVIDIA（CUDA）或 AMD（ROCm）上提供配乐，Apple 芯片上
/// `available=false`，此时只说明原因，不给按钮。
class ProviderMusicPackCard extends StatefulWidget {
  const ProviderMusicPackCard({
    super.key,
    required this.config,
    this.onReady,
  });

  final AiProvider config;

  /// 模型包从「未下载」变为「已就绪」时通知外层刷新型号列表。
  final VoidCallback? onReady;

  @override
  State<ProviderMusicPackCard> createState() => _ProviderMusicPackCardState();
}

class _ProviderMusicPackCardState extends State<ProviderMusicPackCard> {
  FreeVideoMusicPack? _pack;
  bool _unsupported = false;
  bool _pending = false;
  String? _errorKey;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<T> _withAgent<T>(Future<T> Function(FreeVideoAgentClient) run) async {
    final client = widget.config.createProxyClient() ?? http.Client();
    try {
      final agent = FreeVideoAgentClient(
        httpClient: client,
        endpoint: Uri.parse(widget.config.effectiveBaseUrl),
        token: widget.config.effectiveApiKey,
      );
      return await run(agent);
    } finally {
      client.close();
    }
  }

  /// 读一次「能不能跑」与「模型包下到哪了」。旧版引擎没有这条路由，
  /// 直接吞掉：不展示入口，也不影响语音型号列表。
  Future<void> _load() async {
    try {
      final support = await _withAgent((agent) => agent.musicStatus());
      final pack = await _withAgent((agent) => agent.musicPack());
      if (!mounted) {
        return;
      }
      setState(() {
        _unsupported = !support.available;
        _pack = pack;
      });
      if (pack.running) {
        _startPolling();
      }
    } on FreeVideoAgentException {
      // 旧版引擎：没有配乐契约。
    } on FormatException {
      // 地址还没填对，交给型号列表的错误提示处理。
    }
  }

  void _startPolling() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_poll());
    });
  }

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _poll() async {
    if (_pending) {
      return;
    }
    final FreeVideoMusicPack pack;
    try {
      pack = await _withAgent((agent) => agent.musicPack());
    } on FreeVideoAgentException {
      return;
    } on FormatException {
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _pack = pack;
      if (!pack.running && pack.reason != null) {
        _errorKey = _errorKeyOf(pack.reason);
      }
    });
    if (!pack.running) {
      _stopPolling();
    }
    if (pack.ready) {
      widget.onReady?.call();
    }
  }

  /// 409 = 这台机器不支持，507 = 磁盘不够，其余按中断处理。
  Future<void> _install() async {
    if (_pending) {
      return;
    }
    setState(() {
      _pending = true;
      _errorKey = null;
    });
    try {
      final pack = await _withAgent((agent) => agent.installMusicPack());
      if (!mounted) {
        return;
      }
      setState(() => _pack = pack);
      if (pack.running) {
        _startPolling();
      }
    } on FreeVideoAgentException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorKey = switch (error.statusCode) {
          409 => LocaleKeys.providerFreeVideoMusicPackUnsupported,
          507 => LocaleKeys.providerFreeVideoMusicPackDiskFull,
          _ => LocaleKeys.providerFreeVideoMusicPackFailed,
        };
      });
    } on FormatException {
      if (mounted) {
        setState(() => _errorKey = LocaleKeys.providerFreeVideoMusicPackFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _pending = false);
      }
    }
  }

  Future<void> _cancel() async {
    try {
      final pack = await _withAgent((agent) => agent.cancelMusicPack());
      if (!mounted) {
        return;
      }
      setState(() => _pack = pack);
      // 引擎在下载线程退出前仍报 running，轮询继续到它落下为止。
      if (pack.running) {
        _startPolling();
      }
    } on FreeVideoAgentException {
      // 取消失败没有可做的补救，保持当前进度。
    } on FormatException {
      // 同上。
    }
  }

  static String _errorKeyOf(String? reason) => switch (reason) {
    'disk_space' => LocaleKeys.providerFreeVideoMusicPackDiskFull,
    _ => LocaleKeys.providerFreeVideoMusicPackFailed,
  };

  /// 剩余体积按 GB / MB 取一位小数；引擎给的是剩余字节，不是总大小。
  static String _formatSize(int bytes) {
    if (bytes <= 0) {
      return '—';
    }
    const gb = 1024 * 1024 * 1024;
    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(1)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final pack = _pack;
    // 已就绪或读不到状态时不占位。
    if (pack == null || pack.ready) {
      return const SizedBox.shrink();
    }
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final percent = (pack.fraction * 100).floor();
    return Container(
      margin: const EdgeInsets.only(bottom: RevericSpacing.sm),
      padding: const EdgeInsets.all(RevericSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.providerFreeVideoMusicPackTitle),
                  style: typo.uiSmall.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (!_unsupported)
                Text(
                  pack.running ? '$percent%' : _formatSize(pack.bytes),
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          if (_unsupported)
            Text(
              context.t(LocaleKeys.providerFreeVideoMusicPackUnsupported),
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            )
          else ...[
            if (pack.running) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(RevericRadius.small),
                child: LinearProgressIndicator(
                  value: pack.fraction,
                  minHeight: 4,
                  backgroundColor: colors.border,
                ),
              ),
              const SizedBox(height: RevericSpacing.sm),
            ],
            Text(
              context.t(
                LocaleKeys.providerFreeVideoMusicPackHint,
                namedArgs: {'size': _formatSize(pack.bytes)},
              ),
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: RevericSpacing.sm),
            Row(
              children: [
                if (pack.running)
                  RevericButton.secondary(
                    label: context.t(LocaleKeys.commonCancel),
                    onPressed: _cancel,
                  )
                else
                  RevericButton.primary(
                    label: context.t(
                      LocaleKeys.providerFreeVideoMusicPackDownload,
                    ),
                    onPressed: _pending || !pack.diskOk ? null : _install,
                  ),
              ],
            ),
            if (!pack.diskOk) ...[
              const SizedBox(height: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.providerFreeVideoMusicPackDiskFull),
                style: typo.uiSmall.copyWith(color: colors.error),
              ),
            ],
          ],
          if (_errorKey != null) ...[
            const SizedBox(height: RevericSpacing.sm),
            Text(
              context.t(_errorKey!),
              style: typo.uiSmall.copyWith(color: colors.error),
            ),
          ],
        ],
      ),
    );
  }
}
