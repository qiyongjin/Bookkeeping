import 'package:bookkeeping/backup.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'legacy_book.dart';

void main() {
  testWidgets('基金账户折算、隐藏、恢复与备份', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(382, 840);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    sqfliteFfiInit();
    final db = await tester.runAsync(
      () => databaseFactoryFfiNoIsolate.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: ledgerVersion,
          onCreate: createLedger,
          onConfigure: (db) => db.execute("PRAGMA foreign_keys=ON"),
        ),
      ),
    );
    expect(db, isNotNull);
    addTearDown(db!.close);
    await tester.runAsync(() => seedLegacyBook(db));
    Future<void> settle() async {
      await tester.pump();
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> hit(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await settle();
    }

    Future<void> tap(String s) => hit(find.text(s).first);

    Future<void> fill(String title, String value) async {
      final f = find.byKey(ValueKey(title));
      await tester.ensureVisible(f);
      await tester.enterText(f, value);
      await tester.pump();
    }

    await tester.pumpWidget(Qingji(database: db));
    await settle();
    await tap('我的');
    await tap('账户管理');
    await hit(find.byTooltip('新建'));
    await tap('基金账户');
    await fill('账户名称', '长期定投');
    await fill('账号后四位', '0025');
    await fill('初始余额', '123.45');
    await tap('币种');
    await tap('美元（USD）');
    await fill('参考汇率', '7.2');
    await fill('申购费率（%）', '0.15');
    await fill('赎回费率（%）', '0.50');
    await tap('计入资产');
    await tap('隐藏账户');
    await fill('备注', '按月');
    await tap('保存账户');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('长期定投'), findsNothing);
    expect(find.text('¥ 0.00'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -240));
    await tester.pumpAndSettle();
    await tap('已隐藏的账户');
    await tester.drag(find.byType(ListView).first, const Offset(0, -240));
    await tester.pumpAndSettle();
    await tap('长期定投');
    expect(find.text('0025'), findsOneWidget);
    await tap('隐藏账户');
    await tap('计入资产');
    await tap('保存修改');
    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('¥ 888.84'), findsOneWidget);
    final restored = await tester.runAsync(() async {
      final bytes = await exportBook(db);
      await restoreBook(db, readBook(bytes));
      return (await balances(db)).last;
    });
    expect(restored, containsPair('bucket', '投资理财'));
    expect(restored, containsPair('currency', 'USD'));
    expect(restored, containsPair('purchase', '0.15'));
    expect(restored, containsPair('redemption', '0.50'));
    expect(restored, containsPair('memo', '按月'));
    expect(restored, containsPair('balance', 88884));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
