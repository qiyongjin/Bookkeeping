import 'dart:io';

import 'package:bookkeeping/books.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/main.dart';
import 'package:bookkeeping/payments.dart';
import 'package:bookkeeping/photos.dart';
import 'package:bookkeeping/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'edit_entry_test.dart' show memoryBook, lunch, now;
import 'legacy_book.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('同名账户、收支、监听和归档不跨账本，删除最后一本后仍可记账', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = await Directory.systemTemp.createTemp('book_isolation_');
    final old = await databaseFactory.getDatabasesPath();
    await databaseFactory.setDatabasesPath(dir.path);
    addTearDown(() async {
      await databaseFactory.setDatabasesPath(old);
      await dir.delete(recursive: true);
    });
    final root = await openLedger();
    addTearDown(root.close);
    final shelf = BookShelf(root);
    await seedLegacyBook(root);
    await shelf.init();
    addTearDown(shelf.close);
    final second = await shelf.create('家用');
    final other = await shelf.store(second);
    await recordEntry(root, lunch, photo: 'YWJj');
    await recordEntry(other, {...lunch, 'amount': 1500}, photo: 'YWJj');
    await recordEntry(
      root,
      {...lunch, 'amount': 2300},
      entryId: 1,
      photo: 'YWJj',
    );
    expect((await balances(root)).first['balance'], -2300);
    expect((await balances(other)).first['balance'], -1500);
    await other.update('accounts', {'name': '家用钱包'}, where: 'id=1');
    expect((await balances(root)).first['name'], '微信零钱');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var config = '{}';
    messenger.setMockMethodCallHandler(paymentChannel, (call) async {
      if (call.method == 'read') return config;
      config = call.arguments as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(paymentChannel, null));
    final s = PaymentSettings(shelf)..enabled = true;
    s.sources.add(paymentApps.keys.first);
    await s.bind(paymentApps.keys.first, 1);
    await s.save();
    final otherSettings = PaymentSettings(shelf, bookId: second);
    await otherSettings.load(currentOnly: true);
    expect(otherSettings.otherBook, '总资产');
    expect(otherSettings.sources, isEmpty);
    expect(await otherSettings.store, other);
    expect(await PaymentSettings.initialized(other), isFalse);
    final year = now.year.toString();
    await shelf.change(0, BookChange.archiveYear, year);
    expect(await monthlyTotals(root), isEmpty);
    expect((await shelf.archives()).single['year'], year);
    expect((await shelf.compare(now)).map((r) => r['expense']), [0, 1500]);
    expect((await balances(root)).first['balance'], -2300);
    await expectLater(deleteEntry(root, 1), throwsFormatException);
    await expectLater(
      recordEntry(root, lunch, entryId: 1),
      throwsFormatException,
    );
    await recordEntry(root, lunch);
    expect((await monthlyTotals(root)).single['expense'], 2500);
    await shelf.change(0, BookChange.restoreYear, year);
    expect((await monthlyTotals(root)).single['expense'], 4800);
    await shelf.change(0, BookChange.archive);
    expect(shelf.firstId, second);
    expect((await shelf.compare(now)).single['expense'], 1500);
    await shelf.change(0, BookChange.restore);
    final paths = [root.path, other.path];
    await shelf.change(0, BookChange.delete);
    expect(await root.query('accounts'), isEmpty);
    expect(await root.query('entries'), isEmpty);
    expect(await Directory('${paths.first}.images').list().toList(), isEmpty);
    expect((await balances(other)).first['name'], '家用钱包');
    expect((await balances(other)).first['balance'], -1500);
    await shelf.init();
    expect(shelf.books.single['id'], second);
    await shelf.change(second, BookChange.delete);
    expect(await File(paths.last).exists(), isFalse);
    expect(await Directory('${paths.last}.images').exists(), isFalse);
    expect(shelf.books, isEmpty);
    await shelf.init();
    expect(shelf.firstId, isNull);
    final newId = await shelf.create('新账本');
    expect(newId, greaterThan(second));
    await shelf.change(newId, BookChange.archive);
    await shelf.init();
    expect(shelf.activeBooks, isEmpty);
    expect(shelf.books.single['id'], newId);
    await shelf.change(newId, BookChange.restore);
    final fresh = await shelf.store(newId);
    expect((await balances(fresh)).first['balance'], 0);
    await recordEntry(fresh, lunch);
    expect((await balances(fresh)).first['balance'], -2500);
  });

  testWidgets('旧账本归类、原位筛选、搜索及恢复', (tester) async {
    final db = (await tester.runAsync(memoryBook))!;
    addTearDown(db.close);
    final shelf = BookShelf(db);
    await tester.runAsync(() async {
      await db.execute(
        'CREATE TABLE local_books(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL, budget INTEGER, last_entry TEXT)',
      );
      await db.insert('local_books', {'id': 0, 'name': '总资产', 'budget': 8200});
      await shelf.init();
      await shelf.create('旅行');
    });
    int? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BooksPage(
            shelf: shelf,
            activeId: 0,
            manage: (_, _, _) async {},
            enter: (id, page) async {
              opened = id;
            },
            refresh: () async {},
            create: () async {},
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await tester.tap(f.hitTestable().last);
      await tester.pumpAndSettle();
    }

    await tap(find.text('我参与'));
    final empty = find.text('暂未参与其他账本');
    expect(tester.widget<Text>(empty).style?.color, LedgerColors.emptyText);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('全部').hitTestable(), findsOneWidget);
    expect(find.text('总资产'), findsNothing);
    await tap(find.text('我创建'));
    expect(find.text('总资产'), findsOneWidget);
    await tap(find.byTooltip('账本管理'));
    await tap(find.text('标为「我参与」'));
    await tester.runAsync(() async {
      final reloaded = BookShelf(db);
      await reloaded.init();
      expect(reloaded.books.first['budget'], 8200);
      expect(reloaded.books.last['joined'], 1);
    });
    await tester.pumpAndSettle();
    expect(find.text('旅行'), findsNothing);
    await tap(find.text('我参与'));
    expect(find.text('旅行'), findsOneWidget);
    expect(find.text('总资产'), findsNothing);
    expect(empty, findsNothing);
    await tap(find.text('旅行'));
    expect(opened, shelf.books.last['id']);
    await tester.enterText(find.byType(TextField), '总');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的账本'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tap(find.byTooltip('账本管理'));
    await tap(find.text('标为「我创建」'));
    await tester.runAsync(shelf.read);
    await tester.pumpAndSettle();
    expect(empty, findsOneWidget);
    await tap(find.text('全部'));
    expect(find.text('总资产'), findsOneWidget);
    expect(find.text('旅行'), findsOneWidget);
  });

  test('重启后账本、预算与流水独立，跨账本报表不重复统计转账', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final tmp = await Directory.systemTemp.createTemp('books_');
    final old = await databaseFactory.getDatabasesPath();
    await databaseFactory.setDatabasesPath(tmp.path);
    addTearDown(() async {
      await databaseFactory.setDatabasesPath(old);
      await tmp.delete(recursive: true);
    });
    final root = await openLedger();
    addTearDown(root.close);
    await recordEntry(root, lunch);
    final s = BookShelf(root);
    await s.init();
    final id = await s.create(' 旅行 ');
    await expectLater(s.create('旅行'), throwsA(isA<DatabaseException>()));
    final travel = await s.store(id);
    expect(await travel.query('entries'), isEmpty);
    await s.update(id, {'budget': 90000});
    await recordEntry(travel, {...lunch, 'amount': 780});
    await recordEntry(travel, lunch, flow: '转账', target: 2);
    await s.close();
    final after = BookShelf(root);
    await after.init();
    addTearDown(after.close);
    final rows = await after.compare(now);
    expect(rows.map((b) => b['name']), ['总资产', '旅行']);
    expect(rows.map((b) => b['budget']), [null, 90000]);
    expect(rows.map((b) => b['expense']), [2500, 780]);
    expect(await root.query('entries'), hasLength(1));
  });

  testWidgets('总资产 → 账户 → 支付宝，只看相关流水，新增默认使用支付宝', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = (await tester.runAsync(memoryBook))!;
    databaseFactory = databaseFactoryFfiNoIsolate;
    final tmp = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('book_ui_'),
    ))!;
    final old = (await tester.runAsync(databaseFactory.getDatabasesPath))!;
    await tester.runAsync(() => databaseFactory.setDatabasesPath(tmp.path));
    addTearDown(() async {
      await databaseFactory.setDatabasesPath(old);
      await tmp.delete(recursive: true);
    });
    addTearDown(db.close);
    await tester.runAsync(() async {
      await recordEntry(db, lunch);
      await recordEntry(db, {
        ...lunch,
        'child': '晚餐',
        'amount': 3470,
        'account': 2,
      });
      await recordEntry(
        db,
        {...lunch, 'child': '转账', 'amount': 4300},
        flow: '转账',
        target: 2,
      );
      await recordEntry(
        db,
        {...lunch, 'child': '转账', 'amount': 200, 'account': 2},
        flow: '转账',
        target: 1,
      );
    });
    Future<void> settle() async {
      await tester.pump();
      // 真实 SQLite 和文件删除可能比路由动画更晚结束。
      for (int i = 0; i < 120; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (i >= 5 &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder f) async {
      await tester.tap(f.hitTestable().last);
      await settle();
    }

    await tester.pumpWidget(Qingji(database: db));
    await settle();
    Color? background() =>
        tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor;
    final booksColor = background();
    expect(booksColor, isNot(Colors.white));
    await tap(find.text('财报'));
    expect(background(), booksColor);
    await tap(find.text('账本'));
    for (final name in ['总资产', '账户', '支付宝']) {
      await tap(find.text(name));
    }
    expect(find.text('午餐'), findsNothing);
    await tap(find.text('晚餐'));
    expect(find.text('保存修改'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.enterText(find.byKey(const Key('amount')), '123.45');
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.text('−34.70'), findsOneWidget);
    for (final title in ['晚餐', '+43.00', '−2.00', '¥ 6.30']) {
      expect(find.text(title), findsOneWidget);
    }
    await tap(find.byTooltip('记一笔'));
    expect(find.text('支付宝'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('amount')), '12.34');
    await settle();
    await tap(find.text('保存支出'));
    expect(find.text('−12.34'), findsOneWidget);
    expect(find.text('¥ −6.04'), findsOneWidget);
    expect(find.text('午餐'), findsNothing);
    final saved = (await tester.runAsync(
      () => db.query('entries', where: 'amount=1234'),
    ))!.single;
    expect(saved['account'], 2);
    await tap(find.byTooltip('返回'));
    expect(find.text('−6.04'), findsOneWidget);
    expect(find.text('本地迁移'), findsNothing);
    await tap(find.text('账本'));
    await tap(find.text('新建账本'));
    await tester.enterText(find.byType(TextField).last, '旅行');
    await tap(find.text('创建账本'));
    expect(find.text('旅行'), findsOneWidget);
    await tap(find.byTooltip('查看流水'));
    expect(find.text('本月暂无账单，点 ＋ 记一笔'), findsOneWidget);
    await tap(find.text('我的'));
    expect(find.text('基础功能'), findsOneWidget);
    expect(find.text('旅行'), findsOneWidget);
    await tap(find.text('分类管理'));
    expect(find.text('一级分类'), findsOneWidget);
    await tap(find.byTooltip('收起'));
    await tap(find.text('本地迁移'));
    expect(find.text('加密保存为 .qi 文件'), findsOneWidget);
    expect(find.text('支持 .qi 和旧版 .qingji'), findsOneWidget);
    for (final label in ['只替换「旅行」', '备份全部账本', '恢复全部账本', '导入旧版 JSON']) {
      expect(find.text(label), findsOneWidget);
    }
    await tap(find.text('备份全部账本'));
    await tester.enterText(find.byType(TextField).first, '1234');
    await tap(find.text('加密并保存'));
    expect(find.text('密码至少 8 位'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'test-only-1234');
    await tap(find.text('加密并保存'));
    expect(find.text('两次密码不一致'), findsOneWidget);
    await tap(find.text('关闭'));
    expect(find.text('设置备份密码'), findsNothing);
    await tap(find.text('账户管理'));
    expect(find.text('本地迁移'), findsNothing);
    await tap(find.byTooltip('返回'));
    expect(find.text('基础功能'), findsOneWidget);
    await tap(find.text('意见反馈'));
    for (int i = 0; i < 10 && find.text('反馈类型').evaluate().isEmpty; i++) {
      await settle();
    }
    expect(find.text('反馈类型'), findsOneWidget);
    for (final type in ['问题', '需求', '功能建议', 'Bug']) {
      await tap(find.text(type));
    }
    await tap(find.text('保存反馈'));
    expect(find.text('请填写反馈内容'), findsOneWidget);
    await tap(find.text('添加图片'));
    expect(find.text('从相册选择'), findsOneWidget);
    expect(find.text('拍照'), findsOneWidget);
    await tester.tapAt(const Offset(10, 50));
    await settle();
    await tester.enterText(find.byType(TextField).first, '无法查看明细');
    await tap(find.text('保存反馈'));
    await tap(find.text('反馈记录'));
    expect(find.text('待上传'), findsOneWidget);
    expect(find.text('Bug'), findsOneWidget);
    expect(find.text('无法查看明细'), findsOneWidget);
    await tap(find.byTooltip('删除反馈'));
    await tap(find.text('删除'));
    await settle();
    expect(find.text('暂无反馈'), findsOneWidget);
    await tap(find.byTooltip('返回'));
    await tap(find.byTooltip('返回'));
    await tap(find.text('切换账本'));
    expect(find.text('新建账本'), findsOneWidget);
    await tap(find.byTooltip('账本管理').first);
    await tap(find.text('按年归档'));
    await tap(find.textContaining('年 · 5 笔'));
    await tap(find.text('归档'));
    await tap(find.text('已归档'));
    await tap(find.text('总资产'));
    expect(find.text('只读'), findsOneWidget);
    await tap(find.text('恢复 ${now.year} 年流水'));
    await tap(find.text('恢复'));
    expect(find.text('旅行'), findsOneWidget);
    await tap(find.byTooltip('账本管理').last);
    await tap(find.text('归档账本'));
    await tap(find.text('归档'));
    expect(find.text('旅行'), findsNothing);
    await tap(find.text('已归档'));
    await tap(find.text('旅行'));
    await tap(find.text('恢复账本'));
    await tap(find.text('恢复'));
    await tap(find.byTooltip('账本管理').last);
    await tap(find.text('删除账本'));
    await tap(find.text('取消'));
    expect(find.text('旅行'), findsOneWidget);
    await tap(find.byTooltip('账本管理').last);
    await tap(find.text('删除账本'));
    await tap(find.text('删除'));
    expect(find.text('旅行'), findsNothing);
    expect((await tester.runAsync(() => db.query('entries')))!, hasLength(5));
    expect(find.text('总资产'), findsOneWidget);
    await tap(find.byTooltip('账本管理'));
    await tap(find.text('删除账本'));
    await tap(find.text('删除'));
    expect(find.text('暂无账本'), findsOneWidget);
    expect(find.byTooltip('账本管理'), findsNothing);
    expect((await tester.runAsync(() => db.query('entries')))!, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle();
  });
}
