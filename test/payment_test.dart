import 'package:bookkeeping/backup.dart';
import 'package:bookkeeping/books.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/message.dart';
import 'package:bookkeeping/payments.dart';
import 'package:bookkeeping/payment_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> fresh() => databaseFactoryFfi.openDatabase(
  inMemoryDatabasePath,
  options: OpenDatabaseOptions(
    version: ledgerVersion,
    onCreate: createLedger,
    onConfigure: (db) => db.execute("PRAGMA foreign_keys=ON"),
  ),
);

const fields = {
  'at': '2026-12-14T12:01:23.223',
  'income': 0,
  'amount': 2503,
  'account': 1,
  'parent': '购物',
  'child': '日用品',
};
const event = {
  ...fields,
  'id': 'wx1',
  'channel': '微信',
  'merchant': '美宜佳',
  'reason': '',
  'status': '待确认',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('监听默认关闭，绑定失效后不复用账户编号，导入时重置', () async {
    final db = await fresh();
    addTearDown(db.close);
    final shelf = BookShelf(db);
    await shelf.init();
    var config = '{}';
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paymentChannel, (call) async {
      if (call.method == 'read') return config;
      config = call.arguments as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(paymentChannel, null));
    final settings = PaymentSettings(shelf);
    await settings.load();
    expect(settings.enabled, isFalse);
    expect(settings.automatic, isFalse);
    final pkg = paymentApps.keys.first;
    await settings.bind(pkg, 1);
    settings.sources.add(pkg);
    settings.enabled = true;
    await settings.save();
    final again = PaymentSettings(shelf);
    await again.load();
    expect(again.enabled, isTrue);
    expect(again.sources, {pkg});
    await db.insert('payment_events', event);
    await deleteAccount(db, 1);
    expect((await db.query('payment_sources')).single['account'], isNull);
    expect((await db.query('payment_events')).single['account'], isNull);
    final bytes = await exportBook(db);
    await restoreBook(db, readBook(bytes));
    expect(await PaymentSettings.initialized(db), isFalse);
    await PaymentSettings(shelf).load();
    expect(config, '{}');
  });

  test('待确认不计入财报，确认原子写入，失败回滚且不可重复确认', () async {
    final db = await fresh();
    addTearDown(db.close);
    await PaymentSettings.prepare(db);
    await db.insert('payment_events', event);
    expect(await monthlyTotals(db), isEmpty);
    final row = {...fields, 'icon': 'shoppingbag', 'note': '微信'};
    await expectLater(
      recordEntry(db, {...row, 'amount': 0}, paymentId: 'wx1'),
      throwsA(isA<DatabaseException>()),
    );
    expect(await PaymentSettings.pending(db), 1);
    await recordEntry(db, row, paymentId: 'wx1', tags: {'merchants': '美宜佳'});
    expect(await PaymentSettings.pending(db), 0);
    await expectLater(
      recordEntry(db, row, paymentId: 'wx1'),
      throwsFormatException,
    );
    expect((await balances(db)).first['balance'], -2503);
    expect((await monthlyTotals(db)).single['expense'], 2503);
    expect((await db.query('entry_info')).single['merchants'], '美宜佳');
  });

  testWidgets('核对收入时回填金额、方向和时间，确认后待办清空', (tester) async {
    final db = (await tester.runAsync(fresh))!;
    addTearDown(db.close);
    await tester.runAsync(() async {
      await PaymentSettings.prepare(db);
      await db.insert('payment_events', {
        ...event,
        'income': 1,
        'parent': '其他',
        'child': '',
        'merchant': '',
      });
    });
    Future<void> settle() async {
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => MessageHost(child: child!),
        home: PaymentHistory(db, '总资产', true),
      ),
    );
    await settle();
    expect(find.text('+¥25.03'), findsOneWidget);
    await tester.tap(find.text('核对账单 ›'));
    await settle();
    expect(find.text('25.03'), findsOneWidget);
    await tester.tap(find.text('确认入账'));
    await settle();
    final row = (await tester.runAsync(() => db.query('entries')))!.single;
    expect(row['income'], 1);
    expect(row['at'], fields['at']);
    expect(find.text('总资产 · 暂无待确认账单'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
