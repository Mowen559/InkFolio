import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_ui_actions.dart';
import 'package:deepcloud_mobile/core/engine/hiker_ui_action_batcher.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('HikerUiActions & HikerUiActionBatcher 回归测试', () {
    test('updateItem 保留原有 customHeight/customAspectRatio/isBlur 并在新 col_type 时重解析', () {
      final items = [
        RuleItem.fromJson({
          'title': 'Item1',
          'col_type': 'movie_3{16:9}',
          'extra': {'id': 'id_1'},
        }),
        RuleItem.fromJson({
          'title': 'Item2',
          'col_type': 'pic_1{height: 120}',
          'extra': {'id': 'id_2'},
        }),
      ];

      final updated = HikerUiActions.applyActions(items, [
        HikerUiAction(
          action: 'updateItem',
          targetId: 'id_1',
          payload: {'title': 'Item1-Updated'},
        ),
        HikerUiAction(
          action: 'updateItem',
          targetId: 'id_2',
          payload: {'title': 'Item2-Updated', 'col_type': 'movie_1_vertical_pic_blur'},
        ),
      ]);

      expect(updated[0].title, equals('Item1-Updated'));
      expect(updated[0].colType, equals(ArticleColType.movie3));
      expect(updated[0].customAspectRatio, closeTo(16 / 9, 0.001));

      expect(updated[1].title, equals('Item2-Updated'));
      expect(updated[1].colType, equals(ArticleColType.movie1VerticalPicBlur));
      expect(updated[1].isBlur, isTrue);
    });

    test('HikerUiActionBatcher 16ms 内合流并在 disposeFor 后可重新启用', () async {
      final owner = Object();
      final flushes = <List<HikerUiAction>>[];

      HikerUiActionBatcher.enqueueFor(
        owner,
        HikerUiAction(action: 'updateItem', targetId: 'a', payload: {'title': 'A'}),
        flushes.add,
      );
      HikerUiActionBatcher.enqueueFor(
        owner,
        HikerUiAction(action: 'updateItem', targetId: 'b', payload: {'title': 'B'}),
        flushes.add,
      );

      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(flushes.length, equals(1));
      expect(flushes.single.length, equals(2));

      HikerUiActionBatcher.disposeFor(owner);
      HikerUiActionBatcher.enqueueFor(
        owner,
        HikerUiAction(action: 'updateItem', targetId: 'c', payload: {'title': 'C'}),
        flushes.add,
      );

      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(flushes.length, equals(2));
      expect(flushes.last.single.targetId, equals('c'));
      HikerUiActionBatcher.disposeFor(owner);
    });
  });
}
