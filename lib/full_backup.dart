import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:sqflite/sqflite.dart';

import 'backup.dart';
import 'books.dart';
import 'ledger.dart';

// v1: QINGJI + 版本、16 字节盐、随机 nonce、密文和认证标签。
const fullBackupLimit = 64 * 1024 * 1024;
const _expandedLimit = 512 * 1024 * 1024;
final _magic = ascii.encode('QINGJI\x01');
Uint8List _random(int size) {
  final rng = Random.secure();
  return Uint8List.fromList(List.generate(size, (_) => rng.nextInt(256)));
}

class BadPassword implements Exception {}

class BackupTooLarge implements Exception {}

Future<Uint8List> _crypt(
  Uint8List input,
  String password, {
  required bool seal,
}) async {
  final cipher = AesGcm.with256bits();
  final start = _magic.length + 16;
  final salt = seal
      ? _random(16)
      : Uint8List.sublistView(input, _magic.length, start);
  final key = await Pbkdf2.hmacSha256(
    iterations: 600000,
    bits: 256,
  ).deriveKeyFromPassword(password: password, nonce: salt);
  try {
    if (seal) {
      final box = await cipher.encrypt(input, secretKey: key, aad: _magic);
      return (BytesBuilder(copy: false)
            ..add(_magic)
            ..add(salt)
            ..add(box.concatenation()))
          .takeBytes();
    }
    final box = SecretBox.fromConcatenation(
      Uint8List.sublistView(input, start),
      nonceLength: cipher.nonceLength,
      macLength: cipher.macAlgorithm.macLength,
    );
    final clear = await cipher.decrypt(box, secretKey: key, aad: _magic);
    return clear is Uint8List ? clear : Uint8List.fromList(clear);
  } on SecretBoxAuthenticationError {
    throw BadPassword();
  } finally {
    key.destroy();
  }
}

Future<Uint8List> _worker(Uint8List bytes, String password, bool seal) =>
    Isolate.run(() => _crypt(bytes, password, seal: seal));

RowData _metadata(RowData b) => {
  for (final k in ['id', 'name', 'budget', 'joined']) k: b[k],
};
Uint8List _line(Object value) => utf8.encode('${jsonEncode(value)}\n');

// 每次只从 SQLite 读取一批，图片单独读取，避免整本账同时展开。
Stream<List<int>> _snapshot(BookShelf shelf, int active) async* {
  final books = shelf.books;
  yield _line({
    'schema': ledgerVersion,
    'active': active,
    'books': books.map(_metadata).toList(),
  });
  for (final b in books) {
    final db = await shelf.store(b['id'] as int);
    for (final table in backupTables) {
      int? cursor;
      while (true) {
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
        yield _line([
          table,
          [
            for (final row in rows) {...row}..remove('_cursor'),
          ],
        ]);
      }
      yield _line([table, []]);
    }
  }
}

Stream<List<int>> _bounded(Stream<List<int>> input) async* {
  int size = 0;
  await for (final bytes in input) {
    size += bytes.length;
    if (size > _expandedLimit) throw BackupTooLarge();
    yield bytes;
  }
}

Future<Uint8List> exportAll(
  BookShelf shelf,
  int active,
  String password,
) async {
  if (password.trim().runes.length < 8) throw const FormatException('密码至少 8 位');
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in gzip.encoder.bind(
    _bounded(_snapshot(shelf, active)),
  )) {
    if (bytes.length + chunk.length + 51 > fullBackupLimit) {
      throw BackupTooLarge();
    }
    bytes.add(chunk);
  }
  return _worker(bytes.takeBytes(), password, true);
}

Stream<List<int>> _blocks(Uint8List buffer) async* {
  for (int i = 0; i < buffer.length; i += 16384) {
    yield Uint8List.sublistView(buffer, i, min(i + 16384, buffer.length));
  }
}

Future<void> _removeStores(List<RowData> books) async {
  for (final b in books) {
    final name = BookShelf.storagePath(b);
    if (name == null) continue;
    try {
      await deleteDatabase(name);
    } on Exception {
      // 清理旧文件失败也不能回滚已提交的目录。
    }
  }
}

class PreparedBackup {
  PreparedBackup._(this.books, this.active);
  final List<RowData> books;
  final int active;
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
  }
}

void _check(bool ok) {
  if (!ok) throw const FormatException('备份内容无效');
}

Future<PreparedBackup> prepareBackup(Uint8List file, String password) async {
  if (file.length > fullBackupLimit) throw BackupTooLarge();
  _check(
    file.length > 51 &&
        ascii.decode(file.sublist(0, _magic.length)) == 'QINGJI\x01',
  );
  final bytes = await _worker(file, password, false);
  final lines = _bounded(gzip.decoder.bind(_blocks(bytes)))
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  final input = StreamIterator(lines);
  PreparedBackup? prepared;
  try {
    _check(await input.moveNext());
    final header = jsonDecode(input.current) as RowData;
    _check(header['schema'] == ledgerVersion);
    final active = header['active'] as int;
    final generation = _random(16)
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
      final budget = item['budget'];
      _check(budget == null || (budget is int && budget >= 0));
      books.add({..._metadata(item), 'storage': generation});
    }
    _check(ids.contains(0) && ids.contains(active));
    prepared = PreparedBackup._(books, active);
    Stream<List<RowData>> chunks(String table) async* {
      while (await input.moveNext()) {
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
          'SELECT count(*) n,max(at) latest,(SELECT count(*) FROM receipts) photos FROM entries',
        )).single;
        book['last_entry'] = summary['latest'];
        prepared.entries += summary['n'] as int;
        prepared.photos += summary['photos'] as int;
      } finally {
        await db.close();
      }
    }
    _check(!await input.moveNext());
    return prepared;
  } catch (_) {
    await prepared?.discard();
    rethrow;
  } finally {
    await input.cancel();
  }
}
