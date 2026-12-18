import 'dart:async';
import 'dart:convert';

import 'reports.dart';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'backup.dart';
import 'ui.dart';
import 'theme.dart';
import 'management.dart';
import 'entry.dart';
import 'templates.dart';

void main() => runApp(const Qingji());

class Qingji extends StatelessWidget {
  const Qingji({super.key, this.database});
  final Database? database;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '轻记',
    debugShowCheckedModeBanner: false,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    theme: ledgerTheme(),
    home: Home(database: database),
  );
}

class Home extends StatefulWidget {
  const Home({super.key, this.database});
  final Database? database;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Database? db;
  int tab = 0;
  DateTime month = DateTime.now();
  List<RowData> entries = [], accounts = [], templates = [], categories = [];
  List<String> groups = [];
  Timer? timer;
  late final AppLifecycleListener listener;
  String? error;
  int request = 0;

  @override
  void initState() {
    super.initState();
    listener = AppLifecycleListener(onResume: refresh);
    refresh();
  }

  @override
  void dispose() {
    listener.dispose();
    timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final id = ++request;
    timer?.cancel();
    try {
      final store = db ??= widget.database ?? await openLedger();
      await postDue(store, DateTime.now());
      final data = await Future.wait([
        balances(store),
        store.query('groups_', orderBy: 'rowid'),
        store.query('categories', orderBy: 'rowid'),
        store.query('templates', orderBy: 'due IS NULL, due, id DESC'),
        transactions(
          store,
          DateTime(month.year, month.month),
          DateTime(month.year, month.month + 1),
        ),
      ]);
      if (!mounted || id != request) return;
      setState(() {
        accounts = data[0];
        groups = data[1].map((e) => e['name'] as String).toList();
        categories = data[2];
        templates = data[3];
        entries = data[4];
        error = null;
      });
      final next = templates.isEmpty ? null : parseDate(templates.first['due']);
      final now = DateTime.now();
      final midnight = DateTime(now.year, now.month, now.day + 1);
      timer = Timer(
        (next != null && next.isBefore(midnight) ? next : midnight).difference(
          now,
        ),
        refresh,
      );
    } catch (e) {
      if (mounted && id == request) setState(() => error = '账本读取失败');
    }
  }

  Future<void> open(Widget screen) async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (!mounted) return;
    if (screen is EntryPage && ok == true) {
      tab = 0;
      month = screen.draft.at;
    }
    await refresh();
  }

  void entry([RowData? template]) =>
      open(EntryPage(db: db!, draft: Draft(accounts, categories, template)));
  void editTemplate([RowData? row]) => open(
    TemplatePage(
      db: db!,
      draft: Draft(accounts, categories, row),
      existing: row,
    ),
  );
  void addAccount([String? group]) =>
      open(NewAccount(db: db!, groups: groups, group: group));

  Future<void> transfer() async {
    final action = await choose(context, '本地迁移 · 文件未加密', {
      0: '导出备份',
      1: '导入轻记备份',
    });
    if (!mounted || action == null) return;
    try {
      if (action == 0) {
        final saved = await FilePicker.saveFile(
          fileName: '轻记-${date(DateTime.now())}.json',
          mimeType: 'application/json',
          bytes: await exportBook(db!),
        );
        if (mounted && saved != null) message(context, '已导出');
        return;
      }
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (files.isEmpty || !mounted) return;
      final file = files.single;
      if ((await file.length() ?? 0) > backupLimit) {
        throw const FormatException();
      }
      final book = readBook(await file.readAsBytes());
      if (!mounted ||
          !await confirm(
            context,
            '导入 ${book['entries']!.length} 笔账单、${book['accounts']!.length} 个账户。将替换全部本地数据，请先备份。',
            action: '替换账本',
          )) {
        return;
      }
      await restoreBook(db!, book);
      if (!mounted) return;
      month = DateTime.now();
      await refresh();
      if (mounted) message(context, '已导入');
    } catch (_) {
      if (mounted) {
        message(
          context,
          action == 0 ? '导出失败，备份上限 20 MB' : '导入失败，请选择 20 MB 内的轻记备份',
        );
      }
    }
  }

  Future<void> changeMonth() async {
    final result = await showDatePicker(
      context: context,
      initialDate: month,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      helpText: '选择月份内任一天',
    );
    if (result != null && mounted) {
      month = result;
      await refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Scaffold(
        body: Center(
          child: TextButton(onPressed: refresh, child: Text('$error，点击重试')),
        ),
      );
    }
    if (accounts.isEmpty) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final heading = ['日常账本', '财报', '', '支出模板', '我的账户'][tab];
    return Scaffold(
      appBar: tab == 1
          ? null
          : AppBar(
              centerTitle: false,
              titleSpacing: 22,
              title: label(heading, size: 24, bold: true),
              actions: [
                if (tab == 0)
                  TextButton(
                    style: TextButton.styleFrom(backgroundColor: paper),
                    onPressed: changeMonth,
                    child: label('${month.year} 年 ${month.month} 月', size: 14),
                  )
                else
                  IconButton.outlined(
                    tooltip: '新建',
                    onPressed: () {
                      if (tab == 3) editTemplate();
                      if (tab == 4) addAccount();
                    },
                    style: IconButton.styleFrom(
                      backgroundColor: paper,
                      side: const BorderSide(color: blue),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: glyph('plus', 20),
                  ),
                const SizedBox(width: 20),
              ],
            ),
      body: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: switch (tab) {
            1 => Reports(db: db!, year: month.year, revision: request),
            3 => Templates(rows: templates, edit: editTemplate, record: entry),
            4 => Accounts(
              db: db!,
              refresh: refresh,
              groups: groups,
              accounts: accounts,
              add: addAccount,
              transfer: transfer,
            ),
            _ => history(),
          },
        ),
      ),
      bottomNavigationBar: Material(
        color: paper,
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 74,
            child: Row(
              children: [
                for (final (i, name) in ['明细', '财报', '记一笔', '模板', '账户'].indexed)
                  Expanded(
                    child: Semantics(
                      label: i == 2 ? name : null,
                      selected: tab == i,
                      child: tap(
                        i == 2
                            ? Center(
                                child: Container(
                                  width: 50,
                                  height: 50,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: blue,
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  child: glyph('plus', 28, paper),
                                ),
                              )
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    width: 46,
                                    height: 30,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: i == tab
                                          ? blue.withValues(alpha: .13)
                                          : null,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: i == 1
                                        ? Icon(
                                            Icons.bar_chart_rounded,
                                            size: 23,
                                            color: tab == 1 ? action : muted,
                                          )
                                        : glyph(
                                            [
                                              i == tab
                                                  ? 'bookopen_on'
                                                  : 'bookopen',
                                              'grid',
                                              'plus',
                                              i == tab
                                                  ? 'layers_on'
                                                  : 'layers_nav',
                                              'creditcard',
                                            ][i],
                                            21,
                                            i == tab ? action : muted,
                                          ),
                                  ),
                                  gap(3),
                                  label(
                                    name,
                                    size: 12,
                                    bold: i == tab,
                                    color: i == tab ? action : muted,
                                  ),
                                ],
                              ),
                        () {
                          if (i == 2) {
                            entry();
                          } else {
                            setState(() => tab = i);
                          }
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget history() {
    final daily = <String, List<RowData>>{};
    final totals = [0, 0];
    for (final r in entries) {
      if (r['flow'] == '收支') totals[r['income'] as int] += r['amount'] as int;
      (daily[(r['at'] as String).substring(0, 10)] ??= []).add(r);
    }
    final now = DateTime.now();
    // 同一天也可能有数百笔，只构建屏幕附近的滑动行。
    final items = <Widget Function()>[
      () => Column(
        children: [
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label('本月结余', size: 14),
                gap(10),
                FittedBox(
                  child: label(
                    '¥ ${money(totals[1] - totals[0])}',
                    size: 33,
                    bold: true,
                  ),
                ),
                gap(22),
                Row(
                  children: [
                    for (final j in [1, 0])
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            label(['支出', '收入'][j], size: 13),
                            gap(3),
                            FittedBox(
                              child: label(
                                money(totals[j]),
                                bold: true,
                                size: 17,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
            gradient: true,
            padding: 20,
          ),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 80),
              child: label('本月暂无账单，点 ＋ 记一笔', color: muted),
            ),
        ],
      ),
    ];
    for (final MapEntry(key: day, value: rows) in daily.entries) {
      final prefix = day == date(now)
          ? '今天  '
          : day == date(DateTime(now.year, now.month, now.day - 1))
          ? '昨天  '
          : '';
      final sum = rows
          .where((e) => e['flow'] == '收支')
          .fold<int>(
            0,
            (v, r) => v + (r['amount'] as int) * (r['income'] == 1 ? 1 : -1),
          );
      items.add(
        () => section(
          prefix + day.substring(5).replaceFirst('-', '.'),
          label('净额  ¥ ${money(sum)}', size: 13, color: action),
        ),
      );
      for (final (i, r) in rows.indexed) {
        items.add(
          () => Material(
            color: paper,
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.vertical(
              top: i == 0 ? const Radius.circular(21) : Radius.zero,
              bottom: i == rows.length - 1
                  ? const Radius.circular(21)
                  : Radius.zero,
            ),
            child: transaction(r),
          ),
        );
      }
      items.add(() => gap(6));
    }
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (_, i) => items[i](),
    );
  }

  Future<String?> receipt(RowData row) async {
    if (row['receipt'] == null) return null;
    final photos = await db!.query(
      'receipts',
      where: 'entry=?',
      whereArgs: [row['id']],
    );
    return photos.firstOrNull?['photo'] as String?;
  }

  Future<void> editEntry(RowData row) async {
    try {
      final photo = await receipt(row);
      if (!mounted) return;
      await open(
        EntryPage(
          db: db!,
          draft: Draft.edit(accounts, categories, row),
          photo: photo,
        ),
      );
    } catch (_) {
      if (mounted) message(context, '读取账单失败');
    }
  }

  Future<void> removeEntry(RowData row, String amount) async {
    final name = row['child'] == '' ? row['parent'] : row['child'];
    if (!await confirm(context, '删除$name $amount？账户余额和财报将同步更新。') || !mounted) {
      return;
    }
    try {
      await db!.delete('entries', where: 'id=?', whereArgs: [row['id']]);
      await refresh();
      if (mounted) message(context, '已删除');
    } catch (_) {
      if (mounted) message(context, '删除失败');
    }
  }

  Widget transaction(RowData r) {
    final description =
        '${r['parent']} · ${r['accountName']}${r['targetName'] == null ? '' : ' → ${r['targetName']}'}  ${clock(parseDate(r['at'])!)}';
    final amount =
        '${r['target'] != null
            ? '↔ '
            : r['income'] == 1
            ? '+'
            : '−'}${money(r['amount'] as int)}';
    return SwipeRow(
      key: ValueKey("entry-${r['id']}"),
      leading: categoryBadge(categoryKey(r)),
      title: (r['child'] == '' ? r['parent'] : r['child']) as String,
      subtitle: description,
      amount: amount,
      amountColor: r['income'] == 1 ? action : ink,
      edit: () => editEntry(r),
      remove: () => removeEntry(r, amount),
      onTap: () async {
        final photo = await receipt(r);
        if (!mounted) return;
        final remove = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(amount),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(description),
                if (r['note'] != '') Text(r['note'] as String),
                for (final item in dimensions.entries)
                  if (r[item.key] != null)
                    Text('${item.value}  ${r[item.key]}'),
                if (photo != null)
                  Image.memory(
                    base64Decode(photo),
                    errorBuilder: (_, _, _) => const Text('无法显示图片'),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: label('删除', color: LedgerColors.danger),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('关闭'),
              ),
            ],
          ),
        );
        if (remove == true && mounted) await removeEntry(r, amount);
      },
    );
  }
}
