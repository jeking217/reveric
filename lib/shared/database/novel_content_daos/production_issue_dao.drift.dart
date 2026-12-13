// dart format width=80
// ignore_for_file: type=lint
part of 'production_issue_dao.dart';

mixin _$ProductionIssueDaoMixin on DatabaseAccessor<NovelContentDatabase> {
  $ProductionClipIssuesTable get productionClipIssues =>
      attachedDatabase.productionClipIssues;
  ProductionIssueDaoManager get managers => ProductionIssueDaoManager(this);
}

class ProductionIssueDaoManager {
  final _$ProductionIssueDaoMixin _db;
  ProductionIssueDaoManager(this._db);
  $$ProductionClipIssuesTableTableManager get productionClipIssues =>
      $$ProductionClipIssuesTableTableManager(
        _db.attachedDatabase,
        _db.productionClipIssues,
      );
}
