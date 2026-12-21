import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'theme.dart';
import 'ui.dart';

/// 旧账本仍在 qingji.db。目录只记录名称和设置，其他账本各用一个文件。
class BookShelf {
  BookShelf(this.root);
  final Database root;
  final _stores = <int, Future<Database>>{};
  List<RowData> books = [];
  Future<void> init() async {
    await root.execute(
      '''CREATE TABLE IF NOT EXISTS local_books(
      id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL COLLATE NOCASE,
      budget INTEGER, last_entry TEXT, joined INTEGER NOT NULL DEFAULT 0, storage TEXT)''',
    );
    final columns = await root.rawQuery('PRAGMA table_info(local_books)');
    if (!columns.any((c) => c['name'] == 'joined')) {
      await root.execute(
        'ALTER TABLE local_books ADD COLUMN joined INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (!columns.any((c) => c['name'] == 'storage')) {
      await root.execute('ALTER TABLE local_books ADD COLUMN storage TEXT');
    }
    await root.insert('local_books', {
      'id': 0,
      'name': '总资产',
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await read();
  }

  Future<void> read() async {
    books = await root.query('local_books', orderBy: 'id');
  }

  Future<Database> store(int id) async {
    final book = books.where((b) => b['id'] == id).firstOrNull;
    if (book == null) throw const FormatException('账本不存在');
    final path = storagePath(book);
    if (path == null) return root;
    try {
      return await _stores.putIfAbsent(id, () async {
        if (book['storage'] != null && !await databaseExists(path)) {
          throw const FormatException('找不到账本文件');
        }
        return openLedger(path);
      });
    } catch (_) {
      _stores.remove(id);
      rethrow;
    }
  }

  static String? storagePath(RowData book) {
    final id = book['id'] as int;
    final storage = book['storage'] as String?;
    if (storage == null) return id == 0 ? null : 'qingji_book_$id.db';
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(storage)) {
      throw const FormatException('账本路径异常');
    }
    return 'qingji_${storage}_$id.db';
  }

  Future<void> close() async {
    final stores = _stores.values.toList();
    _stores.clear();
    await Future.wait(stores.map((db) async => (await db).close()));
  }

  Future<int> create(String input) async {
    final name = input.trim();
    if (name.isEmpty) throw const FormatException('请输入账本名称');
    final id = await root.insert('local_books', {'name': name});
    await read();
    return id;
  }

  Future<void> update(int id, RowData fields) async {
    await root.update('local_books', fields, where: 'id=?', whereArgs: [id]);
    await read();
  }

  Future<void> refreshBooks() async {
    for (final book in books) {
      final id = book['id'] as int;
      final db = await store(id);
      await postDue(db, DateTime.now());
      final row = await db.rawQuery('SELECT max(at) latest FROM entries');
      final last = row.single['latest'];
      if (book['last_entry'] != last) {
        await update(id, {'last_entry': last});
      }
    }
  }

  Future<List<RowData>> compare(DateTime month) async {
    final rows = <RowData>[];
    for (final book in books) {
      final db = await store(book['id'] as int);
      await postDue(db, DateTime.now());
      final result = await db.rawQuery(
        '''SELECT
       coalesce(sum(CASE WHEN income=1 THEN amount ELSE 0 END),0) AS income,
       coalesce(sum(CASE WHEN income=0 THEN amount ELSE 0 END),0) AS expense
       FROM entries e LEFT JOIN entry_info i ON e.id=i.entry
       WHERE e.at>=? AND e.at<? AND coalesce(i.flow,'收支')='收支' ''',
        [
          DateTime(month.year, month.month).toIso8601String(),
          DateTime(month.year, month.month + 1).toIso8601String(),
        ],
      );
      rows.add({...book, ...result.single});
    }
    return rows;
  }
}

Future<String?> bookInput(
  BuildContext context,
  String title,
  String hint, {
  bool amount = false,
}) {
  var value = '';
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        autofocus: true,
        maxLength: amount ? 13 : 18,
        decoration: InputDecoration(hintText: hint, counterText: ''),
        keyboardType: amount
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        onChanged: (s) => value = s.trim(),
        onSubmitted: (s) => Navigator.pop(c, s.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.pop(c, value),
          child: Text(
            amount ? '保存' : '创建账本',
            style: const TextStyle(fontFamily: 'Roboto', fontSize: 14),
          ),
        ),
      ],
    ),
  );
}

class BooksPage extends StatefulWidget {
  const BooksPage({
    super.key,
    required this.shelf,
    required this.activeId,
    required this.enter,
    required this.refresh,
    required this.create,
  });
  final BookShelf shelf;
  final int activeId;
  final Future<void> Function(int id, int page) enter;
  final Future<void> Function() refresh, create;
  @override
  State<BooksPage> createState() => _BooksPageState();
}

class _BooksPageState extends State<BooksPage> {
  String query = '';
  int index = 0;
  Future<void> menu(RowData book) async {
    final joined = book['joined'] == 1;
    final action = await choose(context, book['name'] as String, {
      0: '查看账本',
      1: '账本流水',
      2: '账户管理',
      3: joined ? '标为「我创建」' : '标为「我参与」',
    });
    if (action == null || !mounted) return;
    final id = book['id'] as int;
    if (action != 3) {
      await widget.enter(id, action);
      return;
    }
    try {
      await widget.shelf.update(id, {'joined': joined ? 0 : 1});
      if (mounted) setState(() {});
    } on DatabaseException {
      if (mounted) message(context, '账本归类失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final books = widget.shelf.books.where(
      (b) => switch (index) {
        1 => b['joined'] != 1,
        2 => b['joined'] == 1,
        _ => true,
      },
    );
    final items = books.where(
      (b) => (b['name'] as String).toLowerCase().contains(query),
    );
    final emptyText = books.isNotEmpty
        ? '没有匹配的账本'
        : index == 2
        ? '暂未参与其他账本'
        : '暂无我创建的账本';
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: (s) =>
                    setState(() => query = s.trim().toLowerCase()),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: paper,
                  hintText: '搜索我的账本',
                  hintStyle: const TextStyle(fontSize: 14, color: muted),
                  prefixIcon: const Icon(Icons.search, size: 21, color: muted),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: '账本消息',
              onPressed: () =>
                  message(context, '本地保存 · 共 ${widget.shelf.books.length} 个账本'),
              icon: const Icon(Icons.notifications_none_rounded),
            ),
          ],
        ),
        gap(8),
        Row(
          children: [
            Expanded(
              child: sectionTabs(
                ['全部', '我创建', '我参与'],
                index,
                (i) => setState(() => index = i),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => BookComparison(widget.shelf)),
              ),
              child: const Text('跨账本报表'),
            ),
          ],
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              try {
                await widget.shelf.refreshBooks();
                if (mounted) await widget.refresh();
              } catch (_) {
                if (context.mounted) message(context, '账本刷新失败');
              }
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                gap(18),
                Center(child: label('下拉刷新全部账本', color: muted, size: 12)),
                gap(18),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Center(
                      child: label(
                        emptyText,
                        color: LedgerColors.emptyText,
                        size: 14,
                      ),
                    ),
                  )
                else
                  for (final b in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: panel(bookRow(b)),
                    ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 22, 18, 30),
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: blue.withValues(alpha: .1),
                      foregroundColor: action,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: widget.create,
                    icon: const Icon(Icons.add_circle_outline, size: 19),
                    label: const Text(
                      '新建账本',
                      style: TextStyle(fontFamily: 'Roboto', fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget bookRow(RowData b) {
    final at = parseDate(b['last_entry']);
    final recent =
        at != null &&
        at.isAfter(DateTime.now().subtract(const Duration(days: 7)));
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 12, right: 4),
      minVerticalPadding: 10,
      onTap: () => widget.enter(b['id'] as int, 0),
      leading: Container(
        width: 42,
        height: 54,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: LinearGradient(colors: [lilac, pink]),
        ),
        child: glyph('bookopen'),
      ),
      title: Row(
        children: [
          Flexible(
            child: label(b['name'] as String, size: 17, bold: true, lines: 1),
          ),
          const SizedBox(width: 9),
          Container(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(6),
            ),
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 7),
            child: widget.shelf.books.length > 1 && b['id'] == widget.activeId
                ? label('当前账本', size: 11, color: action)
                : label('本地账本', size: 11, color: muted),
          ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: label(
          '${recent ? '近 7 天记账   ' : ''}${b['joined'] == 1 ? '我参与' : '我创建'}   |   1 人',
          color: muted,
          size: 12,
        ),
      ),
      trailing: IconButton(
        tooltip: '账本管理',
        onPressed: () => menu(b),
        icon: const Icon(Icons.more_horiz, color: muted),
      ),
    );
  }
}

class BookComparison extends StatefulWidget {
  const BookComparison(this.shelf, {super.key});
  final BookShelf shelf;
  @override
  State<BookComparison> createState() => _ComparisonState();
}

class _ComparisonState extends State<BookComparison> {
  DateTime month = DateTime.now();
  late Future<List<RowData>> rows = widget.shelf.compare(month);
  void change(int step) => setState(() {
    month = DateTime(month.year, month.month + step);
    rows = widget.shelf.compare(month);
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('跨账本报表')),
    body: SafeArea(
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => change(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              label('${month.year} 年 ${month.month} 月'),
              IconButton(
                onPressed: () => change(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          Expanded(
            child: FutureBuilder<List<RowData>>(
              future: rows,
              builder: (_, snap) {
                if (snap.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => change(0),
                      child: const Text('读取失败，重试'),
                    ),
                  );
                }
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final list = snap.requireData;
                int sum(String key) =>
                    list.fold(0, (v, r) => v + (r[key] as int));
                return ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    for (final b in [
                      {
                        'name': '全部账本',
                        'income': sum('income'),
                        'expense': sum('expense'),
                      },
                      ...list,
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: panel(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(b['name'] as String, bold: true),
                              gap(8),
                              label(
                                '结余  ¥ ${money((b['income'] as int) - (b['expense'] as int))}',
                                size: 20,
                              ),
                              gap(6),
                              label(
                                '收入 ${money(b['income'] as int)}    支出 ${money(b['expense'] as int)}',
                                size: 13,
                              ),
                            ],
                          ),
                          gradient: b['id'] == null,
                          padding: 18,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
