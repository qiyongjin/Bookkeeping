import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import 'books.dart';
import 'ledger.dart';

const paymentApps = {
  'com.tencent.mm': '微信',
  'com.eg.android.AlipayGphone': '支付宝',
};

const paymentChannel = MethodChannel('xiaoqiji/payments');
final paymentRevision = ValueNotifier(0);

/// 同一台手机只监听一个目标账本。账户绑定与待确认记录留在该账本。
class PaymentSettings {
  PaymentSettings(this.shelf);
  final BookShelf shelf;
  int bookId = 0;
  bool enabled = false, automatic = false, income = true, expense = true;
  final sources = <String>{};

  Future<Database> get store => shelf.store(bookId);
  String get name =>
      shelf.books.firstWhere((b) => b['id'] == bookId)['name'] as String;

  Future<void> load() async {
    final data = jsonDecode(
      await paymentChannel.invokeMethod<String>('read') ?? '{}',
    ) as RowData;
    final id = data['book'];
    if (id is! int) return;
    if (!shelf.books.any((b) => b['id'] == id)) {
      await paymentChannel.invokeMethod<void>('write', '{}');
      return;
    }
    bookId = id;
    final db = await store;
    if (_fileName(db) != data['file'] || !await initialized(db)) {
      await paymentChannel.invokeMethod<void>('write', '{}');
      return;
    }
    sources.addAll(paymentApps.keys.where((pkg) => data[pkg] == true));
    enabled = data['enabled'] == true;
    automatic = data['automatic'] == true;
    income = data['income'] != false;
    expense = data['expense'] != false;
  }

  static Future<bool> initialized(
    DatabaseExecutor db,
  ) async => (await db.rawQuery(
    "SELECT 1 FROM sqlite_master WHERE type='table' AND name='payment_events'",
  )).isNotEmpty;

  static Future<void> prepare(Database db) => db.transaction((tx) async {
    await tx.execute(
      '''CREATE TABLE IF NOT EXISTS payment_sources(
      package TEXT PRIMARY KEY, account INTEGER REFERENCES accounts(id) ON DELETE SET NULL)''',
    );
    await tx.execute('''CREATE TABLE IF NOT EXISTS payment_events(
      id TEXT PRIMARY KEY, at TEXT NOT NULL, channel TEXT NOT NULL,
      amount INTEGER NOT NULL CHECK(amount>0), income INTEGER NOT NULL,
      merchant TEXT NOT NULL, parent TEXT NOT NULL, child TEXT NOT NULL,
      account INTEGER REFERENCES accounts(id) ON DELETE SET NULL,
      reason TEXT NOT NULL, status TEXT NOT NULL)''');
    await tx.execute(
      'CREATE INDEX IF NOT EXISTS payment_date ON payment_events(at)',
    );
  });

  String _fileName(Database db) =>
      db.path.replaceAll('\\', '/').split('/').last;

  Future<void> save() async {
    final db = await store;
    await prepare(db);
    await paymentChannel.invokeMethod<void>(
      'write',
      jsonEncode({
        'file': _fileName(db),
        'book': bookId,
        'enabled': enabled,
        'automatic': automatic,
        'income': income,
        'expense': expense,
        for (final pkg in paymentApps.keys) pkg: sources.contains(pkg),
      }),
    );
  }

  Future<void> bind(String pkg, int account) async {
    final db = await store;
    await prepare(db);
    await db.insert('payment_sources', {
      'package': pkg,
      'account': account,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<int> pending(Database db) async {
    if (!await initialized(db)) return 0;
    return Sqflite.firstIntValue(
      await db.rawQuery(
        "SELECT count(*) FROM payment_events WHERE status='待确认'",
      ),
    )!;
  }
}
