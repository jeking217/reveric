// 职责: 展开模式右侧面板 — 制作任务列表（图片/视频/语音）+ TODO 任务列表，常驻显示。
// 关联文件:
//   lib/desktop/widgets/ai/chat/production_tasks_panel.dart
//   lib/shared/widgets/ai/chat/todo_panel.dart
//   lib/desktop/widgets/ai/chat/expanded_chat_area.dart
//   lib/desktop/widgets/desktop_window_frame.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../shared/providers/todo_providers.dart';
import '../../../../shared/theme/theme.dart';
import '../../../../shared/widgets/app_background.dart';
import '../../../../shared/widgets/ai/chat/todo_panel.dart';
import '../../desktop_window_frame.dart';
import 'production_tasks_panel.dart';

/// 展开模式的右侧栏：上方「制作任务」，下方会话 TODO。
///
/// 待处理变更摘要不再放这里：变更明细在消息流和非展开模式的卡片里各有入口，
/// 侧栏位置留给用户真正会盯着的生成进度。
class ChatSidePanel extends HookConsumerWidget {
  const ChatSidePanel({
    super.key,
    required this.novelId,
    this.databasePath,
    this.sessionId,
  });

  /// 内容库路径；小说作品没有制作内容库时不传，任务仍按作品列出但不带分镜信息。
  final String? databasePath;
  final String novelId;
  final String? sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final hasTodos = ref.watch(
      sessionTodosProvider(
        sessionId,
      ).select((async) => async.asData?.value.isNotEmpty ?? false),
    );

    return Container(
      color: appChromeBackgroundColor(
        colors,
        ref.watch(appBackgroundActiveProvider),
        colors.surfaceContainerHigh,
      ),
      child: Column(
        children: [
          // 与左侧 ChatHeader 等高，避让 Windows 窗口按钮并保持顶部分割线齐平。
          const SizedBox(height: DesktopWindowFrame.titleBarHeight),
          Divider(height: RevericSizes.dividerThickness, color: colors.border),
          Expanded(
            flex: hasTodos ? 3 : 1,
            child: RepaintBoundary(
              child: ChatProductionTasksPanel(
                novelId: novelId,
                databasePath: databasePath,
              ),
            ),
          ),
          if (hasTodos) ...[
            Divider(
              height: RevericSizes.dividerThickness,
              color: colors.border,
            ),
            Expanded(
              flex: 2,
              child: RepaintBoundary(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: TodoPanel(initialExpanded: true, sessionId: sessionId),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
