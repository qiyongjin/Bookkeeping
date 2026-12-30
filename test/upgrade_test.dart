import 'package:bookkeeping/photos.dart';

import 'dart:convert';
import 'dart:io';

import 'package:bookkeeping/backup.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/reports.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('汇率按分四舍五入，欠款扣减资产', () {
    expect(openingCents(101, '基金账户', '7.5'), 758);
    expect(openingCents(101, '信用卡', '1'), -101);
    expect(openingCents(100, '负债账户', '0.91'), -91);
    expect(() => openingCents(1, '储蓄卡', '0'), throwsFormatException);
    expect(validFee('100.01'), isFalse);
    expect(validFee('0.15'), isTrue);
  });
  test('旧版文件升级、保存重开、财报及转账核对', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('qingji_test_');
    final path = '${dir.path}/test.db';
    Future<Database> open(int v) => databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: v,
        onCreate: createLedger,
        onUpgrade: upgradeLedger,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
      ),
    );
    var db = await open(1);
    addTearDown(() async {
      if (db.isOpen) await db.close();
      await dir.delete(recursive: true);
    });
    final fields = {
      'parent': '餐饮',
      'child': '午餐',
      'amount': 2500,
      'account': 1,
      'icon': 'coffee',
      'note': '面',
      'at': DateTime(2026, 12, 18).toIso8601String(),
      'income': 0,
    };
    await db.insert('entries', fields);
    final old = utf8.encode(
      jsonEncode({
        'qingji': 1,
        for (final table in [
          'accounts',
          'groups_',
          'categories',
          'templates',
          'entries',
        ])
          table: await db.query(table),
      }),
    );
    await db.close();
    db = await open(2);
    final v2 = utf8.encode(
      jsonEncode({
        'qingji': 2,
        for (final table in [
          'groups_',
          'accounts',
          'categories',
          'templates',
          'entries',
          'members',
          'merchants',
          'projects',
          'entry_info',
          'receipts',
        ])
          table: await db.query(table),
      }),
    );
    await db.close();
    db = await open(3);
    final v3 = utf8.encode(
      jsonEncode({
        'qingji': 3,
        for (final t in backupTables) t: await db.query(t),
      }),
    );
    await db.close();
    db = await open(ledgerVersion);
    expect((await monthlyTotals(db)).single['expense'], 2500);
    await restoreBook(db, readBook(v3));
    expect((await db.query('entries')).single['archived'], 0);
    expect((await balances(db)).first['included'], 1);
    await restoreBook(db, readBook(v2));
    expect((await balances(db)).first['balance'], -2500);
    await recordEntry(
      db,
      {...fields, 'amount': 12500, 'income': 1, 'parent': '工资', 'child': ''},
      tags: {'members': '小七', 'merchants': '公司', 'projects': '开发'},
      photo: 'YWJj',
    );
    await recordEntry(db, {...fields, 'amount': 2000}, flow: '转账', target: 2);
    await expectLater(
      recordEntry(db, fields, flow: '转账', target: 1),
      throwsFormatException,
    );
    await db.close();
    db = await open(ledgerVersion);
    final accounts = await balances(db);
    expect(accounts.map((e) => e['balance']), [8000, 2000, 0]);
    final rows = await transactions(db, DateTime(2026), DateTime(2027));
    expect(rows.length, 3);
    expect((await transactions(db, DateTime(2025), DateTime(2026))).length, 0);
    for (final (i, key) in [
      '工资',
      '工资',
      '日常资金 / 微信零钱',
      '小七',
      '开发',
      '公司',
    ].indexed) {
      final report = ReportData(rows, i);
      expect(report.totals, [2500, 12500]);
      expect(report.parts[1][key], 12500);
      expect(report.matching(1, key).single['amount'], 12500);
      expect(
        report.matching(0, report.parts[0].keys.single).single['amount'],
        2500,
      );
      expect(report.csv(2026), contains('125.00'));
    }
    expect(ReportData(rows, 0).icons[(0, '餐饮')], 'fork-knife');
    expect(ReportData(rows, 1).icons[(0, '餐饮 / 午餐')], 'bowl-food');
    await db.insert('categories', {
      'income': 0,
      'parent': '运动',
      'child': '',
      'icon': 'ph:barbell',
    });
    final bytes = await exportBook(db);
    await recordEntry(db, {...fields, 'amount': 0}, flow: '余额');
    expect((await balances(db)).first['balance'], 0);
    await db.delete('entries');
    expect(await db.query('receipts'), isEmpty);
    expect(await db.query('entry_info'), isEmpty);
    await restoreBook(db, readBook(bytes));
    expect((await balances(db)).first['balance'], 8000);
    final reference = (await db.query('receipts')).single['photo'] as String;
    expect(reference, endsWith('.img'));
    expect(await photoData(db, reference), 'YWJj');
    final saved = await db.query('categories', where: "parent='运动'");
    expect(saved.single['icon'], 'ph:barbell');
    final invalid = readBook(bytes);
    invalid['categories']!.first['icon'] = 'ph:../bad';
    await expectLater(restoreBook(db, invalid), throwsFormatException);
    await restoreBook(db, readBook(old));
    expect((await balances(db)).first['balance'], -2500);
    expect(await db.query('entry_info'), isEmpty);
  });
}
