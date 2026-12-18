import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ui.dart';
import 'ledger.dart';
import 'theme.dart';

class Categories extends StatefulWidget {
  const Categories({
    super.key,
    required this.db,
    required this.rows,
    required this.income,
    required this.select,
    required this.add,
    required this.refresh,
  });
  final Database db;
  final List<RowData> rows;
  final int income;
  final ValueChanged<int> select;
  final ValueChanged<String> add;
  final VoidCallback refresh;
  @override
  State<Categories> createState() => _CategoriesState();
}

class _CategoriesState extends State<Categories> {
  String? expanded;
  Future<void> remove(String parent, [String child = '']) async {
    final name = child.isEmpty ? '$parent及其子分类' : child;
    if (!await confirm(context, '删除$name。已有账单会保留。')) return;
    try {
      final condition = 'parent=?${child.isEmpty ? "" : " AND child=?"}';
      final args = [parent, if (child.isNotEmpty) child];
      if (widget.income == 0 &&
          (await widget.db.query(
            'templates',
            where: condition,
            whereArgs: args,
            limit: 1,
          )).isNotEmpty) {
        if (mounted) message(context, '请先修改关联的模板');
        return;
      }
      await widget.db.delete(
        'categories',
        where: 'income=? AND $condition',
        whereArgs: [widget.income, ...args],
      );
      widget.refresh();
    } catch (e) {
      if (mounted) message(context, '删除失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows.where((r) => r['income'] == widget.income);
    final roots = rows.where((r) => r['child'] == '');
    return ListView(
      children: [
        segment(['支出', '收入'], widget.income, (i) {
          expanded = null;
          widget.select(i);
        }),
        section(
          '一级分类',
          TextButton(
            onPressed: () => widget.add(''),
            child: const Text('添加分类'),
          ),
        ),
        for (final r in roots)
          category(
            r,
            rows,
            expanded == null
                ? r['parent'] == roots.first['parent']
                : expanded == r['parent'],
          ),
      ],
    );
  }

  Widget category(RowData r, Iterable<RowData> rows, bool active) {
    final p = r['parent'] as String;
    final children = rows.where((v) => v['parent'] == p && v['child'] != '');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: panel(
        Column(
          children: [
            ListTile(
              leading: categoryBadge(categoryKey(r)),
              title: label(p, bold: true, lines: 1),
              subtitle: label(
                active || children.isEmpty
                    ? '${children.length} 个二级分类'
                    : children.map((e) => e['child']).join('、'),
                size: 12,
                color: muted,
                lines: 1,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (active)
                    IconButton(
                      tooltip: '删除$p',
                      onPressed: () => remove(p),
                      icon: glyph('trash', 18, muted),
                    ),
                  active ? glyph('chevrondown', 19) : glyph('next', 16),
                ],
              ),
              onTap: () => setState(() => expanded = active ? '' : p),
            ),
            if (active)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Column(
                  children: [
                    LayoutBuilder(
                      builder: (_, c) => Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          for (final child in children)
                            Container(
                              width: (c.maxWidth - 10) / 2,
                              padding: const EdgeInsets.only(left: 12),
                              decoration: BoxDecoration(
                                color: bg,
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: Row(
                                children: [
                                  categoryBadge(
                                    categoryKey(child),
                                    plain: true,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: label(
                                      child['child'] as String,
                                      lines: 1,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '删除${child['child']}',
                                    onPressed: () =>
                                        remove(p, child['child'] as String),
                                    icon: glyph('close', 15, muted),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    gap(10),
                    choice('＋  添加二级分类', true, () => widget.add(p)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class NewCategory extends StatefulWidget {
  const NewCategory({
    super.key,
    required this.db,
    required this.rows,
    required this.income,
    required this.parent,
  });
  final Database db;
  final List<RowData> rows;
  final int income;
  final String parent;
  @override
  State<NewCategory> createState() => _NewCategoryState();
}

class _NewCategoryState extends State<NewCategory> with Saving {
  late int income = widget.income;
  late String parent = widget.parent;
  String name = '';
  String? manual;
  String get icon {
    if (manual != null) return manual!;
    final root = widget.rows
        .where(
          (r) =>
              r['income'] == income &&
              r['parent'] == parent &&
              r['child'] == '',
        )
        .firstOrNull;
    return suggestCategoryIcon(
      name,
      fallback: root == null ? null : categoryKey(root),
    );
  }

  Future<void> pickParent() async {
    final options = {
      for (final r in widget.rows)
        if (r['income'] == income && r['child'] == '')
          r['parent'] as String: r['parent'] as String,
    };
    if (options.isEmpty) return message(context, '请先添加一级分类');
    final p = await choose(context, '所属分类', options);
    if (p != null && mounted) setState(() => parent = p);
  }

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    return page(
      context,
      '添加分类',
      [
        segment(
          ['支出', '收入'],
          income,
          (i) => setState(() {
            income = i;
            parent = '';
          }),
        ),
        gap(24),
        Center(child: categoryBadge(icon, size: 84)),
        gap(),
        Center(
          child: label(
            [
              if (parent.isNotEmpty) parent,
              name.isEmpty ? '新分类' : name,
            ].join(' / '),
            size: 18,
            bold: true,
          ),
        ),
        gap(26),
        panel(
          Column(
            children: [
              line('分类层级', parent.isEmpty ? '一级分类' : '二级分类', () async {
                final depth = await choose(context, '分类层级', {
                  1: '一级分类',
                  2: '二级分类',
                });
                if (!mounted) return;
                if (depth == 1) setState(() => parent = '');
                if (depth == 2) pickParent();
              }),
              if (parent.isNotEmpty) line('所属分类', parent, pickParent),
              field('分类名称', (v) => setState(() => name = v.trim())),
            ],
          ),
        ),
        section(
          '分类图标',
          TextButton(
            onPressed: manual == null
                ? null
                : () => setState(() => manual = null),
            child: manual == null
                ? label('按名称匹配', size: 13, color: muted)
                : const Text('恢复自动'),
          ),
        ),
        Wrap(
          runSpacing: 10,
          children: [
            for (final k in categoryIcons.keys)
              FractionallySizedBox(
                widthFactor: .2,
                child: Center(
                  child: Semantics(
                    label: categoryIcons[k]!.$2.split(' ').first,
                    selected: k == icon,
                    child: tap(
                      categoryBadge(k, selected: k == icon, size: 48),
                      () => setState(() => manual = k),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
      save: button(
        '保存分类',
        saving
            ? null
            : name.isEmpty
            ? () => message(context, '请输入分类名称')
            : () => save(() async {
                await widget.db.insert('categories', {
                  'income': income,
                  'parent': parent.isEmpty ? name : parent,
                  'child': parent.isEmpty ? '' : name,
                  'icon': 'ph:$icon',
                });
              }),
      ),
    );
  }
}

class Accounts extends StatelessWidget {
  final Database db;
  final VoidCallback refresh;
  const Accounts({
    required this.db,
    required this.refresh,
    this.transfer,
    super.key,
    required this.groups,
    required this.accounts,
    required this.add,
  });
  final List<String> groups;
  final List<RowData> accounts;
  final ValueChanged<String> add;
  final VoidCallback? transfer;
  int sum(Iterable<RowData> list) =>
      list.fold(0, (v, r) => v + (r['balance'] as int));
  @override
  Widget build(BuildContext context) => ListView(
    children: [
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label('总资产（元）', size: 14),
            gap(10),
            FittedBox(
              child: label('¥ ${money(sum(accounts))}', size: 33, bold: true),
            ),
            gap(24),
            label(
              '${groups.length} 个账户组  /  ${accounts.length} 个子账户',
              size: 14,
            ),
          ],
        ),
        gradient: true,
        padding: 20,
      ),
      for (final g in groups)
        group(context, g, accounts.where((a) => a['bucket'] == g)),
      gap(),
      if (transfer != null)
        TextButton(onPressed: transfer, child: const Text('本地迁移')),
    ],
  );
  Future<void> edit(BuildContext c, RowData a) async {
    final ok = await Navigator.push<bool>(
      c,
      MaterialPageRoute(
        builder: (_) => NewAccount(db: db, groups: groups, existing: a),
      ),
    );
    if (c.mounted && ok == true) refresh();
  }

  Future<void> remove(BuildContext c, RowData a) async {
    if (!await confirm(c, '删除账户“${a['name']}”？初始余额也会移除。')) return;
    try {
      await deleteAccount(db, a['id'] as int);
      if (c.mounted) refresh();
    } on FormatException catch (e) {
      if (c.mounted) message(c, e.message);
    } on DatabaseException {
      if (c.mounted) message(c, '删除失败，请重试');
    }
  }

  Widget group(BuildContext c, String g, Iterable<RowData> rows) => Column(
    children: [
      section(
        g,
        TextButton(
          onPressed: () => add(g),
          child: Text('¥ ${money(sum(rows))}   ＋'),
        ),
      ),
      ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: panel(
          Column(
            children: [
              if (rows.isEmpty)
                TextButton(onPressed: () => add(g), child: const Text('添加子账户')),
              for (final a in rows)
                _SwipeAccount(
                  key: ValueKey(a['id']),
                  row: a,
                  edit: () => edit(c, a),
                  remove: () => remove(c, a),
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

class _SwipeAccount extends StatefulWidget {
  const _SwipeAccount({
    required super.key,
    required this.row,
    required this.edit,
    required this.remove,
  });
  final RowData row;
  final VoidCallback edit, remove;
  @override
  State<_SwipeAccount> createState() => _SwipeAccountState();
}

class _SwipeAccountState extends State<_SwipeAccount>
    with SingleTickerProviderStateMixin {
  static const width = 128.0;
  late final slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  @override
  void dispose() {
    slide.dispose();
    super.dispose();
  }

  void close() => slide.reverse();
  void finish(double speed) {
    if (speed < -300 || (speed <= 300 && slide.value >= .5)) {
      slide.forward();
    } else {
      close();
    }
  }

  Widget actionButton(String title, Color color, VoidCallback run) => SizedBox(
    width: width / 2,
    child: Material(
      color: color,
      child: InkWell(
        onTap: () {
          close();
          run();
        },
        child: Center(child: label(title, color: paper, bold: true)),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final a = widget.row;
    return TapRegion(
      onTapOutside: (_) => close(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => slide.value -= d.delta.dx / width,
        onHorizontalDragCancel: close,
        onHorizontalDragEnd: (d) => finish(d.primaryVelocity ?? 0),
        child: SizedBox(
          height: 72,
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: close,
                  excludeFromSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        SizeTransition(
                          axis: Axis.horizontal,
                          sizeFactor: ReverseAnimation(slide),
                          child: Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: badge(
                              a['kind'] == '现金账户'
                                  ? 'shoppingbag'
                                  : 'creditcard',
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(a['name'] as String, bold: true, lines: 1),
                              gap(2),
                              label(
                                a['kind'] as String,
                                size: 12,
                                color: muted,
                                lines: 1,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: label(
                                money(a['balance'] as int),
                                bold: true,
                                size: 16,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SizeTransition(
                axis: Axis.horizontal,
                alignment: Alignment.centerLeft,
                sizeFactor: slide,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    actionButton('编辑', action, widget.edit),
                    actionButton('删除', LedgerColors.danger, widget.remove),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NewAccount extends StatefulWidget {
  const NewAccount({
    super.key,
    required this.db,
    required this.groups,
    this.group,
    this.existing,
  });
  final Database db;
  final List<String> groups;
  final String? group;
  final RowData? existing;
  @override
  State<NewAccount> createState() => _NewAccountState();
}

class _NewAccountState extends State<NewAccount> with Saving {
  int type = 0;
  bool get editing => widget.existing != null;
  late String group =
      widget.existing?['bucket'] as String? ??
      widget.group ??
      widget.groups.first;
  late String name = widget.existing?['name'] as String? ?? '';
  late String kind = widget.existing?['kind'] as String? ?? '电子钱包';
  late String opening = !editing || widget.existing!['opening'] == 0
      ? ''
      : money(widget.existing!['opening'] as int).replaceAll(',', '');
  @override
  Widget build(BuildContext c) => page(
    c,
    editing ? '编辑账户' : '添加账户',
    [
      if (!editing) ...[
        segment(
          ['子账户', '账户组'],
          type,
          (i) => setState(() {
            if (i != type) {
              name = '';
              opening = '';
              type = i;
            }
          }),
        ),
        gap(28),
      ],
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: label(
                    name.isEmpty ? (type == 0 ? '新账户' : '新账户组') : name,
                    size: 18,
                    bold: true,
                    lines: 1,
                  ),
                ),
                glyph('creditcard', 32),
              ],
            ),
            if (type == 0) ...[
              gap(20),
              label('初始余额', size: 13),
              FittedBox(
                child: label(
                  opening.isEmpty && !editing
                      ? '请输入初始余额'
                      : '¥ ${money(cents(opening) ?? 0)}',
                  size: 26,
                  bold: true,
                ),
              ),
            ],
          ],
        ),
        gradient: true,
        padding: 20,
      ),
      gap(22),
      panel(
        Column(
          children: [
            field(
              type == 0 ? '账户名称' : '账户组名称',
              (v) => setState(() => name = v.trim()),
              initial: name,
            ),
            if (type == 0) ...[
              line('所属账户组', group, () async {
                final g = await choose(c, '所属账户组', {
                  for (final g in widget.groups) g: g,
                });
                if (g != null && mounted) setState(() => group = g);
              }),
              line('账户类型', kind, () async {
                final k = await choose(c, '账户类型', {
                  for (final k in ['电子钱包', '储蓄卡', '现金账户', '其他']) k: k,
                });
                if (k != null && mounted) setState(() => kind = k);
              }),
              field(
                '初始余额',
                (v) => setState(() => opening = v),
                initial: opening,
                number: true,
              ),
            ],
          ],
        ),
      ),
      gap(),
      if (type == 0) label('初始余额计入总资产，不计入当月收入。', size: 13, color: muted),
    ],
    save: button(
      editing
          ? '保存修改'
          : type == 0
          ? '保存账户'
          : '保存账户组',
      saving
          ? null
          : name.isEmpty
          ? () => message(context, '请输入名称')
          : () {
              if (type == 0 && opening.isNotEmpty && cents(opening) == null) {
                return message(c, '金额最多两位小数');
              }
              save(() async {
                if (type == 1) {
                  await widget.db.insert('groups_', {'name': name});
                } else {
                  final values = {
                    'name': name,
                    'kind': kind,
                    'bucket': group,
                    'opening': cents(opening) ?? 0,
                  };
                  if (editing) {
                    final count = await widget.db.update(
                      'accounts',
                      values,
                      where: 'id=?',
                      whereArgs: [widget.existing!['id']],
                    );
                    if (count == 0) throw const FormatException('账户不存在');
                  } else {
                    await widget.db.insert('accounts', values);
                  }
                }
              });
            },
    ),
  );
}
