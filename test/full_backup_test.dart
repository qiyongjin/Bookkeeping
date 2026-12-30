import 'package:bookkeeping/photos.dart';

import 'dart:convert';

import 'package:bookkeeping/backup_stream.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:bookkeeping/app_name.dart';
import 'package:bookkeeping/backup.dart';
import 'package:bookkeeping/books.dart';
import 'package:bookkeeping/full_backup.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'edit_entry_test.dart' show lunch;
import 'legacy_book.dart';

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
    final legacy = await openLedger('old.db');
    await recordEntry(legacy, lunch);
    await legacy.insert('receipts', {'entry': 1, 'photo': 'YWJj'});
    await legacy.close();
    final migrated = await openLedger('old.db');
    final imageName = (await receiptName(migrated, 1))!;
    expect(imageName, endsWith('.img'));
    expect(await photoData(migrated, imageName), 'YWJj');
    await migratePhotos(migrated);
    expect(await receiptName(migrated, 1), imageName);
    await recordEntry(migrated, lunch, entryId: 1, photo: 'ZGVm');
    final second = (await receiptName(migrated, 1))!;
    expect(await photoData(migrated, second), 'ZGVm');
    expect(await File('${migrated.path}.images/$imageName').exists(), isFalse);
    await deleteEntry(migrated, 1);
    expect(await File('${migrated.path}.images/$second').exists(), isFalse);
    await migrated.close();
    final root = await openLedger();
    addTearDown(root.close);
    final shelf = BookShelf(root);
    await seedLegacyBook(root);
    await shelf.init();
    addTearDown(shelf.close);
    final id = await shelf.create('旅行计划');
    await shelf.update(id, {'joined': 1, 'budget': 32100});
    await recordEntry(root, lunch, photo: 'YWJj');
    final other = await shelf.store(id);
    await recordEntry(other, {...lunch, 'amount': 4500}, flow: '转账', target: 2);
    await shelf.change(0, BookChange.archive);
    await shelf.change(
      id,
      BookChange.archiveYear,
      (lunch['at'] as String).substring(0, 4),
    );
    const password = 'test-only-示例口令';
    final name = backupFileName(DateTime(2026, 12, 21, 9, 5, 8));
    expect(name, '小七记-全部账本-2026-12-21T090508.qi');
    final file = File('${dir.path}/$name');
    final progress = BackupProgress();
    await exportAll(
      shelf,
      id,
      password,
      progress: progress,
    ).cast<List<int>>().pipe(file.openWrite());
    expect(progress.value, greaterThan(0));
    final stopExport = BackupProgress();
    stopExport.addListener(() {
      if (!stopExport.cancelled) stopExport.cancel();
    });
    await expectLater(
      exportAll(shelf, id, password, progress: stopExport).drain<void>(),
      throwsA(isA<MigrationCancelled>()),
    );
    final stopImport = BackupProgress();
    stopImport.addListener(() {
      if (!stopImport.cancelled) stopImport.cancel();
    });
    await expectLater(
      prepareBackup(file.openRead(), password, progress: stopImport),
      throwsA(isA<MigrationCancelled>()),
    );
    expect(await root.query('entries'), hasLength(1));
    final bytes = await file.readAsBytes();
    expect(bytes[6], 2);
    expect(utf8.decode(bytes, allowMalformed: true), isNot(contains('旅行计划')));
    await shelf.update(id, {'budget': 45});
    await shelf.create('保留到确认');
    await root.delete('entries');
    await expectLater(
      prepareBackup(file.openRead(), 'wrong-password'),
      throwsA(isA<BadPassword>()),
    );
    final invalid = Uint8List.fromList(bytes);
    invalid[invalid.length - 1] ^= 1;
    await expectLater(
      prepareBackup(Stream.value(invalid), password),
      throwsA(isA<BadPassword>()),
    );
    await expectLater(
      prepareBackup(
        Stream.value(bytes.sublist(0, bytes.length - 20)),
        password,
      ),
      throwsFormatException,
    );
    final legacyBackup = await file.copy('${dir.path}/all.qingji');
    final cancelled = await prepareBackup(legacyBackup.openRead(), password);
    expect(cancelled.entries, 2);
    expect(cancelled.photos, 1);
    await cancelled.discard();
    expect(shelf.books, hasLength(3));
    expect(await root.query('entries'), isEmpty);
    final tracker = BackupProgress();
    final restored = await prepareBackup(
      file.openRead(),
      password,
      progress: tracker,
      length: bytes.length,
    );
    expect(tracker.value, 1);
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
    expect(reopened.firstId, id);
    expect(await reopened.archives(), hasLength(2));
    expect(await monthlyTotals(await reopened.store(id)), isEmpty);
    await reopened.change(0, BookChange.restore);
    final first = await reopened.store(0);
    final reference = (await first.query('receipts')).single['photo'] as String;
    expect(reference, endsWith('.img'));
    expect(await photoData(first, reference), 'YWJj');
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
    await reopened.change(0, BookChange.delete);
    expect(await dbFile.exists(), isFalse);
    final withoutDefault = await File('${dir.path}/remaining.qi').create();
    await exportAll(
      reopened,
      id,
      password,
    ).cast<List<int>>().pipe(withoutDefault.openWrite());
    final remaining = await prepareBackup(withoutDefault.openRead(), password);
    await remaining.restore(reopened);
    await reopened.init();
    expect(reopened.books.single['id'], id);
    expect((await balances(await reopened.store(id))).first['balance'], -2500);
    await reopened.change(id, BookChange.archive);
    final archiveFile = File('${dir.path}/archived.qi');
    await exportAll(
      reopened,
      null,
      password,
    ).cast<List<int>>().pipe(archiveFile.openWrite());
    await reopened.change(id, BookChange.delete);
    expect(reopened.books, isEmpty);
    final archived = await prepareBackup(archiveFile.openRead(), password);
    expect(archived.active, isNull);
    await archived.restore(reopened);
    await reopened.init();
    expect(reopened.firstId, isNull);
    expect((await reopened.archives()).single['id'], id);
    await reopened.change(id, BookChange.restore);
    expect((await balances(await reopened.store(id))).first['balance'], -2500);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
