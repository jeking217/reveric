// 职责: 验证分镜问题记录的提交、按作品读取与状态结论回写。
// 关联文件:
//   lib/shared/database/novel_content_daos/production_issue_dao.dart
//   lib/shared/services/production/issue_service.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/novel_content_database.dart';

void main() {
  late Directory tempDir;
  late NovelContentDatabase database;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('reveric_issue_dao_');
    database = NovelContentDatabase(p.join(tempDir.path, 'novel.sqlite'));
  });

  tearDown(() async {
    await NovelContentDatabase.closeAllCached();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('lists issues across clips in submission order', () async {
    final first = await database.productionIssueDao.insertIssue(
      'clip_1',
      '配音错了',
    );
    final second = await database.productionIssueDao.insertIssue(
      'clip_2',
      '背景是宗门的房屋，不是柴房',
    );

    final issues = await database.productionIssueDao.allIssues();
    expect(issues.map((issue) => issue.id), [first, second]);
    expect(issues.map((issue) => issue.clipId), ['clip_1', 'clip_2']);
    expect(issues.every((issue) => issue.status == 'pending'), isTrue);
    expect(issues.map((issue) => issue.result), ['', '']);
  });

  test('writes status and conclusion without touching other fields', () async {
    final id = await database.productionIssueDao.insertIssue(
      'clip_1',
      '泪痕画成两道白线',
    );

    await database.productionIssueDao.updateIssue(
      id,
      status: 'resolved',
      result: '已改提示词：泪痕改为湿润反光，不画白线。',
    );

    final issue = await database.productionIssueDao.getById(id);
    expect(issue?.status, 'resolved');
    expect(issue?.result, contains('湿润反光'));
    expect(issue?.content, '泪痕画成两道白线');
  });

  test('keeps content editable for later corrections', () async {
    final id = await database.productionIssueDao.insertIssue('clip_1', '时长偏短');

    await database.productionIssueDao.updateIssue(id, content: '时长偏短，3 秒 34 字');

    final issue = await database.productionIssueDao.getById(id);
    expect(issue?.content, '时长偏短，3 秒 34 字');
    expect(issue?.status, 'pending');
  });

  test('setStatus keeps the stored conclusion when none is given', () async {
    final id = await database.productionIssueDao.insertIssue(
      'clip_1',
      '系统配音错了',
      status: 'resolved',
    );
    await database.productionIssueDao.setStatus(id, 'resolved', result: '已换音色');

    await database.productionIssueDao.setStatus(id, 'processing');

    final issue = await database.productionIssueDao.getById(id);
    expect(issue?.status, 'processing');
    expect(issue?.result, '已换音色');
  });
}
