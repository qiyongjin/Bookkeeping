import 'photos.dart';

import 'dart:async';
import 'dart:io';

import 'payment_page.dart';
import 'payments.dart';

import 'dart:math' as math;

import 'reports.dart';
import 'books.dart';
import 'overview.dart';

import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'app_name.dart';
import 'migration.dart';
import 'ui.dart';
import 'theme.dart';
import 'management.dart';
import 'feedback_page.dart';
import 'feedback_store.dart';
import 'drawers.dart';
import 'entry.dart';
import 'templates.dart';

void main() => runApp(const Qingji());

class Qingji extends StatelessWidget {
  const Qingji({super.key, this.database});
  final Database? database;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: appName,
    debugShowCheckedModeBanner: false,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    theme: ledgerTheme(),
    builder: (_, child) => MessageHost(child: child!),
    home: Home(database: database),
  );
}

class Home extends StatefulWidget {
  const Home({super.key, this.database});
  final Database? database;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with TickerProviderStateMixin {
  Database? db;
  static const overview = 5,
      historyTab = 6,
      bookAccounts = 7,
      accountTab = 8,
      myAccounts = 9;
  int tab = 0, accountOrigin = bookAccounts;
  int? bookId, accountId;
  late final BookShelf shelf;
  late final Future<FeedbackStore> feedback;
  bool ready = false, switching = false, migrating = false;
  List<RowData> daily = [], filtered = [];
  RowData get book => shelf.activeBooks.firstWhere((r) => r['id'] == bookId);
  RowData get account => accounts.firstWhere((r) => r['id'] == accountId);
  DateTime month = DateTime.now();
  List<RowData> accounts = [], templates = [], categories = [];
  String get selected => date(month).substring(0, 7);
  Map<String, RowData> months = {};
  late final Map<String, List<RowData>?> expanded = {selected: null};
  List<String> groups = [];
  Timer? timer;
  late final AppLifecycleListener listener;
  int pendingPayments = 0;
  String? error;
  int request = 0;
  int bookRevision = 0;

  @override
  void initState() {
    super.initState();
    listener = AppLifecycleListener(onResume: refresh);
    if (Platform.isAndroid) {
      paymentChannel.setMethodCallHandler((call) async {
        if (!mounted || call.method != 'changed') return;
        paymentRevision.value++;
        await refresh();
        if (mounted &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          message(context, switch (call.arguments) {
            'posted' => '已自动记账',
            'pending' => '有一笔收支待确认',
            _ => '自动记账失败，请核对流水',
          });
        }
      });
    }
    initialize();
  }

  Future<void> initialize() async {
    try {
      final root = widget.database ?? await openLedger();
      if (!mounted) return;
      final catalog = BookShelf(root);
      await catalog.init();
      if (!mounted) return;
      final initial = catalog.firstId;
      db = initial == null ? null : await catalog.store(initial);
      if (!mounted) {
        await catalog.close();
        return;
      }
      bookId = initial;
      shelf = catalog;
      feedback = FeedbackStore.configured(root);
      setState(() {
        ready = true;
        error = null;
      });
      if (initial != null) await refresh();
      final store = await feedback;
      if (mounted) store.installation.ignore();
    } catch (_) {
      if (mounted) setState(() => error = '账本读取失败');
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) paymentChannel.setMethodCallHandler(null);
    stopMovements();
    if (ready) unawaited(shelf.close());
    listener.dispose();
    timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final store = db;
    if (store == null || migrating) return;
    final id = ++request;
    timer?.cancel();
    try {
      final active = bookId!;
      final filter = tab == accountTab ? accountId : null;
      await postDue(store, DateTime.now());
      if (Platform.isAndroid) {
        try {
          final pending = await PaymentSettings.pending(store);
          if (id == request) pendingPayments = pending;
        } catch (_) {
          // 可选的通知服务不可用时，仍允许手动记账。
        }
      }
      final openMonths = tab == historyTab
          ? expanded.keys.toList()
          : <String>[];
      final data = await Future.wait([
        balances(store),
        store.query('groups_', orderBy: 'rowid'),
        store.query('categories', orderBy: 'rowid'),
        store.query('templates', orderBy: 'due IS NULL, due, id DESC'),
        monthlyTotals(store),
        dailyTotals(store, DateTime.now()),
        store.rawQuery('SELECT max(at) latest FROM entries WHERE archived=0'),
        if (filter != null)
          transactions(
            store,
            DateTime(1),
            DateTime(9999, 12, 31),
            accountId: filter,
          ),
        for (final key in openMonths) monthEntries(store, key),
      ]);
      if (!mounted || id != request) return;
      final latest = data[6].single['latest'];
      if (book['last_entry'] != latest) {
        await shelf.update(active, {'last_entry': latest});
      }
      if (!mounted || id != request) return;
      setState(() {
        accounts = data[0];
        groups = data[1].map((e) => e['name'] as String).toList();
        categories = data[2];
        templates = data[3];
        months = {for (final row in data[4]) row['ym'] as String: row};
        daily = data[5];
        if (filter != null) filtered = data[7];
        for (final (i, key) in openMonths.indexed) {
          if (expanded.containsKey(key)) {
            expanded[key] = data[(filter == null ? 7 : 8) + i];
          }
        }
        expanded.removeWhere(
          (key, _) => key != selected && !months.containsKey(key),
        );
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

  Future<void> open(Widget screen, {VoidCallback? onChanged}) async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (!mounted) return;
    if (screen is EntryPage && ok == true && onChanged == null) {
      if (tab != accountTab) {
        tab = historyTab;
        selectMonth(screen.draft.at);
      }
    }
    await refresh();
    if (ok == true && mounted) onChanged?.call();
  }

  void entry([RowData? template]) {
    final draft = Draft(accounts, categories, template);
    if (tab == accountTab && template == null) draft.account = accountId!;
    open(EntryPage(db: db!, draft: draft));
  }

  Future<void> createBook() async {
    final name = await bookInput(context, '新建账本', '请输入账本名称');
    if (!mounted || name == null) return;
    try {
      final id = await shelf.create(name);
      if (mounted) await enterBook(id, 0);
    } on FormatException catch (e) {
      if (mounted) message(context, e.message);
    } on DatabaseException catch (e) {
      if (mounted) {
        message(context, e.isUniqueConstraintError() ? '账本名称已存在' : '新建账本失败');
      }
    }
  }

  Future<void> manageBook(int id, BookChange change, String? year) async {
    if (switching || migrating) return;
    setState(() => switching = migrating = true);
    request++;
    timer?.cancel();
    String? failure;
    try {
      if (Platform.isAndroid &&
          (change == BookChange.archive || change == BookChange.delete)) {
        await paymentChannel.invokeMethod<void>('stopBook', id);
      }
      await shelf.change(id, change, year);
      bookRevision++;
    } catch (_) {
      failure = '操作未完全成功，请检查账本';
    }
    if (!mounted) return;
    try {
      final current = shelf.activeBooks.any((b) => b['id'] == bookId)
          ? bookId
          : shelf.firstId;
      await activateBook(current);
      migrating = false;
      await refresh();
      if (!mounted) return;
      message(
        context,
        failure ??
            switch (change) {
              BookChange.archive || BookChange.archiveYear => '已归档',
              BookChange.restore || BookChange.restoreYear => '已恢复',
              BookChange.delete => '已删除账本',
            },
        success: failure == null,
      );
    } catch (_) {
      error = '账本读取失败';
    } finally {
      migrating = false;
      if (mounted) setState(() => switching = false);
    }
  }

  // 切换时清空上一账本的缓存，等新账本加载完成再开放操作。
  Future<void> activateBook(int? id) async {
    final store = id == null ? null : await shelf.store(id);
    if (!mounted) return;
    db = store;
    bookId = id;
    if (id == null) tab = 0;
    pendingPayments = 0;
    accountId = null;
    accounts = [];
    categories = [];
    templates = [];
    groups = [];
    filtered = [];
    daily = [];
    months = {};
    selectMonth(DateTime.now(), reset: true);
  }

  Future<void> enterBook(int id, int target) async {
    if (switching) return;
    if (!shelf.activeBooks.any((b) => b['id'] == id)) return;
    request++;
    setState(() => switching = true);
    try {
      await activateBook(id);
      if (!mounted) return;
      tab = [overview, historyTab, bookAccounts][target];
      await refresh();
    } catch (_) {
      if (mounted) message(context, '打开账本失败');
    } finally {
      if (mounted) setState(() => switching = false);
    }
  }

  Future<void> viewAccount(RowData row) async {
    if (switching) return;
    accountOrigin = tab;
    setState(() {
      switching = true;
      accountId = row['id'] as int;
      tab = accountTab;
    });
    await refresh();
    if (mounted) setState(() => switching = false);
  }

  void goTab(int next) {
    setState(() {
      if (next != accountTab) {
        accountId = null;
        filtered = [];
      }
      tab = next;
    });
  }

  void back() => goTab(switch (tab) {
    accountTab => accountOrigin,
    myAccounts => 4,
    bookAccounts || historyTab => overview,
    _ => 0,
  });

  Future<void> setBudget(int? value) async {
    try {
      await shelf.update(bookId!, {'budget': value});
      if (mounted) setState(() {});
    } on DatabaseException {
      if (mounted) message(context, '预算保存失败');
    }
  }

  Widget accountHistory() {
    final items = <Widget Function()>[
      () => panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label('当前余额（元）', size: 13),
            gap(6),
            FittedBox(
              child: label(
                '¥ ${money(account['balance'] as int)}',
                size: 30,
                bold: true,
              ),
            ),
            gap(10),
            label("${account['bucket']}   /   ${account['kind']}", size: 13),
          ],
        ),
        gradient: true,
        padding: 18,
      ),
      if (filtered.isEmpty)
        () => Padding(
          padding: const EdgeInsets.symmetric(vertical: 46),
          child: Center(child: label('暂无流水，点右上角 ＋ 记一笔', color: muted)),
        ),
    ];
    addDays(items, filtered, forAccount: accountId);
    return ListView.builder(
      key: ValueKey((bookId, accountId)),
      itemCount: items.length,
      itemBuilder: (_, i) => items[i](),
    );
  }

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
    if (migrating) return;
    migrating = true;
    timer?.cancel();
    request++;
    try {
      final selected = await migrate(context, shelf, bookId);
      if (!mounted || selected == null) return;
      await activateBook(selected.active);
      if (mounted) setState(() => bookRevision++);
    } finally {
      migrating = false;
      if (mounted) await refresh();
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
      selectMonth(result, reset: true);
      await refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Scaffold(
        body: Center(
          child: TextButton(
            onPressed: !ready ? initialize : refresh,
            child: Text('$error，点击重试'),
          ),
        ),
      );
    }
    if (!ready || switching || (bookId != null && accounts.isEmpty)) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final heading = switch (tab) {
      overview => book['name'] as String,
      historyTab => '账本流水',
      3 => '支出模板',
      4 => '我的',
      accountTab => account['name'] as String,
      _ => '我的账户',
    };
    final active = tab == myAccounts
        ? 4
        : tab >= overview
        ? 0
        : tab;
    return PopScope(
      canPop: tab < overview,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) back();
      },
      child: Scaffold(
        backgroundColor: bg,
        appBar: tab == 1 || tab == 0
            ? null
            : AppBar(
                centerTitle: false,
                leading: tab >= overview
                    ? IconButton(
                        tooltip: '返回',
                        icon: const Icon(Icons.arrow_back),
                        onPressed: back,
                      )
                    : null,
                titleSpacing: tab >= overview ? 0 : 22,
                title: label(
                  heading,
                  size: tab >= overview ? 19 : 24,
                  bold: true,
                  lines: 1,
                ),
                actions: [
                  if (tab == overview)
                    IconButton(
                      tooltip: '切换账本',
                      onPressed: () => goTab(0),
                      icon: glyph('bookopen'),
                    )
                  else if (tab == historyTab)
                    TextButton(
                      style: TextButton.styleFrom(backgroundColor: paper),
                      onPressed: changeMonth,
                      child: label(
                        '${month.year} 年 ${month.month} 月',
                        size: 14,
                      ),
                    )
                  else if (tab != 4 && bookId != null)
                    IconButton.outlined(
                      tooltip: tab == accountTab ? '记一笔' : '新建',
                      onPressed: () {
                        if (tab == 3) editTemplate();
                        if (tab == myAccounts || tab == bookAccounts) {
                          addAccount();
                        }
                        if (tab == accountTab) entry();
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
              0 => BooksPage(
                key: ValueKey(bookRevision),
                shelf: shelf,
                activeId: bookId,
                enter: enterBook,
                manage: manageBook,
                refresh: refresh,
                create: createBook,
              ),
              overview => Overview(
                key: ValueKey(bookId),
                days: daily,
                budget: book['budget'] as int?,
                setBudget: setBudget,
                accounts: () => goTab(bookAccounts),
                reports: () => goTab(1),
                details: () => enterBook(bookId!, 1),
              ),
              accountTab => accountHistory(),
              1 => Reports(
                db: db!,
                year: month.year,
                revision: request,
                buildDays: (rows, reload) {
                  final items = <Widget Function()>[];
                  addDays(items, rows, onChanged: reload);
                  return ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, i) => items[i](),
                  );
                },
              ),
              3 => Templates(
                rows: templates,
                edit: editTemplate,
                record: entry,
              ),
              4 => MyPage(
                payments: Platform.isAndroid && bookId != null
                    ? () => open(PaymentPage(shelf, bookId: bookId))
                    : null,
                pendingPayments: pendingPayments,
                bookName: bookId == null ? null : book['name'] as String,
                switchBook: bookId == null ? createBook : () => goTab(0),
                manage: () => goTab(myAccounts),
                categories: () async {
                  await pickItem(
                    context,
                    db!,
                    income: 0,
                    selected: null,
                    manage: true,
                  );
                  if (mounted) await refresh();
                },
                migrate: transfer,
                feedback: () async {
                  final store = await feedback;
                  if (mounted) await open(FeedbackPage(store));
                },
              ),
              myAccounts || bookAccounts => Accounts(
                view: viewAccount,
                db: db!,
                refresh: refresh,
                groups: groups,
                accounts: accounts,
                add: addAccount,
              ),
              _ => history(),
            },
          ),
        ),
        bottomNavigationBar: tab == accountTab
            ? null
            : Material(
                color: paper,
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 74,
                    child: Row(
                      children: [
                        for (final (i, name) in [
                          '账本',
                          '财报',
                          '记一笔',
                          '模板',
                          '我的',
                        ].indexed)
                          Expanded(
                            child: Semantics(
                              label: i == 2 ? name : null,
                              selected: active == i,
                              button: true,
                              child: InkWell(
                                splashFactory: NoSplash.splashFactory,
                                overlayColor: const WidgetStatePropertyAll(
                                  Colors.transparent,
                                ),
                                onTap: () {
                                  if (bookId == null && i != 0 && i != 4) {
                                    if (i == 2) {
                                      createBook();
                                    } else {
                                      goTab(0);
                                      message(context, '请先新建或恢复账本');
                                    }
                                  } else if (i == 2) {
                                    entry();
                                  } else {
                                    goTab(i);
                                  }
                                },
                                child: i == 2
                                    ? Center(
                                        child: Container(
                                          width: 50,
                                          height: 50,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: blue,
                                            borderRadius: BorderRadius.circular(
                                              18,
                                            ),
                                          ),
                                          child: glyph('plus', 28, paper),
                                        ),
                                      )
                                    : Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            height: 30,
                                            child: Center(
                                              child: i == 1
                                                  ? Icon(
                                                      Icons.bar_chart_rounded,
                                                      size: 23,
                                                      color: active == i
                                                          ? action
                                                          : muted,
                                                    )
                                                  : glyph(
                                                      switch (i) {
                                                        0 => 'bookopen',
                                                        3 => 'layers_nav',
                                                        _ => 'creditcard',
                                                      },
                                                      21,
                                                      active == i
                                                          ? action
                                                          : muted,
                                                    ),
                                            ),
                                          ),
                                          gap(3),
                                          label(
                                            name,
                                            size: 12,
                                            color: i == active ? action : muted,
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  void selectMonth(DateTime value, {bool reset = false}) {
    final previous = selected;
    month = value;
    if (reset || previous != selected) {
      stopMovements();
      expanded.clear();
    }
    expanded.putIfAbsent(selected, () => null);
  }

  Future<List<RowData>> monthEntries(Database store, String key) {
    final from = DateTime.parse('$key-01');
    return transactions(store, from, DateTime(from.year, from.month + 1));
  }

  final movements = <String, AnimationController>{};

  void stopMovements() {
    for (final controller in movements.values) {
      controller.dispose();
    }
    movements.clear();
  }

  Future<void> toggleMonth(String key) async {
    final active = movements[key];
    final opening = active == null
        ? !expanded.containsKey(key)
        : active.status == AnimationStatus.reverse;
    if (opening && active == null) {
      final id = request;
      setState(() => expanded[key] = null);
      try {
        final rows = await monthEntries(db!, key);
        if (!mounted || id != request || !expanded.containsKey(key)) return;
        expanded[key] = rows;
      } catch (_) {
        if (!mounted || id != request || !expanded.containsKey(key)) return;
        setState(() => expanded.remove(key));
        message(context, '账单读取失败，请重试');
        return;
      }
    }
    if (expanded[key] == null || MediaQuery.disableAnimationsOf(context)) {
      movements.remove(key)?.dispose();
      setState(() {
        if (!opening) expanded.remove(key);
      });
      return;
    }
    final motion = movements[key] ??= AnimationController(
      vsync: this,
      value: opening ? 0 : 1,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 250),
    );
    final done = opening ? motion.forward() : motion.reverse();
    setState(() {});
    await done;
    if (!mounted) return;
    setState(() {
      movements.remove(key)?.dispose();
      if (!opening) expanded.remove(key);
    });
  }

  Widget monthCard(String key, double progress) {
    final row = months[key];
    final income = row?['income'] as int? ?? 0;
    final expense = row?['expense'] as int? ?? 0;
    final net = '¥ ${money(income - expense)}';
    final count = '${row?['total'] ?? 0} 笔';
    final title = '${key.substring(0, 4)} 年 ${int.parse(key.substring(5))} 月';
    final loading = expanded.containsKey(key) && expanded[key] == null;
    final compact = progress < .5;
    final fade = (progress * 2 - 1).abs();

    final heading = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: label(compact ? title : '$title结余', size: 14),
              ),
              if (progress < 1)
                Align(
                  alignment: Alignment.topLeft,
                  heightFactor: 1 - progress,
                  child: Opacity(
                    opacity: compact ? fade : 0,
                    child: label(count, size: 12, color: muted),
                  ),
                ),
            ],
          ),
        ),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: Opacity(
              opacity: fade,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: label(compact ? net : count, size: compact ? 16 : 14),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (loading)
          const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          Transform.rotate(
            angle: progress * math.pi,
            child: const Icon(Icons.expand_more, size: 20, color: ink),
          ),
      ],
    );

    return Semantics(
      key: ValueKey('month-$key'),
      expanded:
          expanded.containsKey(key) &&
          movements[key]?.status != AnimationStatus.reverse,
      child: Material(
        color: paper,
        borderRadius: BorderRadius.circular(21),
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient.lerp(
              const LinearGradient(colors: [paper, paper]),
              LedgerColors.balanceGradient,
              progress,
            ),
            borderRadius: BorderRadius.circular(21),
          ),
          child: tap(
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 12 + 8 * progress,
              ),
              child: Column(
                children: [
                  heading,
                  if (progress > 0) ...[
                    Align(
                      heightFactor: progress,
                      alignment: Alignment.topLeft,
                      child: Opacity(
                        opacity: const Interval(.5, .85).transform(progress),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: FittedBox(
                            child: label(net, size: 33, bold: true),
                          ),
                        ),
                      ),
                    ),
                    Align(
                      heightFactor: progress,
                      alignment: Alignment.bottomLeft,
                      child: Opacity(
                        opacity: const Interval(.81, 1).transform(progress),
                        child: monthTotals(income, expense),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            () => toggleMonth(key),
          ),
        ),
      ),
    );
  }

  Widget monthTotals(int income, int expense) => Padding(
    padding: const EdgeInsets.only(top: 22),
    child: Row(
      children: [
        for (final (name, amount) in [('收入', income), ('支出', expense)])
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label(name, size: 13),
                gap(3),
                FittedBox(child: label(money(amount), size: 17)),
              ],
            ),
          ),
      ],
    ),
  );

  // 过渡时最多展示一屏，结束后继续由外层列表按需加载。
  Widget monthTransition(
    String key,
    AnimationController motion,
    List<Widget Function()> rows,
  ) {
    return AnimatedBuilder(
      animation: motion,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height,
          ),
          child: ListView.builder(
            primary: false,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            shrinkWrap: true,
            itemCount: rows.length,
            itemBuilder: (_, i) => rows[i](),
          ),
        ),
      ),
      builder: (_, child) {
        final t = Curves.easeInOut.transform(motion.value);
        return Column(
          children: [
            monthCard(key, t),
            ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: t,
                child: Opacity(opacity: t, child: child),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget history() {
    final items = <Widget Function()>[];
    for (final key in {selected, ...months.keys}) {
      final rows = expanded[key];
      final motion = movements[key];
      final body = <Widget Function()>[];
      if (rows != null) {
        if (rows.isEmpty) {
          body.add(
            () => Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(child: label('本月暂无账单，点 ＋ 记一笔', color: muted)),
            ),
          );
        } else {
          addDays(body, rows);
        }
      }
      if (motion == null) {
        items.add(() => monthCard(key, rows == null ? 0 : 1));
        items.addAll(body);
      } else {
        items.add(() => monthTransition(key, motion, body));
      }
      items.add(() => gap(12));
    }
    return ListView.builder(
      key: ValueKey(selected),
      itemCount: items.length,
      itemBuilder: (_, i) => items[i](),
    );
  }

  // 同一天也可能有数百笔，只构建屏幕附近的滑动行。
  void addDays(
    List<Widget Function()> items,
    List<RowData> entries, {
    VoidCallback? onChanged,
    int? forAccount,
  }) {
    final daily = <String, List<RowData>>{};
    for (final r in entries) {
      (daily[(r['at'] as String).substring(0, 10)] ??= []).add(r);
    }
    final now = DateTime.now();
    for (final MapEntry(key: day, value: rows) in daily.entries) {
      final prefix = day == date(now)
          ? '今天  '
          : day == date(DateTime(now.year, now.month, now.day - 1))
          ? '昨天  '
          : '';
      final sum = rows
          .where((e) => forAccount != null || e['flow'] == '收支')
          .fold<int>(
            0,
            (v, r) =>
                v +
                (r['amount'] as int) *
                    (r['income'] == 1 ||
                            (forAccount != null && r['target'] == forAccount)
                        ? 1
                        : -1),
          );
      items.add(
        () => section(
          prefix +
              (forAccount != null && !day.startsWith('${now.year}-')
                  ? day
                  : day.substring(5).replaceFirst('-', '.')),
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
            child: transaction(r, onChanged, forAccount),
          ),
        );
      }
      items.add(() => gap(6));
    }
  }

  Future<String?> receipt(RowData row) async {
    if (row['receipt'] == null) return null;
    final value = await receiptName(db!, row['id'] as int);
    return value == null ? null : await photoData(db!, value);
  }

  Future<void> editEntry(RowData row, VoidCallback? onChanged) async {
    final store = db!;
    try {
      final photo = await receipt(row);
      if (!mounted || switching || db != store) return;
      await open(
        EntryPage(
          db: store,
          draft: Draft.edit(accounts, categories, row),
          photo: photo,
        ),
        onChanged: onChanged,
      );
    } catch (_) {
      if (mounted) message(context, '读取账单失败');
    }
  }

  Future<void> removeEntry(
    RowData row,
    String amount,
    VoidCallback? onChanged,
  ) async {
    final name = row['child'] == '' ? row['parent'] : row['child'];
    if (!await confirm(context, '删除$name $amount？账户余额和财报将同步更新。') || !mounted) {
      return;
    }
    try {
      await deleteEntry(db!, row['id'] as int);
      await refresh();
      onChanged?.call();
      if (mounted) message(context, '已删除', success: true);
    } catch (_) {
      if (mounted) message(context, '删除失败');
    }
  }

  Widget transaction(RowData r, VoidCallback? onChanged, int? forAccount) {
    final description =
        '${r['parent']} · ${r['accountName']}${r['targetName'] == null ? '' : ' → ${r['targetName']}'}  ${clock(parseDate(r['at'])!)}';
    final incoming =
        r['income'] == 1 || (forAccount != null && r['target'] == forAccount);
    final amount =
        '${r['target'] != null && forAccount == null
            ? '↔ '
            : incoming
            ? '+'
            : '−'}${money(r['amount'] as int)}';
    return SwipeRow(
      key: ValueKey("entry-${r['id']}"),
      leading: categoryBadge(categoryKey(r)),
      title: (r['child'] == '' ? r['parent'] : r['child']) as String,
      subtitle: description,
      amount: amount,
      amountColor: incoming ? action : ink,
      edit: () => editEntry(r, onChanged),
      remove: () => removeEntry(r, amount, onChanged),
      onTap: () => editEntry(r, onChanged),
    );
  }
}
