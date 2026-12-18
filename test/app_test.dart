import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
        options: OpenDatabaseOptions(version: 2, onCreate: createLedger),
      ),
    );
    expect(db, isNotNull);
    addTearDown(db!.close);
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
    await tester.pumpWidget(Qingji(database: db));
    await settle();
    expect(find.text('日常账本'), findsOneWidget);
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
    await tap('账户');
    await hit(find.byTooltip('新建'));
    await tap('账户组');
    await tester.enterText(find.byType(TextFormField).first, '旅行');
    await settle();
    await tap('保存账户组');
    expect(find.text('旅行'), findsOneWidget);
    await hit(find.byTooltip('新建'));
    await tester.enterText(find.byType(TextFormField).first, '零钱包');
    await tap('所属账户组');
    await tap('旅行');
    await tester.enterText(find.byType(TextFormField).last, '50');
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
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
