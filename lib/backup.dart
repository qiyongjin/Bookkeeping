import 'photos.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'category_icons.dart';
import 'ledger.dart';
import 'schedule.dart';

const _v1 = ['groups_', 'accounts', 'categories', 'templates', 'entries'];
const backupTables = [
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
  final data = <String, Object>{'qingji': ledgerVersion};
  for (final table in backupTables) {
    final rows = await tx.query(table, orderBy: 'rowid');
    data[table] = table != 'receipts'
        ? rows
        : [
            for (final row in rows)
              {...row, 'photo': await photoData(tx, row['photo'] as String)},
          ];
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
  _check([1, 2, 3, 4].contains(data['qingji']));
  if (data['qingji'] == 2) data['account_options'] = [];
  if (data['qingji'] == 1) {
    for (final t in backupTables.skip(_v1.length)) {
      data[t] = [];
    }
  }
  final book = {
    for (final t in backupTables) t: (data[t] as List).cast<RowData>(),
  };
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
Future<void> restoreBook(Database db, Map<String, List<RowData>> book) async {
  try {
    await db.transaction(
      (tx) => replaceRows(tx, (table) => Stream.value(book[table]!)),
    );
  } finally {
    await cleanPhotos(db);
  }
}

Future<void> clearLedger(DatabaseExecutor tx) async {
  // 新账本可能复用旧账户编号，恢复时解除本机的支付绑定。
  await tx.execute('DROP TABLE IF EXISTS payment_events');
  await tx.execute('DROP TABLE IF EXISTS payment_sources');
  for (final table in backupTables.reversed) {
    await tx.delete(table);
  }
}

Future<void> replaceRows(
  Transaction tx,
  Stream<List<RowData>> Function(String) chunks,
) async {
  await clearLedger(tx);
  for (final t in backupTables) {
    final columns = await tx.rawQuery('PRAGMA table_info($t)');
    await for (final rows in chunks(t)) {
      final batch = tx.batch();
      for (final input in rows) {
        final row = t == 'entries' ? {'archived': 0, ...input} : input;
        if (t == 'entries') _check([0, 1].contains(row['archived']));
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
        batch.insert(
          t,
          t == 'receipts'
              ? {...row, 'photo': await savePhoto(tx, row['photo'] as String)}
              : row,
        );
      }
      await batch.commit(noResult: true);
    }
  }
  _check((await tx.query('groups_', limit: 1)).isNotEmpty);
  final accounts = {
    for (final row in await tx.query('accounts')) row['id']: row,
  };
  _check(accounts.isNotEmpty);
  for (final options in await tx.query('account_options')) {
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
}
