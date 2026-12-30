import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

final _filename = RegExp(r'^[0-9a-f]{32}\.img$');
Directory _folder(String dbPath) => Directory('$dbPath.images');

File _file(String dbPath, String name) {
  if (!_filename.hasMatch(name)) throw const FormatException('图片路径无效');
  return File('${_folder(dbPath).path}/$name');
}

Future<String> photoData(DatabaseExecutor db, String value) async {
  if (!_filename.hasMatch(value)) return value;
  final bytes = await _file(db.database.path, value).readAsBytes();
  if (bytes.isEmpty) throw const FormatException('图片为空');
  return base64Encode(bytes);
}

// 先写入全新文件并刷盘。SQLite 提交前不覆盖原图。
Future<String> savePhoto(DatabaseExecutor db, String data) async {
  final path = db.database.path;
  if (path == inMemoryDatabasePath) return data;
  final bytes = base64Decode(data);
  if (bytes.isEmpty) throw const FormatException('图片为空');
  final rng = Random.secure();
  final id = List.generate(
    16,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final name = '$id.img';
  await _folder(path).create(recursive: true);
  await _file(path, name).writeAsBytes(bytes, flush: true);
  return name;
}

Future<void> removePhoto(DatabaseExecutor db, String? name) async {
  if (name == null || !_filename.hasMatch(name)) return;
  try {
    await _file(db.database.path, name).delete();
  } on FileSystemException {
    // 下次打开账本时再次清理。
  }
}

Future<String?> receiptName(DatabaseExecutor db, int id) async {
  final rows = await db.query('receipts', where: 'entry=?', whereArgs: [id]);
  return rows.firstOrNull?['photo'] as String?;
}

Future<void> deleteEntry(Database db, int id) async {
  final old = await db.transaction((tx) async {
    final name = await receiptName(tx, id);
    final removed = await tx.delete(
      'entries',
      where: 'id=? AND archived=0',
      whereArgs: [id],
    );
    if (removed != 1) throw const FormatException('流水已归档或不存在');
    return name;
  });
  await removePhoto(db, old);
}

// 每次迁移一张，意外退出后可从未完成的记录继续。
Future<void> migratePhotos(Database db) async {
  if (db.path == inMemoryDatabasePath) return;
  int? last;
  while (true) {
    final rows = await db.query(
      'receipts',
      where: last == null
          ? "photo NOT LIKE '%.img'"
          : "entry>? AND photo NOT LIKE '%.img'",
      whereArgs: last == null ? null : [last],
      orderBy: 'entry',
      limit: 1,
    );
    if (rows.isEmpty) break;
    last = rows.single['entry'] as int;
    try {
      final name = await savePhoto(db, rows.single['photo'] as String);
      await db.update(
        'receipts',
        {'photo': name},
        where: 'entry=?',
        whereArgs: [last],
      );
    } on FileSystemException {
      // 空间不足时仍能从原字段读图，下次打开重试。
      break;
    }
  }
  await cleanPhotos(db);
}

Future<void> cleanPhotos(Database db) async {
  if (db.path == inMemoryDatabasePath) return;
  final dir = _folder(db.path);
  try {
    if (!await dir.exists()) return;
    await db.transaction((tx) async {
      final used = (await tx.query(
        'receipts',
        columns: ['photo'],
      )).map((r) => r['photo']).toSet();
      await for (final file in dir.list(followLinks: false)) {
        final name = file.uri.pathSegments.last;
        if (file is File && !used.contains(name)) await removePhoto(tx, name);
      }
    });
  } on FileSystemException {
    // 清理失败不影响读取。
  }
}

Future<void> deletePhotoFolder(String dbName) async {
  if (!RegExp(r'^qingji_(?:book|[0-9a-f]{32})_\d+\.db$').hasMatch(dbName)) {
    return;
  }
  final dir = _folder('${await getDatabasesPath()}/$dbName');
  if (await dir.exists()) await dir.delete(recursive: true);
}
