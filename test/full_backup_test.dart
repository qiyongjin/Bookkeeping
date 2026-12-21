import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bookkeeping/backup.dart';
import 'package:bookkeeping/books.dart';
import 'package:bookkeeping/full_backup.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'edit_entry_test.dart' show lunch;

void main() {
  test('全部账本加密、验证、撤销、恢复和重启', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final old = await databaseFactory.getDatabasesPath();
    final dir = await Directory.systemTemp.createTemp('qingji_migration_');
    await databaseFactory.setDatabasesPath(dir.path);
    addTearDown(() async {
      await databaseFactory.setDatabasesPath(old);
      await dir.delete(recursive: true);
    });
    final root = await openLedger();
    addTearDown(root.close);
    final shelf = BookShelf(root);
    await shelf.init();
    addTearDown(shelf.close);
    final id = await shelf.create('旅行计划');
    await shelf.update(id, {'joined': 1, 'budget': 32100});
    await recordEntry(root, lunch, photo: 'YWJj');
    final other = await shelf.store(id);
    await recordEntry(other, {...lunch, 'amount': 4500}, flow: '转账', target: 2);
    const password = 'test-only-示例口令';
    final bytes = await exportAll(shelf, id, password);
    expect(utf8.decode(bytes, allowMalformed: true), isNot(contains('旅行计划')));
    await shelf.update(id, {'budget': 45});
    await shelf.create('保留到确认');
    await root.delete('entries');
    await expectLater(
      prepareBackup(bytes, 'wrong-password'),
      throwsA(isA<BadPassword>()),
    );
    final invalid = Uint8List.fromList(bytes);
    invalid[invalid.length - 1] ^= 1;
    await expectLater(
      prepareBackup(invalid, password),
      throwsA(isA<BadPassword>()),
    );
    final cancelled = await prepareBackup(bytes, password);
    expect(cancelled.entries, 2);
    expect(cancelled.photos, 1);
    await cancelled.discard();
    expect(shelf.books, hasLength(3));
    expect(await root.query('entries'), isEmpty);
    final restored = await prepareBackup(bytes, password);
    expect(restored.active, id);
    await restored.restore(shelf);
    await restored.discard();
    expect(shelf.books, hasLength(2));
    await shelf.close();
    final reopened = BookShelf(root);
    await reopened.init();
    addTearDown(reopened.close);
    expect(reopened.books.last['name'], '旅行计划');
    expect(reopened.books.last['joined'], 1);
    expect(reopened.books.last['budget'], 32100);
    final first = await reopened.store(0);
    expect((await first.query('receipts')).single['photo'], 'YWJj');
    expect((await balances(await reopened.store(id)))[1]['balance'], 4500);
    final single = await exportBook(first);
    await restoreBook(await reopened.store(id), readBook(single));
    expect(await first.query('entries'), hasLength(1));
    expect((await balances(await reopened.store(id))).first['balance'], -2500);

    await reopened.close();
    final path = BookShelf.storagePath(reopened.books.first)!;
    final dbFile = File('${dir.path}/$path');
    final moved = await dbFile.rename('${dbFile.path}.moved');
    await expectLater(reopened.store(0), throwsFormatException);
    expect(await dbFile.exists(), isFalse);
    await moved.rename(dbFile.path);
    expect((await (await reopened.store(0)).query('entries')), hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
