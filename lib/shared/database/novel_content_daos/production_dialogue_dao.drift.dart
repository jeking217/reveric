// dart format width=80
// ignore_for_file: type=lint
part of 'production_dialogue_dao.dart';

mixin _$ProductionDialogueDaoMixin on DatabaseAccessor<NovelContentDatabase> {
  $ProductionClipDialoguesTable get productionClipDialogues =>
      attachedDatabase.productionClipDialogues;
  ProductionDialogueDaoManager get managers =>
      ProductionDialogueDaoManager(this);
}

class ProductionDialogueDaoManager {
  final _$ProductionDialogueDaoMixin _db;
  ProductionDialogueDaoManager(this._db);
  $$ProductionClipDialoguesTableTableManager get productionClipDialogues =>
      $$ProductionClipDialoguesTableTableManager(
        _db.attachedDatabase,
        _db.productionClipDialogues,
      );
}
