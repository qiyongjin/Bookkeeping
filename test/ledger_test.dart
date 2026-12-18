import 'package:bookkeeping/backup.dart';
import 'package:bookkeeping/ledger.dart';
import 'package:bookkeeping/schedule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('金额精确到分', () {
    expect(cents('001.2'), 120);
    expect(cents('0.09'), 9);
    for (final s in ['1.234', '1e3', '-5', '']) {
      expect(cents(s), isNull);
    }
    expect(money(-123456), '−1,234.56');
  });

  test('按起始日重复，月底截短后恢复', () {
    final t = DateTime(2026, 1, 31, 8, 30);
    final after = t.add(const Duration(minutes: 1));
    expect(nextTime(Repeat.once, t, after), isNull);
    expect(nextTime(Repeat.weekly, t, after), DateTime(2026, 2, 7, 8, 30));
    expect(nextTime(Repeat.monthly, t, after), DateTime(2026, 2, 28, 8, 30));
    expect(
      nextTime(Repeat.monthly, t, DateTime(2026, 3)),
      DateTime(2026, 3, 31, 8, 30),
    );
    expect(nextTime(Repeat.daily, t, after, t), isNull);
  });
  test('调休补班、法定日及日历边界', () {
    final t = DateTime(2026, 1, 2, 9);
    expect(nextTime(Repeat.work, t, t), DateTime(2026, 1, 4, 9));
    expect(nextTime(Repeat.holiday, t, t), DateTime(2026, 2, 16, 9));
    expect(
      nextTime(Repeat.holiday, t, DateTime(2027)),
      DateTime(2027, 1, 1, 9),
    );
    expect(nextTime(Repeat.work, t, DateTime(2028)), isNull);
  });
  test('备份恢复收支和定时，损坏文件不改变原账本', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: ledgerVersion,
        onCreate: createLedger,
      ),
    );
    addTearDown(db.close);
    final time = DateTime(2026, 12, 15, 8);
    await db.insert('templates', {
      'amount': 2500,
      'account': 1,
      'parent': '餐饮',
      'child': '午餐',
      'note': '面',
      'icon': 'coffee',
      'title': '工作餐',
      'rule': 'daily',
      'start': time.toIso8601String(),
      'due': time.toIso8601String(),
    });
    await postDue(db, time);
    final bytes = await exportBook(db);
    await db.delete('entries');
    await db.delete('templates');
    await restoreBook(db, readBook(bytes));
    expect((await balances(db)).first['balance'], -2500);
    await postDue(db, time.add(const Duration(days: 1)));
    final bad = readBook(bytes);
    bad['entries']!.first['account'] = 9999;
    await expectLater(restoreBook(db, bad), throwsA(anything));
    expect((await balances(db)).first['balance'], -5000);
    final unknown = readBook(bytes);
    unknown['entries']!.first['other'] = 0;
    await expectLater(restoreBook(db, unknown), throwsFormatException);
    expect((await db.query('entries')).length, 2);
  });
  test('补记不重复，收入与初始余额独立', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: ledgerVersion,
        onCreate: createLedger,
      ),
    );
    addTearDown(db.close);
    final t = DateTime(2026, 12, 1, 8);
    final fields = {
      'amount': 1090,
      'parent': '餐饮',
      'child': '咖啡',
      'icon': 'coffee',
      'note': '',
      'account': 1,
    };
    await db.update('accounts', {'opening': 10000}, where: 'id=1');
    await db.insert('templates', {
      ...fields,
      'rule': 'daily',
      'start': t.toIso8601String(),
      'due': t.toIso8601String(),
    });
    await db.insert('entries', {
      ...fields,
      'income': 1,
      'at': t.toIso8601String(),
    });
    await Future.wait([
      for (int i = 0; i < 2; i++) postDue(db, DateTime(2026, 12, 4, 7)),
    ]);
    expect((await db.query('entries')).length, 4);
    expect((await balances(db)).first['balance'], 7820);
    expect(
      (await db.query('templates')).first['due'],
      DateTime(2026, 12, 4, 8).toIso8601String(),
    );
  });
}
