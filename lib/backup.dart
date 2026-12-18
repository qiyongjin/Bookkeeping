import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'category_icons.dart';
import 'ledger.dart';
import 'schedule.dart';

const _v1 = ['groups_', 'accounts', 'categories', 'templates', 'entries'];
const _tables = [
  ..._v1,
  'members',
  'projects',
  'merchants',
  'entry_info',
  'receipts',
  'account_options',
];
const backupLimit = 20 * 1024 * 1024;

Future<Uint8List> exportBook(Database db) => db.transaction((tx) async {
  final data = <String, Object>{'qingji': 3};
  for (final table in _tables) {
    data[table] = await tx.query(table, orderBy: 'rowid');
  }
  final bytes = utf8.encode(jsonEncode(data));
  if (bytes.length > backupLimit) throw const FormatException();
  return bytes;
});

void _check(bool valid) {
  if (!valid) throw const FormatException('无效备份');
}

Map<String, List<RowData>> readBook(Uint8List bytes) {
  _check(bytes.length <= backupLimit);
  final data = jsonDecode(utf8.decode(bytes)) as RowData;
  _check([1, 2, 3].contains(data['qingji']));
  if (data['qingji'] == 2) data['account_options'] = [];
  if (data['qingji'] == 1) {
    for (final t in _tables.skip(_v1.length)) {
      data[t] = [];
    }
  }
  final book = {for (final t in _tables) t: (data[t] as List).cast<RowData>()};
  _check(book['accounts']!.isNotEmpty && book['groups_']!.isNotEmpty);
  return book;
}

void _validate(RowData row) {
  for (final key in ['name', 'kind', 'bucket', 'title', 'parent']) {
    if (row.containsKey(key)) _check((row[key] as String).trim().isNotEmpty);
  }
  if (row.containsKey('icon')) _check(validCategoryIcon(row['icon']));
  if (row.containsKey('income')) {
    _check(row['income'] == 0 || row['income'] == 1);
  }
  if (row.containsKey('opening')) {
    _check((row['opening'] as int).abs() < 1000000000000);
  }
  if (row.containsKey('flow')) _check(flows.contains(row['flow']));
  if (row.containsKey('photo')) {
    _check(base64Decode(row['photo'] as String).isNotEmpty);
  }
  if (row.containsKey('amount')) {
    _check(
      (row['amount'] as int) > 0 && (row['amount'] as int) < 9007199254740991,
    );
  }
  for (final key in ['at', 'start', 'until', 'due']) {
    final t = parseDate(row[key]);
    if (t == null) continue;
    _check(
      !t.isUtc &&
          t.year >= 1900 &&
          t.year <= 2201 &&
          t.toIso8601String() == row[key],
    );
  }
  if (row['rule'] != null) {
    final rule = Repeat.values.byName(row['rule'] as String);
    final start = parseDate(row['start'])!;
    final due = parseDate(row['due']);
    if (due != null) {
      _check(nextTime(rule, start, due, parseDate(row['until'])) == due);
    }
  } else {
    _check(row['due'] == null);
  }
}

// 只写入本地表结构允许的字段，任一步失败则回滚整个账本。
Future<void> restoreBook(Database db, Map<String, List<RowData>> book) =>
    db.transaction((tx) async {
      final accounts = {for (final row in book['accounts']!) row['id']: row};
      for (final options in book['account_options']!) {
        final row = accounts[options['account']]!;
        final original = options['original'] as int;
        _check(original >= 0 && original < 1000000000000);
        _check(currencies.containsKey(options['currency']));
        _check(options['currency'] != 'CNY' || options['rate'] == '1');
        _check(
          openingCents(
                original,
                row['kind'] as String,
                options['rate'] as String,
              ) ==
              row['opening'],
        );
        _check(
          validFee(options['purchase'] as String) &&
              validFee(options['redemption'] as String),
        );
        _check(RegExp(r'^(\d{4})?$').hasMatch(options['tail'] as String));
        _check(categoryIcons.containsKey(options['badge']));
      }
      for (final t in _tables.reversed) {
        await tx.delete(t);
      }
      for (final t in _tables) {
        final columns = await tx.rawQuery('PRAGMA table_info($t)');
        final batch = tx.batch();
        for (final row in book[t]!) {
          _check(columns.length == row.length);
          for (final col in columns) {
            final key = col['name'] as String;
            _check(row.containsKey(key));
            final value = row[key];
            if (value == null &&
                const {
                  'source',
                  'target',
                  'members',
                  'projects',
                  'merchants',
                  'rule',
                  'start',
                  'until',
                  'due',
                }.contains(key)) {
              continue;
            }
            _check(col['type'] == 'INTEGER' ? value is int : value is String);
          }
          _validate(row);
          batch.insert(t, row);
        }
        await batch.commit(noResult: true);
      }
      await ensureVisibleAccount(tx);
      _check((await tx.rawQuery('PRAGMA foreign_key_check')).isEmpty);
      _check(
        (await tx.rawQuery(
          'SELECT 1 FROM entry_info i JOIN entries e ON i.entry=e.id WHERE i.target=e.account OR (i.target IS NOT NULL AND e.income<>0) LIMIT 1',
        )).isEmpty,
      );
      await tx.execute(
        'UPDATE entries SET source=NULL WHERE source NOT IN (SELECT id FROM templates)',
      );
      _check(
        (await tx.rawQuery(
          'SELECT 1 FROM entries e JOIN templates t ON e.source=t.id WHERE e.at>=t.due LIMIT 1',
        )).isEmpty,
      );
    });
