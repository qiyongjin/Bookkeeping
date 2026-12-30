import 'package:bookkeeping/entry.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/main.dart';
import 'package:bookkeeping/reports.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> memoryBook() async {
  sqfliteFfiInit();
  return databaseFactoryFfiNoIsolate.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: ledgerVersion,
      onCreate: createLedger,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
    ),
  );
}

final now = DateTime.now();
final at = DateTime(now.year, now.month, 1, 12, 35, 24, 535).toIso8601String();
final lunch = <String, Object?>{
  'amount': 2500,
  'at': at,
  'account': 1,
  'income': 0,
  'note': '工作午餐',
  'parent': '餐饮',
  'child': '午餐',
  'icon': 'coffee',
};

void main() {
  testWidgets('跨年同月可独立展开，转账只计笔数', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1050);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = (await tester.runAsync(memoryBook))!;
    addTearDown(db.close);
    final last = DateTime(now.year - 1, now.month).toIso8601String();
    await tester.runAsync(() async {
      await recordEntry(db, lunch);
      await recordEntry(db, {
        ...lunch,
        'at': last,
        'child': '晚餐',
        'amount': 4567,
      });
      await recordEntry(
        db,
        {...lunch, 'at': last, 'child': '转账'},
        flow: '转账',
        target: 2,
      );
    });
    Future<void> settle() async {
      await tester.pump();
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final current = find.byKey(ValueKey('month-${at.substring(0, 7)}'));
    final older = find.byKey(ValueKey('month-${last.substring(0, 7)}'));
    await tester.pumpWidget(Qingji(database: db));
    for (var i = 0; i < 10 && find.text('总资产').evaluate().isEmpty; i++) {
      await settle();
    }
    await tester.tap(find.text('总资产'));
    await settle();
    await tester.tap(find.byTooltip('查看流水'));
    await settle();
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('晚餐'), findsNothing);
    expect(find.text('2 笔'), findsOneWidget);
    expect(find.text('¥ −45.67'), findsOneWidget);
    await tester.tap(older);
    await settle();
    expect(find.text('晚餐'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    final fullHeight = tester.getSize(current).height;
    final start = tester.getTopLeft(older).dy;
    await tester.tap(current);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 125));
    final partialHeight = tester.getSize(current).height;
    final halfway = tester.getTopLeft(older).dy;
    expect(partialHeight, lessThan(fullHeight));
    expect(halfway, lessThan(start));
    expect(find.text('午餐'), findsOneWidget);
    // 收起到一半，再点一次应从当前位置展开。
    await tester.tap(current);
    await tester.pump();
    expect(tester.getSize(current).height, closeTo(partialHeight, 1));
    await settle();
    expect(tester.getTopLeft(older).dy, closeTo(start, 1));
    await tester.tap(current);
    await settle();
    expect(tester.getSize(current).height, lessThan(partialHeight));
    expect(tester.getTopLeft(older).dy, lessThan(halfway));
    expect(find.text('午餐'), findsNothing);
    expect(find.text('晚餐'), findsOneWidget);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    await tester.tap(older);
    await tester.pump();
    expect(find.text('晚餐'), findsNothing);
    await tester.tap(current);
    await settle();
    expect(find.text('午餐'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('午餐')).style!.fontWeight,
      FontWeight.w500,
    );
  });

  testWidgets('左滑修改和删除，明细、账户与财报同步', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(382, 840);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = (await tester.runAsync(memoryBook))!;
    addTearDown(db.close);
    await tester.runAsync(
      () => recordEntry(
        db,
        lunch,
        tags: {'members': '小林', 'merchants': '食堂', 'projects': '工作日'},
      ),
    );
    Future<void> settle() async {
      await tester.pump();
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tap(String title) async {
      await tester.tap(find.text(title).hitTestable().last);
      await settle();
    }

    Future<void> swipe() async {
      await tester.drag(
        find.byKey(const ValueKey('entry-1')),
        const Offset(-160, 0),
      );
      await settle();
    }

    await tester.pumpWidget(Qingji(database: db));
    await settle();
    await tester.tap(find.text('总资产'));
    await settle();
    await tester.tap(find.byTooltip('查看流水'));
    await settle();
    await tap('午餐');
    expect(find.byType(AlertDialog), findsNothing);
    final input = find.byKey(const Key('amount'));
    expect(tester.widget<TextField>(input).controller!.text, '25.00');
    for (final name in ['工作午餐', '小林', '食堂', '工作日', '餐饮 / 午餐', '微信零钱', '保存修改']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('再记一笔'), findsNothing);
    await tap('账户');
    await tap('支付宝');
    await tester.enterText(input, '28.50');
    await tap('保存修改');
    expect(find.text('−28.50'), findsOneWidget);
    final row = (await tester.runAsync(() => db.query('entries')))!.single;
    expect(row['id'], 1);
    expect(row['at'], at);
    expect(row['account'], 2);
    expect(
      (await tester.runAsync(() => balances(db)))!.map((a) => a['balance']),
      [0, -2850, 0],
    );
    await tap('财报');
    expect(find.text('28.50'), findsWidgets);
    await tap('成员');
    expect(find.text('小林'), findsOneWidget);
    await tap('小林');
    expect(find.text('¥ 28.50'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    await swipe();
    await tap('编辑');
    await tester.enterText(input, '33.80');
    await tap('保存修改');
    expect(find.text('¥ 33.80'), findsOneWidget);
    expect(find.text('−33.80'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await settle();
    expect(find.text('33.80'), findsOneWidget);
    await tap('账本');
    await tester.tap(find.text('总资产'));
    await settle();
    await tester.tap(find.byTooltip('查看流水'));
    await settle();
    await swipe();
    await tap('删除');
    await tap('取消');
    await swipe();
    await tap('删除');
    await tap('删除');
    expect(find.text('本月暂无账单，点 ＋ 记一笔'), findsOneWidget);
    expect(
      (await tester.runAsync(() => balances(db)))!.map((a) => a['balance']),
      [0, 0, 0],
    );
    await tap('财报');
    expect(find.text('0 笔'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('原位更新转账、收支与余额，保留或清除附加信息', () async {
    final db = await memoryBook();
    addTearDown(db.close);
    Future<List<RowData>> read() =>
        transactions(db, DateTime(now.year), DateTime(now.year + 1));
    Future<List<Object?>> amounts() async =>
        (await balances(db)).map((a) => a['balance']).toList();
    await recordEntry(
      db,
      lunch,
      flow: '转账',
      target: 2,
      tags: {'projects': '通勤'},
      photo: 'YWJj',
    );
    await recordEntry(
      db,
      {...lunch, 'amount': 1500},
      entryId: 1,
      flow: '转账',
      target: 3,
      photo: 'YWJj',
    );
    expect(await amounts(), [-1500, 0, 1500]);
    expect((await read()).single['projects'], isNull);
    expect((await db.query('receipts')).single['photo'], 'YWJj');
    await expectLater(
      recordEntry(db, lunch, entryId: 1, flow: '转账', target: 999),
      throwsA(isA<DatabaseException>()),
    );
    expect(await amounts(), [-1500, 0, 1500]);
    final salary = {
      ...lunch,
      'income': 1,
      'parent': '工资',
      'child': '基本工资',
      'icon': 'briefcase',
    };
    await recordEntry(db, salary, entryId: 1);
    final rows = await read();
    expect(rows.single['target'], isNull);
    expect(await db.query('receipts'), isEmpty);
    expect(ReportData(rows, 0).totals, [0, 2500]);
    expect(await amounts(), [2500, 0, 0]);
    await db.delete('categories', where: 'parent=?', whereArgs: ['工资']);
    final draft = Draft.edit(
      await balances(db),
      await db.query('categories'),
      rows.single,
    );
    expect(draft.selected?['child'], '基本工资');
    await recordEntry(db, lunch, entryId: 1, flow: '余额');
    expect(await amounts(), [-2500, 0, 0]);
    expect(ReportData(await read(), 0).totals, [0, 0]);
  });
}
