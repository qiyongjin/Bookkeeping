import 'photos.dart';

import 'package:sqflite/sqflite.dart';

import 'schedule.dart';

typedef RowData = Map<String, Object?>;

int? cents(String input) {
  final m = RegExp(r'^(\d{1,10})(?:\.(\d{0,2}))?$').firstMatch(input.trim());
  if (m == null) return null;
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

String money(int n) {
  final whole = (n.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'\d(?=(\d{3})+$)'),
    (m) => '${m[0]},',
  );
  return '${n < 0 ? '−' : ''}$whole.${(n.abs() % 100).toString().padLeft(2, '0')}';
}

const defaults = [
  ('餐饮', 'coffee', ['早餐', '午餐', '晚餐', '咖啡']),
  ('交通', 'truck', ['地铁', '公交', '打车']),
  ('购物', 'shoppingbag', ['日用品', '衣物']),
  ('居家', 'home', ['房租', '水电', '物业']),
  ('娱乐', 'music', ['音乐', '电影']),
  ('工资', 'briefcase', ['基本工资', '兼职收入', '补贴']),
  ('奖金', 'gift', <String>[]),
  ('理财', 'creditcard', <String>[]),
  ('红包', 'heart', <String>[]),
  ('其他', 'layers', <String>[]),
];

Future<void> createLedger(Database db, int version) async {
  await db.execute('CREATE TABLE groups_ (name TEXT PRIMARY KEY)');
  await db.execute(
    'CREATE TABLE accounts (id INTEGER PRIMARY KEY, name TEXT, bucket TEXT REFERENCES groups_(name), kind TEXT, opening INTEGER, UNIQUE(bucket,name))',
  );
  await db.execute(
    "CREATE TABLE categories (income INTEGER, parent TEXT, child TEXT, icon TEXT, PRIMARY KEY(income,parent,child))",
  );
  const fields =
      'amount INTEGER NOT NULL CHECK(amount>0), account INTEGER REFERENCES accounts(id), parent TEXT, child TEXT, icon TEXT, note TEXT';
  await db.execute(
    'CREATE TABLE templates (id INTEGER PRIMARY KEY AUTOINCREMENT, $fields, title TEXT, rule TEXT, start TEXT, until TEXT, due TEXT)',
  );
  await db.execute(
    'CREATE TABLE entries (id INTEGER PRIMARY KEY, $fields, income INTEGER, at TEXT, source INTEGER, UNIQUE(source,at))',
  );
  await db.execute('CREATE INDEX entry_date ON entries(at)');
  final batch = db.batch();
  for (final name in ['日常资金', '银行储蓄']) {
    batch.insert('groups_', {'name': name});
  }
  for (final name in ['微信零钱', '支付宝', '现金']) {
    batch.insert('accounts', {
      'name': name,
      'bucket': '日常资金',
      'kind': name == '现金' ? '现金账户' : '电子钱包',
      'opening': 0,
    });
  }
  for (final (i, (parent, icon, children)) in defaults.indexed) {
    for (final child in ['', ...children]) {
      batch.insert('categories', {
        'income': i < 5 ? 0 : 1,
        'parent': parent,
        'child': child,
        'icon': icon,
      });
    }
  }
  await batch.commit(noResult: true);
  if (version >= 2) await upgradeLedger(db, 1, version);
}

Future<Database> openLedger([String path = 'qingji.db']) async => openDatabase(
  path,
  version: ledgerVersion,
  onUpgrade: upgradeLedger,
  onOpen: migratePhotos,
  onCreate: createLedger,
  onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
);

DateTime? parseDate(Object? value) =>
    value == null ? null : DateTime.parse(value as String);

RowData expenseFields(RowData row) => {
  for (final k in ['amount', 'account', 'parent', 'child', 'icon', 'note'])
    k: row[k],
};

Future<void> postDue(Database db, DateTime now) async {
  await db.transaction((tx) async {
    final rows = await tx.query(
      'templates',
      where: 'due <= ?',
      whereArgs: [now.toIso8601String()],
    );
    for (final row in rows) {
      var due = parseDate(row['due']);
      final rule = Repeat.values.byName(row['rule'] as String);
      while (due != null && !due.isAfter(now)) {
        await tx.insert('entries', {
          ...expenseFields(row),
          'income': 0,
          'at': due.toIso8601String(),
          'source': row['id'],
        });
        due = nextTime(
          rule,
          parseDate(row['start'])!,
          due.add(const Duration(minutes: 1)),
          parseDate(row['until']),
        );
      }
      await tx.update(
        'templates',
        {'due': due?.toIso8601String()},
        where: 'id=?',
        whereArgs: [row['id']],
      );
    }
  });
}

const dimensions = {'members': '成员', 'projects': '项目', 'merchants': '商家'};
const flows = ['收支', '转账', '余额', '借入', '借出', '还款', '收款', '代付', '报销'];

const ledgerVersion = 4;
const currencies = {
  'CNY': '人民币',
  'HKD': '港币',
  'USD': '美元',
  'EUR': '欧元',
  'JPY': '日元',
};
bool isDebt(String kind) => kind == '信用卡' || kind == '负债账户';
int openingCents(int native, String kind, String rate) {
  if (!RegExp(r'^\d{1,6}(\.\d{1,6})?$').hasMatch(rate)) {
    throw const FormatException('请输入有效汇率，最多六位小数');
  }
  final parts = rate.split('.');
  final scale = BigInt.from(10).pow(parts.length == 1 ? 0 : parts.last.length);
  final multiplier = BigInt.parse(parts.join());
  if (multiplier == BigInt.zero) throw const FormatException('汇率须大于零');
  final amount =
      (BigInt.from(native) * multiplier + scale ~/ BigInt.two) ~/ scale;
  if (amount >= BigInt.from(1000000000000)) {
    throw const FormatException('折算金额过大');
  }
  return isDebt(kind) ? -amount.toInt() : amount.toInt();
}

bool validFee(String fee) =>
    fee.isEmpty ||
    (RegExp(r'^\d{1,3}(\.\d{1,4})?$').hasMatch(fee) &&
        double.parse(fee) <= 100);

Future<void> ensureVisibleAccount(DatabaseExecutor db) async {
  if ((await db.rawQuery(
    'SELECT 1 FROM accounts a LEFT JOIN account_options d ON a.id=d.account WHERE coalesce(d.hidden,0)=0 LIMIT 1',
  )).isEmpty) {
    throw const FormatException('至少保留一个可见账户');
  }
}

Future<void> upgradeLedger(Database db, int old, int version) async {
  if (old < 4 && version >= 4) {
    await db.execute(
      'ALTER TABLE entries ADD COLUMN archived INTEGER NOT NULL DEFAULT 0 CHECK(archived IN (0,1))',
    );
  }
  if (old < 3 && version >= 3) {
    await db.execute("""CREATE TABLE account_options(
 account INTEGER PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
 institution TEXT NOT NULL, tail TEXT NOT NULL, badge TEXT NOT NULL,
 currency TEXT NOT NULL, rate TEXT NOT NULL, original INTEGER NOT NULL,
 purchase TEXT NOT NULL, redemption TEXT NOT NULL, memo TEXT NOT NULL,
 hidden INTEGER NOT NULL CHECK(hidden IN (0,1)),
 included INTEGER NOT NULL CHECK(included IN (0,1)))""");
  }
  if (old >= 2) return;
  for (final table in dimensions.keys) {
    await db.execute('CREATE TABLE $table(name TEXT PRIMARY KEY NOT NULL)');
  }
  await db.execute("""CREATE TABLE entry_info(
 entry INTEGER PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE,
 flow TEXT NOT NULL, target INTEGER REFERENCES accounts(id),
 members TEXT REFERENCES members(name), projects TEXT REFERENCES projects(name),
 merchants TEXT REFERENCES merchants(name),
 CHECK ((flow='转账') = (target IS NOT NULL)))""");
  await db.execute(
    'CREATE TABLE receipts(entry INTEGER PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE, photo TEXT NOT NULL)',
  );
  await db.execute('CREATE INDEX by_account ON entries(account)');
}

Future<List<RowData>> balances(DatabaseExecutor db) => db.rawQuery("""
  SELECT a.*, d.institution,d.tail,d.badge,d.currency,d.rate,d.original,d.purchase,d.redemption,d.memo,coalesce(d.hidden,0) hidden,coalesce(d.included,1) included, a.opening + coalesce(sum(p.delta),0) balance
  FROM accounts a LEFT JOIN account_options d ON d.account=a.id LEFT JOIN (
   SELECT account, CASE WHEN income=1 THEN amount ELSE -amount END delta FROM entries
   UNION ALL SELECT i.target, e.amount FROM entry_info i JOIN entries e ON e.id=i.entry WHERE i.target IS NOT NULL
  ) p ON a.id=p.account GROUP BY a.id ORDER BY a.id
""");

Future<List<RowData>> monthlyTotals(DatabaseExecutor db) => db.rawQuery("""
 SELECT substr(e.at,1,7) AS ym, count(*) AS total,
   sum(CASE WHEN e.income=1 AND coalesce(i.flow,'收支')='收支' THEN e.amount ELSE 0 END) AS income,
   sum(CASE WHEN e.income=0 AND coalesce(i.flow,'收支')='收支' THEN e.amount ELSE 0 END) AS expense
 FROM entries e LEFT JOIN entry_info i ON i.entry=e.id
 WHERE e.archived=0
 GROUP BY ym ORDER BY ym DESC
""");

Future<List<RowData>> transactions(
  Database db,
  DateTime from,
  DateTime until, {
  int? accountId,
  bool? archived = false,
}) => db.rawQuery(
  """
 SELECT e.*,coalesce(i.flow,'收支') flow,i.target,i.members,i.projects,i.merchants,
 a.name accountName,a.bucket,t.name targetName,r.entry receipt,root.icon parentIcon
 FROM entries e JOIN accounts a ON a.id=e.account
 LEFT JOIN entry_info i ON e.id=i.entry LEFT JOIN accounts t ON i.target=t.id
 LEFT JOIN receipts r ON e.id=r.entry
 LEFT JOIN categories root ON root.income=e.income AND root.parent=e.parent AND root.child=''
 WHERE e.at>=? AND e.at<?
 ${archived == null ? '' : 'AND e.archived=?'}
 ${accountId == null ? '' : 'AND (e.account=? OR i.target=?)'}
 ORDER BY e.at DESC,e.id DESC
 """,
  [
    from.toIso8601String(),
    until.toIso8601String(),
    if (archived != null) archived ? 1 : 0,
    if (accountId != null) ...[accountId, accountId],
  ],
);

Future<void> recordEntry(
  Database db,
  RowData fields, {
  String? paymentId,
  int? entryId,
  String flow = '收支',
  int? target,
  Map<String, String> tags = const {},
  String? photo,
}) async {
  String? old;
  String? savedPhoto;
  try {
    await db.transaction((tx) async {
      if (!flows.contains(flow) ||
          flow == '转账' && (target == null || target == fields['account'])) {
        throw const FormatException('请选择不同的转入账户');
      }
      final row = {...fields};
      if (paymentId != null) {
        final count = await tx.update(
          'payment_events',
          {'status': '确认入账'},
          where: 'id=? AND status=?',
          whereArgs: [paymentId, '待确认'],
        );
        if (count != 1) throw const FormatException('这条通知已处理');
      }
      // 编辑余额记录时回填的是带方向的差额，新建时输入实际余额。
      if (flow == '余额' && entryId == null) {
        final current =
            (await balances(tx))
                    .firstWhere((a) => a['id'] == row['account'])['balance']
                as int;
        final delta = (row['amount'] as int) - current;
        if (delta == 0) throw const FormatException('余额没有变化');
        row['income'] = delta > 0 ? 1 : 0;
        row['amount'] = delta.abs();
      }
      if (flow == '转账') row['income'] = 0;
      final int id;
      if (entryId == null) {
        id = await tx.insert('entries', row);
      } else {
        id = entryId;
        final saved = await tx.update(
          'entries',
          row,
          where: 'id=? AND archived=0',
          whereArgs: [id],
        );
        if (saved != 1) throw const FormatException('账单已不存在');
        await tx.delete('entry_info', where: 'entry=?', whereArgs: [id]);
        old = await receiptName(tx, id);
        await tx.delete('receipts', where: 'entry=?', whereArgs: [id]);
      }
      if (flow != '收支' || tags.isNotEmpty) {
        final extra = <String, Object?>{
          'entry': id,
          'flow': flow,
          'target': target,
        };
        for (final table in dimensions.keys) {
          final name = tags[table]?.trim() ?? '';
          if (name.isEmpty) continue;
          await tx.insert(table, {
            'name': name,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          extra[table] = name;
        }
        await tx.insert('entry_info', extra);
      }
      if (photo != null) {
        savedPhoto = await savePhoto(tx, photo);
        await tx.insert('receipts', {'entry': id, 'photo': savedPhoto});
      }
    });
  } catch (_) {
    await removePhoto(db, savedPhoto);
    rethrow;
  }
  await removePhoto(db, old);
}

Future<void> deleteAccount(Database db, int id) => db.transaction((tx) async {
  final linked = await tx.rawQuery(
    'SELECT 1 FROM entries WHERE account=? UNION ALL SELECT 1 FROM entry_info WHERE target=? UNION ALL SELECT 1 FROM templates WHERE account=? LIMIT 1',
    [id, id, id],
  );
  if (linked.isNotEmpty) throw const FormatException('账户已关联账单或模板，无法删除');
  final rows = await tx.delete(
    'accounts',
    where: 'id=? AND (SELECT count(*) FROM accounts)>1',
    whereArgs: [id],
  );
  if (rows == 0) throw const FormatException('至少保留一个账户');
  await ensureVisibleAccount(tx);
});
