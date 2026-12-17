import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ui.dart';
import 'ledger.dart';
import 'templates.dart';
import 'management.dart';

class Draft {
  final List<RowData> accounts;
  List<RowData> categories;
  int income = 0;
  DateTime at = DateTime.now();
  late int account;
  String parent = '', child = '', amount = '', note = '';
  Draft(this.accounts, this.categories, [RowData? row]) {
    account = (row?['account'] ?? accounts.first['id']) as int;
    if (row != null) {
      parent = row['parent'] as String;
      child = row['child'] as String;
      amount = money(row['amount'] as int).replaceAll(',', '');
      note = row['note'] as String;
    }
    reset();
  }
  List<RowData> get roots => categories
      .where((r) => r['income'] == income && r['child'] == '')
      .toList();
  List<RowData> get children => categories
      .where(
        (r) =>
            r['income'] == income && r['parent'] == parent && r['child'] != '',
      )
      .toList();
  RowData? get selected => categories
      .where(
        (r) =>
            r['income'] == income &&
            r['parent'] == parent &&
            r['child'] == child,
      )
      .firstOrNull;
  void reset() {
    if (!roots.any((r) => r['parent'] == parent)) {
      parent = roots.firstOrNull?['parent'] as String? ?? '';
    }
    if (selected == null) child = '';
  }

  void select(String p) {
    parent = p;
    child = '';
  }

  String get accountName =>
      accounts.firstWhere((a) => a['id'] == account)['name'] as String;
  String get category => [parent, if (child.isNotEmpty) child].join(' / ');
  bool get valid => (cents(amount) ?? 0) > 0 && selected != null;
  RowData get fields => {
    'amount': cents(amount),
    'account': account,
    'parent': parent,
    'child': child,
    'icon': selected!['icon'],
    'note': note.trim(),
  };
  Future<void> pickAccount(BuildContext context) async {
    account =
        await choose(context, '选择账户', {
          for (final a in accounts)
            a['id'] as int: '${a['bucket']} / ${a['name']}',
        }) ??
        account;
  }
}

class EntryPage extends StatefulWidget {
  const EntryPage({super.key, required this.db, required this.draft});
  final Database db;
  final Draft draft;
  @override
  State<EntryPage> createState() => _EntryPageState();
}

class _EntryPageState extends State<EntryPage> with Saving {
  Draft get d => widget.draft;
  void key(String key) {
    FocusScope.of(context).unfocus();
    final s = d.amount;
    if (key == '⌫') {
      if (s.isNotEmpty) setState(() => d.amount = s.substring(0, s.length - 1));
      return;
    }
    final next = s.isEmpty && key == '.'
        ? '0.'
        : s == '0' && key != '.'
        ? key
        : s + key;
    if (cents(next) != null) setState(() => d.amount = next);
  }

  Future<void> manage() async {
    var income = d.income;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (route) => StatefulBuilder(
          builder: (ctx, update) {
            Future<void> reload() async {
              d.categories = await widget.db.query(
                'categories',
                orderBy: 'rowid',
              );
              if (ctx.mounted) update(() {});
            }

            return Scaffold(
              appBar: AppBar(title: label('分类管理', size: 18, bold: true)),
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Categories(
                    db: widget.db,
                    rows: d.categories,
                    income: income,
                    select: (i) => update(() => income = i),
                    refresh: reload,
                    add: (parent) async {
                      await Navigator.push<bool>(
                        ctx,
                        MaterialPageRoute(
                          builder: (_) => NewCategory(
                            db: widget.db,
                            rows: d.categories,
                            income: income,
                            parent: parent,
                          ),
                        ),
                      );
                      await reload();
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    d.categories = await widget.db.query('categories', orderBy: 'rowid');
    if (mounted) setState(d.reset);
  }

  Future<void> pickDate() async {
    final day = await showDatePicker(
      context: context,
      initialDate: d.at,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
    );
    if (day != null && mounted) {
      setState(
        () => d.at = DateTime(
          day.year,
          day.month,
          day.day,
          d.at.hour,
          d.at.minute,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final expense = d.income == 0;
    return page(
      context,
      '记一笔',
      [
        segment(
          ['支出', '收入'],
          d.income,
          (i) => setState(() {
            d.income = i;
            d.reset();
          }),
        ),
        gap(18),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              label('金额（元）', size: 13, color: muted),
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: label(
                        '¥ ${d.amount.isEmpty ? '0.00' : d.amount}',
                        size: 32,
                        bold: true,
                      ),
                    ),
                  ),
                  if (expense)
                    TextButton(
                      onPressed: () => Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TemplatePage(
                            db: widget.db,
                            draft: Draft(
                              d.accounts,
                              d.categories,
                              d.valid ? d.fields : null,
                            ),
                          ),
                        ),
                      ),
                      child: const Text('存为模板'),
                    ),
                ],
              ),
            ],
          ),
          color: expense ? blush : paper,
          padding: 16,
        ),
        gap(18),
        if (d.roots.isEmpty)
          TextButton(onPressed: manage, child: const Text('添加分类')),
        Wrap(
          runSpacing: 10,
          children: [
            for (final r in d.roots)
              FractionallySizedBox(
                widthFactor: .2,
                child: tap(
                  Column(
                    children: [
                      badge(
                        r['icon'] as String,
                        plain: true,
                        selected: r['parent'] == d.parent,
                        size: 44,
                      ),
                      gap(6),
                      label(
                        r['parent'] as String,
                        size: 13,
                        color: r['parent'] == d.parent ? action : muted,
                        lines: 1,
                      ),
                    ],
                  ),
                  () => setState(() => d.select(r['parent'] as String)),
                ),
              ),
          ],
        ),
        gap(),
        if (d.children.isNotEmpty)
          Wrap(
            runSpacing: 6,
            children: [
              for (final r in d.children)
                FractionallySizedBox(
                  widthFactor: .25,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: choice(
                      r['child'] as String,
                      d.child == r['child'],
                      () => setState(
                        () => d.child = d.child == r['child']
                            ? ''
                            : r['child'] as String,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        gap(),
        panel(
          Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 14),
                  glyph('creditcard', 18),
                  Expanded(
                    child: TextButton(
                      onPressed: () async {
                        await d.pickAccount(context);
                        if (mounted) setState(() {});
                      },
                      child: Row(
                        children: [
                          Flexible(
                            child: label(d.accountName, size: 14, lines: 1),
                          ),
                          glyph('chevrondown', 14),
                        ],
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: pickDate,
                    child: label(date(d.at), size: 14),
                  ),
                ],
              ),
              const Divider(height: 1, indent: 14, endIndent: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextFormField(
                  initialValue: d.note,
                  onChanged: (s) => d.note = s,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    hintText: '添加备注…',
                    counterText: '',
                    border: InputBorder.none,
                  ),
                ),
              ),
            ],
          ),
        ),
        gap(10),
        for (final digits in ['123', '456', '789', '.0⌫'])
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                for (final k in digits.split(''))
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: tap(
                        Container(
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: paper,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: k == '⌫'
                              ? const Icon(
                                  Icons.backspace_outlined,
                                  semanticLabel: '退格',
                                )
                              : label(k, size: 23, bold: true),
                        ),
                        () => key(k),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
      trailing: TextButton(onPressed: manage, child: const Text('分类管理')),
      save: button(
        expense ? '保存支出' : '保存收入',
        !d.valid || saving
            ? null
            : () => save(() async {
                await widget.db.insert('entries', {
                  ...d.fields,
                  'income': d.income,
                  'at': d.at.toIso8601String(),
                });
              }),
      ),
    );
  }
}
