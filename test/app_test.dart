import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'legacy_book.dart';

void main() {
  testWidgets('手动收支、分类、模板、定时与分组', (tester) async {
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
    void aligned(String title, String hint) {
      final left = tester.getCenter(find.text(title).last);
      final right = tester.getCenter(find.text(hint).last);
      expect(left.dx, lessThan(right.dx));
      expect(left.dy, closeTo(right.dy, 1.5));
    }

    await tester.pumpWidget(Qingji(database: db));
    await settle();
    expect(find.text('总资产'), findsOneWidget);
    await hit(find.bySemanticsLabel('记一笔').first);
    await tap('保存支出');
    expect((await tester.runAsync(() => db.query('entries')))!.length, 0);
    await tap('分类');
    await tap('午餐');
    await tap('账户');
    await tap('支付宝');
    await tester.enterText(find.byKey(const Key('amount')), '25');
    await settle();
    await tap('保存支出');
    expect(find.text('−25.00'), findsOneWidget);
    await hit(find.bySemanticsLabel('记一笔').first);
    await tap('收入');
    await tester.enterText(find.byKey(const Key('amount')), '8');
    await settle();
    await tap('保存收入');
    expect(find.text('¥ −17.00'), findsOneWidget);
    await tap('财报');
    expect(find.text('年度结余'), findsOneWidget);
    await tap('分类');
    expect(find.text('分类收入'), findsOneWidget);
    await hit(find.bySemanticsLabel('记一笔').first);
    await tap('分类管理');
    await tap('＋  添加二级分类');
    aligned('分类名称', '请输入分类名称');
    await tester.enterText(find.byType(TextFormField).first, '下午茶');
    await settle();
    expect(find.text('按名称匹配'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('购物').last);
    await settle();
    await tester.tap(find.text('恢复自动'));
    await settle();
    expect(find.text('按名称匹配'), findsOneWidget);
    await tap('保存分类');
    final tea = await tester.runAsync(
      () => db.query('categories', where: "child='下午茶'"),
    );
    expect(tea!.single['icon'], 'ph:coffee');
    expect(find.text('下午茶'), findsOneWidget);
    await hit(find.byTooltip('删除下午茶'));
    await tap('删除');
    expect(find.text('下午茶'), findsNothing);
    await hit(find.byTooltip('收起'));
    await hit(find.byTooltip('返回'));
    await tap('模板');
    await hit(find.byTooltip('新建'));
    await tester.enterText(find.byType(TextFormField).first, '通勤');
    await tester.enterText(find.byType(TextFormField).at(1), '3.5');
    await settle();
    await tap('定时记账');
    await tap('每天');
    await tap('确定');
    await tap('保存模板');
    expect(find.text('通勤'), findsWidgets);
    await tap('我的');
    await tap('账户管理');
    await hit(find.byTooltip('新建'));
    await tap('新建分组');
    aligned('分组名称', '请输入分组名称');
    await tester.enterText(find.byType(TextFormField).first, '旅行');
    await settle();
    await tap('保存分组');
    expect(find.text('旅行'), findsOneWidget);
    await hit(find.byTooltip('新建'));
    await tap('储蓄卡');
    expect(find.text('其他银行'), findsOneWidget);
    await tap('储蓄卡');
    await tap('现金');
    aligned('账户名称', '请输入账户名称');
    aligned('初始余额', '请输入金额');
    await tester.enterText(find.byType(TextFormField).first, '零钱包');
    await tap('分组');
    await tap('旅行');
    await tester.enterText(find.byKey(const ValueKey('初始余额')), '50');
    await settle();
    await tap('保存账户');
    expect(find.text('零钱包'), findsOneWidget);
    expect(find.text('¥ 33.00'), findsOneWidget);
    await hit(find.bySemanticsLabel('记一笔').first);
    final input = find.byKey(const Key('amount'));
    final field = tester.widget<TextField>(input);
    expect(field.controller!.text, isEmpty);
    expect(
      field.keyboardType,
      const TextInputType.numberWithOptions(decimal: true),
    );
    await tester.enterText(input, '1.23');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await settle();
    final again = find.text('再记一笔');
    expect(tester.getBottomRight(again).dy, lessThan(540));
    await tester.tap(again);
    await tester.tap(again);
    await settle();
    expect((await tester.runAsync(() => db.query('entries')))!.length, 3);
    expect(field.controller!.text, isEmpty);
    tester.view.resetViewInsets();
    await settle();
    await tap('转账');
    await tap('转入');
    await tap('支付宝');
    await tester.enterText(input, '2');
    await tap('保存转账');
    expect(find.text('¥ −18.23'), findsOneWidget);
    void centered(String s) {
      final box = tester.getRect(find.byKey(ValueKey('tab-$s')));
      expect(tester.getCenter(find.text(s).first), box.center);
    }

    await tap('我的');
    await tap('账户管理');
    Future<void> swipe(String title) async {
      final item = find.text(title).first;
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.dragFrom(
        tester.getCenter(item) + const Offset(160, 0),
        const Offset(-180, 0),
      );
      await settle();
    }

    await tap('支付宝');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byTooltip('记一笔'), findsOneWidget);
    await hit(find.byTooltip('返回'));
    await swipe('支付宝');
    await hit(find.text('编辑').hitTestable());
    expect(find.text('编辑账户'), findsOneWidget);
    expect(find.text('支付宝'), findsWidgets);
    await tester.enterText(find.byType(TextFormField).first, '支付宝钱包');
    await tester.enterText(find.byKey(const ValueKey('初始余额')), '80.25');
    await settle();
    await tap('保存修改');
    expect(find.text('支付宝钱包'), findsOneWidget);
    expect(find.text('57.25'), findsOneWidget);
    await swipe('现金');
    await hit(find.text('删除').hitTestable());
    await tap('取消');
    expect(find.text('现金'), findsOneWidget);
    await swipe('现金');
    await hit(find.text('删除').hitTestable());
    await hit(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    expect(find.text('现金'), findsNothing);
    await swipe('支付宝钱包');
    await hit(find.text('删除').hitTestable());
    await hit(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    expect(find.text('支付宝钱包'), findsOneWidget);
    await hit(find.bySemanticsLabel('记一笔').first);
    await tap('借贷');
    centered('借贷');
    await tap('转账');
    centered('转账');
    final incoming = tester.getCenter(find.text('转入'));
    final outgoing = tester.getCenter(find.text('转出'));
    expect(incoming.dx, lessThan(outgoing.dx));
    expect(incoming.dy, outgoing.dy);
    await tap('转出');
    await tap('支付宝钱包');
    await tap('转入');
    await tap('微信零钱');
    await tester.enterText(input, '7.25');
    await tap('保存转账');
    final after = (await tester.runAsync(() => balances(db)))!;
    expect(after.firstWhere((a) => a['name'] == '支付宝钱包')['balance'], 5000);
    expect(after.firstWhere((a) => a['name'] == '微信零钱')['balance'], 1202);
    await tap('财报');
    centered('基础统计');
    expect(find.byIcon(Icons.file_download_outlined), findsNothing);
    expect(find.byIcon(Icons.ios_share), findsNothing);
    expect(tester.getCenter(find.byType(FittedBox).first).dx, closeTo(191, 1));
    await tap('分类');
    centered('分类');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
