import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'backup.dart';
import 'ledger.dart';
import 'photos.dart';
import 'schedule.dart';
import 'theme.dart';
import 'ui.dart';

enum BookChange { archive, restore, delete, archiveYear, restoreYear }

/// 旧账本仍在 qingji.db。目录只记录名称和设置，其他账本各用一个文件。
class BookShelf {
  BookShelf(this.root);
  final Database root;
  final _stores = <int, Future<Database>>{};
  List<RowData> books = [];
  Iterable<RowData> get activeBooks => books.where((b) => b['archived'] != 1);
  int? get firstId => activeBooks.firstOrNull?['id'] as int?;
  Future<void> init() async {
    final legacy = (await root.rawQuery('PRAGMA table_info(local_books)'))
        .isEmpty;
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
    if (!columns.any((c) => c['name'] == 'archived')) {
      await root.execute(
        'ALTER TABLE local_books ADD COLUMN archived INTEGER NOT NULL DEFAULT 0',
      );
    }
    // 仅接回早期单账本版本的实际数据。空目录在重启后仍为空。
    if (legacy) {
      await root.execute(
        """INSERT INTO local_books(id,name) SELECT 0,'总资产'
        WHERE EXISTS (SELECT 1 FROM entries) OR EXISTS (SELECT 1 FROM templates)
        OR EXISTS (SELECT 1 FROM account_options)
        OR EXISTS (SELECT 1 FROM accounts WHERE opening<>0 OR name NOT IN ('微信零钱','支付宝','现金'))""",
      );
    }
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

  Future<List<RowData>> years(int id, {bool archived = false}) async {
    final db = await store(id);
    return db.rawQuery(
      '''SELECT substr(at,1,4) year,count(*) total FROM entries
        WHERE archived=? GROUP BY year ORDER BY year DESC''',
      [archived ? 1 : 0],
    );
  }

  Future<List<RowData>> archives() async {
    final rows = <RowData>[];
    for (final b in books) {
      if (b['archived'] == 1) {
        rows.add(b);
      } else {
        for (final year in await years(b['id'] as int, archived: true)) {
          rows.add({...b, ...year});
        }
      }
    }
    return rows;
  }

  Future<void> change(int id, BookChange change, [String? year]) async {
    final book = books.singleWhere((b) => b['id'] == id);
    final archived = book['archived'] == 1;
    if (change == BookChange.archiveYear || change == BookChange.restoreYear) {
      if (archived || year == null || !RegExp(r'^\d{4}$').hasMatch(year)) {
        throw const FormatException('请选择有效年份');
      }
      final db = await store(id);
      final flag = change == BookChange.archiveYear ? 1 : 0;
      await db.update(
        'entries',
        {'archived': flag},
        where: 'archived=? AND substr(at,1,4)=?',
        whereArgs: [1 - flag, year],
      );
      final latest = (await db.rawQuery(
        'SELECT max(at) latest FROM entries WHERE archived=0',
      )).single;
      await update(id, {'last_entry': latest['latest']});
      return;
    }
    if (change == BookChange.restore) {
      if (!archived) return;
      // 恢复时跳过归档期间的定时任务。
      final db = await store(id);
      final now = DateTime.now();
      await db.transaction((tx) async {
        for (final row in await tx.query(
          'templates',
          where: 'due<=?',
          whereArgs: [now.toIso8601String()],
        )) {
          final next = nextTime(
            Repeat.values.byName(row['rule'] as String),
            parseDate(row['start'])!,
            now,
            parseDate(row['until']),
          );
          await tx.update(
            'templates',
            {'due': next?.toIso8601String()},
            where: 'id=?',
            whereArgs: [row['id']],
          );
        }
      });
      await update(id, {'archived': 0});
      return;
    }
    final deleting = change == BookChange.delete;
    final path = storagePath(book);
    if (deleting && path != null) {
      final pending = _stores.remove(id);
      if (pending != null) await (await pending).close();
    }
    await root.transaction((tx) async {
      if (deleting) {
        // 旧版总资产与目录、反馈共用数据库，不能删除整个文件。
        if (path == null) await clearLedger(tx);
        await tx.delete('local_books', where: 'id=?', whereArgs: [id]);
      } else {
        await tx.update(
          'local_books',
          {'archived': 1},
          where: 'id=?',
          whereArgs: [id],
        );
      }
    });
    await read();
    if (!deleting) return;
    if (path == null) {
      await cleanPhotos(root);
    } else {
      await deleteDatabase(path);
      await deletePhotoFolder(path);
    }
  }

  Future<void> refreshBooks() async {
    for (final book in activeBooks) {
      final id = book['id'] as int;
      final db = await store(id);
      await postDue(db, DateTime.now());
      final row = await db.rawQuery(
        'SELECT max(at) latest FROM entries WHERE archived=0',
      );
      final last = row.single['latest'];
      if (book['last_entry'] != last) {
        await update(id, {'last_entry': last});
      }
    }
  }

  Future<List<RowData>> compare(DateTime month) async {
    final rows = <RowData>[];
    for (final book in activeBooks) {
      final db = await store(book['id'] as int);
      await postDue(db, DateTime.now());
      final result = await db.rawQuery(
        '''SELECT
       coalesce(sum(CASE WHEN income=1 THEN amount ELSE 0 END),0) AS income,
       coalesce(sum(CASE WHEN income=0 THEN amount ELSE 0 END),0) AS expense
       FROM entries e LEFT JOIN entry_info i ON e.id=i.entry
       WHERE e.archived=0 AND e.at>=? AND e.at<? AND coalesce(i.flow,'收支')='收支' ''',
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
    required this.manage,
    required this.refresh,
    required this.create,
  });
  final BookShelf shelf;
  final int? activeId;
  final Future<void> Function(int id, int page) enter;
  final Future<void> Function(int id, BookChange change, String? year) manage;
  final Future<void> Function() refresh, create;
  @override
  State<BooksPage> createState() => _BooksPageState();
}

class _BooksPageState extends State<BooksPage> {
  String query = '';
  int index = 0;
  Future<List<RowData>>? archives;
  void select(int i) => setState(() {
    index = i;
    if (i == 3) archives = widget.shelf.archives();
  });

  Future<void> change(RowData book, BookChange operation) async {
    final name = book['name'] as String;
    final id = book['id'] as int;
    var year = book['year'] as String?;
    if (operation == BookChange.archiveYear) {
      final years = await widget.shelf.years(id);
      if (!mounted) return;
      if (years.isEmpty) {
        message(context, '暂无可归档的流水');
        return;
      }
      year = await choose(context, '选择年份', {
        for (final row in years)
          row['year'] as String: "${row['year']} 年 · ${row['total']} 笔",
      });
      if (year == null || !mounted) return;
    }
    final (action, detail) = switch (operation) {
      BookChange.archive => ('归档', '「$name」将暂停定时和自动记账，可在「已归档」中恢复。'),
      BookChange.restore => ('恢复', '恢复「$name」。归档期间的定时任务不补记，通知监听需重新开启。'),
      BookChange.archiveYear => (
        '归档',
        '「$name」$year 年现有流水将移出日常列表和财报。账户余额不变，随时可恢复。',
      ),
      BookChange.restoreYear => ('恢复', '将 $year 年归档流水放回「$name」，账户余额不变。'),
      BookChange.delete => ('删除', '永久删除「$name」及其账户、所有年份的流水、图片和模板，无法撤销。建议先备份。'),
    };
    if (await confirm(context, detail, action: action) && mounted) {
      await widget.manage(id, operation, year);
    }
  }

  Future<void> viewArchive(RowData book) async {
    try {
      final db = await widget.shelf.store(book['id'] as int);
      if (!mounted) return;
      final operation = await Navigator.push<BookChange>(
        context,
        MaterialPageRoute(builder: (_) => _ArchivePage(book, db)),
      );
      if (operation != null && mounted) await change(book, operation);
    } catch (_) {
      if (mounted) message(context, '归档读取失败');
    }
  }

  Future<void> menu(RowData book) async {
    final joined = book['joined'] == 1;
    final action = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: label(book['name'] as String, bold: true, size: 18),
            ),
            for (final (i, item) in [
              (Icons.menu_book_outlined, '查看账本'),
              (Icons.receipt_long_outlined, '账本流水'),
              (Icons.account_balance_wallet_outlined, '账户管理'),
              (Icons.people_outline, joined ? '标为「我创建」' : '标为「我参与」'),
              (Icons.calendar_month_outlined, '按年归档'),
              (Icons.archive_outlined, '归档账本'),
              (Icons.delete_outline, '删除账本'),
            ].indexed)
              ListTile(
                leading: Icon(
                  item.$1,
                  color: i == 6 ? LedgerColors.danger : muted,
                ),
                title: label(
                  item.$2,
                  color: i == 6 ? LedgerColors.danger : ink,
                ),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    final id = book['id'] as int;
    if (action < 3) {
      await widget.enter(id, action);
      return;
    }
    try {
      if (action >= 4) {
        await change(
          book,
          [
            BookChange.archiveYear,
            BookChange.archive,
            BookChange.delete,
          ][action - 4],
        );
        return;
      }
      await widget.shelf.update(id, {'joined': joined ? 0 : 1});
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) message(context, '账本操作失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final books = widget.shelf.activeBooks.where(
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
        : index == 1
        ? '暂无我创建的账本'
        : '暂无账本';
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
        sectionTabs(['全部', '我创建', '我参与', '已归档'], index, select),
        if (index == 3)
          Expanded(
            child: FutureBuilder<List<RowData>>(
              future: archives,
              builder: (_, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => select(3),
                      child: const Text('读取失败，重试'),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final list = snapshot.requireData.where(
                  (b) => "${b['name']}${b['year'] ?? ''}"
                      .toLowerCase()
                      .contains(query),
                );
                if (list.isEmpty) {
                  return Center(
                    child: label(
                      query.isEmpty ? '暂无归档' : '没有匹配的归档',
                      color: muted,
                    ),
                  );
                }
                return ListView(
                  children: [
                    gap(12),
                    for (final b in list)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: panel(
                          ListTile(
                            leading: Icon(
                              b['year'] == null
                                  ? Icons.archive_outlined
                                  : Icons.calendar_month_outlined,
                              color: action,
                            ),
                            title: label(
                              b['name'] as String,
                              bold: true,
                              lines: 1,
                            ),
                            subtitle: label(
                              b['year'] == null
                                  ? '整本归档'
                                  : "${b['year']} 年 · ${b['total']} 笔",
                              color: muted,
                              size: 13,
                            ),
                            trailing: const Icon(
                              Icons.chevron_right,
                              color: muted,
                            ),
                            onTap: () => viewArchive(b),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          )
        else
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
                  if (widget.activeId == null && index == 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 56, bottom: 8),
                      child: Center(child: glyph('bookopen', 48, action)),
                    )
                  else if (widget.activeId != null)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        label('下拉刷新全部账本', color: muted, size: 12),
                        TextButton(
                          onPressed: () => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => BookComparison(widget.shelf),
                            ),
                          ),
                          child: const Text('跨账本报表'),
                        ),
                      ],
                    ),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Center(
                        child: label(
                          widget.activeId == null &&
                                  index == 0 &&
                                  widget.shelf.books.isNotEmpty
                              ? '账本均已归档，可在「已归档」中恢复'
                              : emptyText,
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

class _ArchivePage extends StatefulWidget {
  const _ArchivePage(this.book, this.db);
  final RowData book;
  final Database db;
  @override
  State<_ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<_ArchivePage> {
  late final year = int.tryParse("${widget.book['year']}");
  late final rows = transactions(
    widget.db,
    DateTime(year ?? 1),
    DateTime(year == null ? 9999 : year! + 1),
    archived: year == null ? null : true,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text("${widget.book['name']}", overflow: TextOverflow.ellipsis),
      actions: [
        if (year == null)
          IconButton(
            tooltip: '删除账本',
            icon: const Icon(Icons.delete_outline, color: LedgerColors.danger),
            onPressed: () => Navigator.pop(context, BookChange.delete),
          ),
      ],
    ),
    body: FutureBuilder<List<RowData>>(
      future: rows,
      builder: (_, snap) {
        if (snap.hasError) return Center(child: label('流水读取失败'));
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final list = snap.requireData;
        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          itemCount: list.length + 1,
          itemBuilder: (_, i) {
            if (i == 0) {
              return section(
                "${year == null ? '整本归档' : '$year 年归档'} · ${list.length} 笔",
                label('只读', color: muted, size: 13),
              );
            }
            final row = list[i - 1];
            final sign = row['target'] != null
                ? '↔ '
                : row['income'] == 1
                ? '+'
                : '−';
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: categoryBadge(categoryKey(row)),
              title: label(
                (row['child'] == '' ? row['parent'] : row['child']) as String,
                lines: 1,
              ),
              subtitle: label(
                "${date(parseDate(row['at'])!)} · ${row['accountName']}${row['targetName'] == null ? '' : ' → ${row['targetName']}'}",
                size: 12,
                color: muted,
              ),
              trailing: label('$sign${money(row['amount'] as int)}'),
            );
          },
        );
      },
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: button(
          year == null ? '恢复账本' : '恢复 $year 年流水',
          () => Navigator.pop(
            context,
            year == null ? BookChange.restore : BookChange.restoreYear,
          ),
        ),
      ),
    ),
  );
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
