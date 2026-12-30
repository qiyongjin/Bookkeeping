import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'backup.dart';
import 'backup_stream.dart';
import 'books.dart';
import 'ledger.dart';
import 'photos.dart';

RowData _metadata(RowData b) => {
  for (final k in ['id', 'name', 'budget', 'joined']) k: b[k],
  'archived': b['archived'] ?? 0,
};
Uint8List _line(Object value) => utf8.encode('${jsonEncode(value)}\n');

// 每次只从 SQLite 读取一批，图片单独读取，避免整本账同时展开。
Stream<List<int>> _snapshot(
  BookShelf shelf,
  int? active,
  BackupProgress tracker,
) async* {
  final books = shelf.books;
  _check(_validSelection(books, active));
  // 图片远大于常规流水，进度按处理工作量估算。
  const photoWeight = 1000;
  int total = 0, photos = 0, done = 0, images = 0, index = 0;
  for (final book in books) {
    tracker.check();
    final db = await shelf.store(book['id'] as int);
    final fields = [
      for (final t in backupTables) '(SELECT count(*) FROM $t) AS $t',
    ].join(',');
    final counts = (await db.rawQuery('SELECT $fields')).single;
    total += counts.values.cast<int>().reduce((a, b) => a + b);
    photos += counts['receipts'] as int;
  }
  yield _line({
    'schema': ledgerVersion,
    'active': active,
    'books': books.map(_metadata).toList(),
  });
  for (final b in books) {
    index++;
    final db = await shelf.store(b['id'] as int);
    for (final table in backupTables) {
      int? cursor;
      while (true) {
        tracker.check();
        final rows = await db.query(
          table,
          columns: ['rowid AS _cursor', '*'],
          where: cursor == null ? null : 'rowid > ?',
          whereArgs: cursor == null ? null : [cursor],
          orderBy: 'rowid',
          limit: table == 'receipts' ? 1 : 400,
        );
        if (rows.isEmpty) break;
        cursor = rows.last['_cursor'] as int;
        done += rows.length;
        if (table == 'receipts') images += rows.length;
        tracker.update(
          (done + images * photoWeight) / (total + photos * photoWeight) * 0.99,
          '账本  $index / ${books.length}        图片  $images / $photos',
        );
        yield _line([
          table,
          [
            for (final row in rows)
              {
                ...row,
                if (table == 'receipts')
                  'photo': await photoData(db, row['photo'] as String),
              }..remove('_cursor'),
          ],
        ]);
      }
      yield _line([table, []]);
    }
  }
}

Stream<Uint8List> exportAll(
  BookShelf shelf,
  int? active,
  String password, {
  BackupProgress? progress,
}) {
  final tracker = progress ?? BackupProgress();
  return sealBackup(_snapshot(shelf, active, tracker), password, tracker);
}

Future<void> _removeStores(List<RowData> books) async {
  for (final b in books) {
    final name = BookShelf.storagePath(b);
    if (name == null) continue;
    try {
      await deleteDatabase(name);
      await deletePhotoFolder(name);
    } on Exception {
      // 清理旧文件失败也不能回滚已提交的目录。
    }
  }
}

class PreparedBackup {
  PreparedBackup._(this.books, this.active);
  final List<RowData> books;
  final int? active;
  int entries = 0, photos = 0;
  bool _finished = false;

  Future<void> discard() async {
    if (_finished) return;
    _finished = true;
    await _removeStores(books);
  }

  // 所有新库都已验证。仅在用户确认后，用一次事务切换目录。
  Future<void> restore(BookShelf shelf) async {
    if (_finished) throw StateError('备份已处理');
    final old = shelf.books;
    await shelf.root.transaction((tx) async {
      if (old.any((b) => BookShelf.storagePath(b) == null)) {
        await clearLedger(tx);
      }
      await tx.delete('local_books');
      for (final book in books) {
        await tx.insert('local_books', book);
      }
    });
    _finished = true;
    shelf.books = books;
    try {
      await shelf.close();
    } on DatabaseException {
      // 目录已提交，旧库关闭失败不影响新账本。
    }
    await _removeStores(old);
    if (old.any((b) => BookShelf.storagePath(b) == null)) {
      await cleanPhotos(shelf.root);
    }
  }
}

bool _validSelection(List<RowData> books, int? active) {
  if (books.isEmpty) return false;
  if (active == null) return books.every((b) => b['archived'] == 1);
  return books.any((b) => b['id'] == active && b['archived'] == 0);
}

void _check(bool ok) {
  if (!ok) throw const FormatException('备份内容无效');
}

Future<PreparedBackup> prepareBackup(
  Stream<List<int>> file,
  String password, {
  int? length,
  BackupProgress? progress,
}) async {
  final tracker = progress ?? BackupProgress();
  final lines = openBackup(file, password, tracker, length);
  final input = StreamIterator(lines);
  PreparedBackup? prepared;
  try {
    _check(await input.moveNext());
    final header = jsonDecode(input.current) as RowData;
    _check(header['schema'] == 3 || header['schema'] == ledgerVersion);
    final active = header['active'] as int?;
    final generation = randomBytes(16)
        .map((x) => x.toRadixString(16).padLeft(2, '0'))
        .join();
    final ids = <int>{}, names = <String>{};
    final books = <RowData>[];
    for (final item in (header['books'] as List).cast<RowData>()) {
      final id = item['id'] as int, name = item['name'] as String;
      _check(
        id >= 0 &&
            ids.add(id) &&
            name.trim().isNotEmpty &&
            names.add(name.toLowerCase()),
      );
      _check(item['joined'] is int && [0, 1].contains(item['joined']));
      _check([0, 1].contains(item['archived'] ?? 0));
      final budget = item['budget'];
      _check(budget == null || (budget is int && budget >= 0));
      books.add({..._metadata(item), 'storage': generation});
    }
    _check(_validSelection(books, active));
    prepared = PreparedBackup._(books, active);
    Stream<List<RowData>> chunks(String table) async* {
      while (await input.moveNext()) {
        tracker.check();
        final part = jsonDecode(input.current) as List;
        _check(part.length == 2 && part.first == table);
        final rows = (part.last as List).cast<RowData>();
        if (rows.isEmpty) return;
        yield rows;
      }
      throw const FormatException('备份不完整');
    }

    for (final book in books) {
      final db = await openLedger(BookShelf.storagePath(book)!);
      try {
        await db.transaction((tx) => replaceRows(tx, chunks));
        final summary = (await db.rawQuery(
          'SELECT count(*) n,max(CASE WHEN archived=0 THEN at END) latest,(SELECT count(*) FROM receipts) photos FROM entries',
        )).single;
        book['last_entry'] = summary['latest'];
        prepared.entries += summary['n'] as int;
        prepared.photos += summary['photos'] as int;
      } finally {
        await db.close();
      }
    }
    _check(!await input.moveNext());
    tracker.update(1, '全部数据已验证');
    return prepared;
  } catch (_) {
    await prepared?.discard();
    rethrow;
  } finally {
    await input.cancel();
  }
}
