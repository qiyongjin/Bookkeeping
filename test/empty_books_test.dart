import 'dart:io';

import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('首次使用为空，手动新建、归档、恢复、删除和重启', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('no_books_'),
    ))!;
    final old = (await tester.runAsync(databaseFactory.getDatabasesPath))!;
    await tester.runAsync(() => databaseFactory.setDatabasesPath(dir.path));
    addTearDown(() async {
      await databaseFactory.setDatabasesPath(old);
      await dir.delete(recursive: true);
    });
    Future<void> settle() async {
      for (var i = 0; i < 120; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (i >= 7 &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();
    }

    Future<void> tap(String text) async {
      await tester.tap(find.text(text).hitTestable().last);
      await settle();
    }

    Future<void> menu(String text) async {
      await tester.tap(find.byTooltip('账本管理'));
      await settle();
      await tap(text);
    }

    Future<Database> start() async {
      final db = (await tester.runAsync(() => openLedger()))!;
      await tester.pumpWidget(Qingji(database: db));
      await settle();
      expect(find.text('总资产'), findsNothing);
      expect(find.text('日常账本'), findsNothing);
      expect(find.text('暂无账本'), findsOneWidget);
      expect((await tester.runAsync(() => db.query('local_books')))!, isEmpty);
      return db;
    }

    Future<void> stop(Database db) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settle();
      await tester.runAsync(db.close);
    }

    final db = await start();
    await tap('我的');
    expect(find.text('账户管理'), findsNothing);
    await tap('本地迁移');
    expect(find.text('恢复全部账本'), findsOneWidget);
    expect(find.text('备份全部账本'), findsNothing);
    await tap('关闭');
    await tap('账本');
    await tap('财报');
    expect(find.text('暂无账本'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('记一笔').first);
    await settle();
    await tap('取消');
    expect((await tester.runAsync(() => db.query('local_books')))!, isEmpty);
    await tap('新建账本');
    await tester.enterText(find.byType(TextField).last, '测试账本');
    await tap('创建账本');
    expect(find.byTooltip('查看流水'), findsOneWidget);
    await tap('账本');
    await menu('归档账本');
    await tap('归档');
    expect(find.textContaining('账本均已归档'), findsOneWidget);
    await tap('已归档');
    await tap('测试账本');
    await tap('恢复账本');
    await tap('恢复');
    await menu('删除账本');
    await tap('删除');
    expect(find.text('暂无账本'), findsOneWidget);
    await stop(db);
    await stop(await start());
  });
}
