import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'books.dart';
import 'entry.dart';
import 'ledger.dart';
import 'payments.dart';
import 'ui.dart';

class PaymentPage extends StatefulWidget {
  const PaymentPage(this.shelf, {super.key});
  final BookShelf shelf;

  @override
  State<PaymentPage> createState() => _PaymentPageState();
}

class _PaymentPageState extends State<PaymentPage> {
  PaymentSettings? settings;
  late final AppLifecycleListener listener;
  bool access = false, failed = false, busy = false;
  int pending = 0;
  List<RowData> accounts = [];
  Map<String, int?> links = {};
  String? error;
  int revision = 0;

  @override
  void initState() {
    super.initState();
    listener = AppLifecycleListener(onResume: reload);
    paymentRevision.addListener(reload);
    reload();
  }

  @override
  void dispose() {
    paymentRevision.removeListener(reload);
    listener.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    final request = ++revision;
    try {
      final s = PaymentSettings(widget.shelf);
      await s.load();
      final db = await s.store;
      final granted =
          await paymentChannel.invokeMethod<bool>('access') ?? false;
      final problem = await paymentChannel.invokeMethod<bool>('error') ?? false;
      final rows = await balances(db);
      final bindings = await PaymentSettings.initialized(db)
          ? await db.query('payment_sources')
          : <RowData>[];
      final count = await PaymentSettings.pending(db);
      if (!mounted || request != revision) return;
      setState(() {
        settings = s;
        access = granted;
        failed = problem;
        accounts = rows.where((r) => r['hidden'] != 1).toList();
        links = {
          for (final r in bindings)
            r['package'] as String: r['account'] as int?,
        };
        pending = count;
        error = null;
      });
    } catch (_) {
      if (mounted && request == revision) setState(() => error = '设置读取失败，点此重试');
    }
  }

  Future<void> update(Future<void> Function(PaymentSettings) change) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final s = settings!;
      await change(s);
      await s.save();
    } catch (_) {
      if (mounted) message(context, '设置保存失败');
    } finally {
      if (mounted) await reload();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> permission() async {
    if (!access &&
        !await confirm(
          context,
          '系统授权范围包含其他应用的通知。小七记仅在本机识别勾选来源的收支，保存金额、时间和商户等账单信息，不保存通知原文，不上传。可随时关闭。',
          action: '前往授权',
        )) {
      return;
    }
    try {
      await paymentChannel.invokeMethod<void>('open');
    } catch (_) {
      if (mounted) message(context, '请在系统设置中搜索「通知使用权」');
    }
  }

  Future<void> selectAccount(String pkg) async {
    final id = await choose(context, '${paymentApps[pkg]}默认账户', {
      for (final a in accounts) a['id'] as int: '${a['name']} · ${a['bucket']}',
    });
    if (id == null || !mounted) return;
    await update((s) async {
      await s.bind(pkg, id);
      s.sources.add(pkg);
    });
  }

  Widget source(String pkg) {
    final s = settings!;
    final checked = s.sources.contains(pkg);
    final account = accounts.where((a) => a['id'] == links[pkg]).firstOrNull;
    return ListTile(
      leading: Icon(Icons.account_balance_wallet_outlined, color: action),
      title: label(paymentApps[pkg]!),
      subtitle: label(
        checked ? '默认账户 · ${account?['name'] ?? '请重新选择'} ›' : '未监听',
        size: 13,
        color: checked ? action : muted,
      ),
      onTap: () => selectAccount(pkg),
      trailing: Switch(
        value: checked,
        onChanged: (on) {
          if (on) {
            selectAccount(pkg);
          } else {
            update((s) async {
              s.sources.remove(pkg);
              if (s.sources.isEmpty) s.enabled = false;
            });
          }
        },
      ),
    );
  }

  Future<void> selectBook() async {
    final id = await choose(context, '默认账本', {
      for (final b in widget.shelf.books) b['id'] as int: b['name'] as String,
    });
    if (!mounted || id == null || id == settings!.bookId) return;
    await update((s) async {
      s.bookId = id;
      s.sources.clear();
      s.enabled = false;
    });
    if (mounted) message(context, '请为新账本选择监听应用和账户');
  }

  Future<void> history(bool review) async {
    final s = settings!;
    final db = await s.store;
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => PaymentHistory(db, s.name, review)),
    );
    if (mounted) await reload();
  }

  Widget row(String title, String value, VoidCallback tap) => ListTile(
    title: label(title),
    trailing: const Icon(Icons.chevron_right, color: muted),
    subtitle: value.isEmpty ? null : label(value, color: action, size: 13),
    onTap: tap,
  );

  Widget toggle(String title, bool value, ValueChanged<bool> change) =>
      SwitchListTile(title: label(title), value: value, onChanged: change);

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return Scaffold(
      appBar: AppBar(title: const Text('自动记账')),
      body: error != null
          ? Center(
              child: TextButton(onPressed: reload, child: Text(error!)),
            )
          : s == null
          ? const Center(child: CircularProgressIndicator())
          : AbsorbPointer(
              absorbing: busy,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                children: [
                  panel(
                    Column(
                      children: [
                        toggle('自动记账', s.enabled, (v) async {
                          if (v && !access) {
                            await permission();
                            return;
                          }
                          if (v && s.sources.isEmpty) {
                            message(context, '请先选择监听应用和账户');
                            return;
                          }
                          await update((s) async {
                            s.enabled = v;
                          });
                        }),
                        row(
                          '通知使用权',
                          access ? '已授权 · 可在系统设置中关闭' : '未授权 · 点击前往设置',
                          permission,
                        ),
                      ],
                    ),
                  ),
                  gap(10),
                  label(
                    '只在本机识别所选应用的交易通知。不保存原文，不上传。没有金额的通知无法记账。',
                    size: 13,
                    color: muted,
                  ),
                  if (failed)
                    TextButton(
                      onPressed: () => update((s) async {}),
                      child: const Text('有通知未能保存，请核对流水。点此清除提示'),
                    ),
                  section('识别记录'),
                  panel(
                    Column(
                      children: [
                        row(
                          '待确认账单',
                          '${s.name} · $pending 笔',
                          () => history(true),
                        ),
                        row('处理记录', '已入账与已忽略', () => history(false)),
                      ],
                    ),
                  ),
                  section('监听应用'),
                  panel(
                    Column(
                      children: [
                        row('默认账本', s.name, selectBook),
                        for (final pkg in paymentApps.keys) source(pkg),
                      ],
                    ),
                  ),
                  section('记账方式'),
                  panel(
                    Column(
                      children: [
                        toggle('直接入账', s.automatic, (v) async {
                          if (v &&
                              !await confirm(
                                context,
                                '明确的收支将记入绑定账户。应用通知可能误判，请定期核对。疑似重复、账户或分类不明时仍需确认。',
                                action: '直接入账',
                              )) {
                            return;
                          }
                          if (mounted) {
                            await update((s) async {
                              s.automatic = v;
                            });
                          }
                        }),
                        toggle(
                          '识别支出',
                          s.expense,
                          (v) => update((s) async {
                            s.expense = v;
                            if (!v) s.income = true;
                          }),
                        ),
                        toggle(
                          '识别收入',
                          s.income,
                          (v) => update((s) async {
                            s.income = v;
                            if (!v) s.expense = true;
                          }),
                        ),
                      ],
                    ),
                  ),
                  gap(10),
                  label(
                    s.automatic
                        ? '优先匹配商户分类，普通收款归入「其他」。请核对实际扣款账户。'
                        : '识别后先加入待确认账单。确认前不影响余额和财报。',
                    size: 13,
                    color: muted,
                  ),
                ],
              ),
            ),
    );
  }
}

class PaymentHistory extends StatefulWidget {
  const PaymentHistory(this.db, this.book, this.review, {super.key});
  final Database db;
  final String book;
  final bool review;
  @override
  State<PaymentHistory> createState() => _PaymentHistoryState();
}

class _PaymentHistoryState extends State<PaymentHistory> {
  List<RowData>? rows;
  Database get db => widget.db;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    paymentRevision.addListener(reload);
    reload();
  }

  @override
  void dispose() {
    paymentRevision.removeListener(reload);
    super.dispose();
  }

  Future<void> reload() async {
    try {
      final data = await PaymentSettings.initialized(db)
          ? await db.query(
              'payment_events',
              where: widget.review ? "status='待确认'" : "status!='待确认'",
              orderBy: 'at DESC',
            )
          : <RowData>[];
      if (mounted) {
        setState(() {
          rows = data;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> review(RowData row) async {
    try {
      final accounts = await balances(db);
      final categories = await db.query('categories');
      final draft = Draft(accounts, categories)
        ..at = parseDate(row['at'])!
        ..amount = money(row['amount'] as int).replaceAll(',', '')
        ..income = row['income'] as int
        ..parent = row['parent'] as String
        ..child = row['child'] as String
        ..note = "${row['channel']} · 通知记账";
      if (accounts.any((a) => a['id'] == row['account'] && a['hidden'] != 1)) {
        draft.account = row['account'] as int;
      } else {
        if (!mounted) return;
        final picked = await choose(context, '选择账户', {
          for (final a in accounts)
            if (a['hidden'] != 1) a['id'] as int: a['name'] as String,
        });
        if (picked == null) return;
        draft.account = picked;
      }
      if (draft.selected == null) {
        draft.parent = '';
        draft.child = '';
      }
      if (!mounted) return;
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => EntryPage(
            db: db,
            draft: draft,
            paymentId: row['id'] as String,
            merchant: row['merchant'] as String,
          ),
        ),
      );
      if (mounted) await reload();
    } catch (_) {
      if (mounted) message(context, '无法打开账单');
    }
  }

  Future<void> remove([RowData? row]) async {
    if (row == null &&
        !await confirm(context, '只清除已处理的识别记录，保留账本流水。', action: '清除')) {
      return;
    }
    try {
      if (row == null) {
        await db.delete('payment_events', where: "status!='待确认'");
      } else {
        await db.update(
          'payment_events',
          {'status': '已忽略'},
          where: "id=? AND status='待确认'",
          whereArgs: [row['id']],
        );
      }
      if (mounted) await reload();
    } catch (_) {
      if (mounted) message(context, '操作失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final reviewMode = widget.review;
    return Scaffold(
      appBar: AppBar(
        title: Text(reviewMode ? '待确认账单' : '处理记录'),
        actions: [
          if (!reviewMode && rows?.isNotEmpty == true)
            TextButton(onPressed: () => remove(), child: const Text('清除')),
        ],
      ),
      body: failed
          ? Center(
              child: TextButton(
                onPressed: reload,
                child: const Text('读取失败，点击重试'),
              ),
            )
          : rows == null
          ? const Center(child: CircularProgressIndicator())
          : rows!.isEmpty
          ? Center(
              child: label(
                '${widget.book} · 暂无${reviewMode ? '待确认账单' : '处理记录'}',
                color: muted,
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(20),
              itemCount: rows!.length,
              separatorBuilder: (_, _) => gap(12),
              itemBuilder: (_, i) {
                final row = rows![i];
                final time = parseDate(row['at'])!;
                final income = row['income'] == 1;
                return panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: label(
                              [
                                row['channel'],
                                if (row['merchant'] != '') row['merchant'],
                              ].join(' · '),
                              lines: 1,
                            ),
                          ),
                          label(
                            "${income ? '+' : '−'}¥${money(row['amount'] as int)}",
                            size: 17,
                            color: income ? action : ink,
                          ),
                        ],
                      ),
                      gap(6),
                      label(
                        "${date(time)}  ${clock(time)}  ·  ${reviewMode && row['reason'] != '' ? row['reason'] : row['status']}",
                        size: 13,
                        color: muted,
                      ),
                      if (reviewMode)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => remove(row),
                              child: const Text('忽略'),
                            ),
                            TextButton(
                              onPressed: () => review(row),
                              child: const Text('核对账单 ›'),
                            ),
                          ],
                        ),
                    ],
                  ),
                  padding: 16,
                );
              },
            ),
    );
  }
}
