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
}

Future<Database> openLedger() async => openDatabase(
  'qingji.db',
  version: 1,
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

Future<List<RowData>> balances(Database db) => db.rawQuery("""
  SELECT a.*, a.opening + coalesce(sum(CASE WHEN e.income = 1 THEN e.amount ELSE -e.amount END),0) balance
  FROM accounts a LEFT JOIN entries e ON e.account=a.id
  GROUP BY a.id ORDER BY a.id
""");
