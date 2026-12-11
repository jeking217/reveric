// 职责: 回合图片汇总卡片的展示与查看器交互测试 —— 数量文案、双栏信息与键盘切换。
// 关联文件:
//   lib/shared/widgets/ai/tools/run_image_gallery_card.dart
//   lib/shared/widgets/ai/tools/run_image_gallery_viewer.dart
//   lib/shared/models/ai_message_block.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/ai_message_block.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/ai/tools/run_image_gallery_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() {
    rootBundle.clear();
    db = AppDatabase.forTest(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Widget wrap(Widget child) {
    return ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: const MergingAssetLoader(),
        fallbackLocale: const Locale('en'),
        startLocale: const Locale('en'),
        child: Builder(
          builder: (context) {
            return MaterialApp(
              localizationsDelegates: context.revericLocalizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              theme: RevericThemeData.reveric.toThemeData(),
              home: RevericTheme(
                data: RevericThemeData.reveric,
                child: Scaffold(body: child),
              ),
            );
          },
        ),
      ),
    );
  }

  const block = AiImageGalleryBlock(
    id: 'gallery_1',
    items: [
      AiGalleryImageItem(
        assetId: 'ast_1',
        name: '苏晚｜定妆四视图｜校医院-1.jpg',
        width: 896,
        height: 1152,
        bytes: 299558,
        model: 'qwen-image-2.1-turbo',
        prompt: '视觉风格：真人都市生活剧影像',
        createdAt: 1796997239,
      ),
      AiGalleryImageItem(
        assetId: 'ast_2',
        name: '林越｜状态｜拳场打完满头汗-1.jpg',
        createdAt: 1796995938,
      ),
    ],
  );

  testWidgets('卡片汇总数量，查看器可逐个切换并展示基本信息', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      wrap(
        const SingleChildScrollView(child: AiRunImageGalleryCard(block: block)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 images generated in this task'), findsOneWidget);
    expect(find.text('View all'), findsOneWidget);

    await tester.tap(find.text('View all'));
    await tester.pumpAndSettle();

    // 查看器默认停在第 1 张：名称、尺寸、模型与提示词都来自快照。
    expect(find.text('2 images generated in this task'), findsOneWidget);
    expect(find.text('896 × 1152'), findsOneWidget);
    expect(find.text('qwen-image-2.1-turbo'), findsOneWidget);
    expect(find.text('视觉风格：真人都市生活剧影像'), findsOneWidget);

    // 右方向键切到第 2 张：缺尺寸时显示占位，名称随之更新。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('林越｜状态｜拳场打完满头汗-1.jpg'), findsWidgets);
    expect(find.text('896 × 1152'), findsNothing);

    // 网格模式可批量浏览全部图片。
    await tester.tap(find.text('Grid'));
    await tester.pumpAndSettle();
    expect(find.text('苏晚｜定妆四视图｜校医院-1.jpg'), findsWidgets);
    expect(find.text('林越｜状态｜拳场打完满头汗-1.jpg'), findsWidgets);

    // 拆树并 settle，冲掉 drift 流的 0 延时 timer（见 testing.md）。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
