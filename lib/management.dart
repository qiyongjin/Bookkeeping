import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ui.dart';
import 'ledger.dart';
import 'account_editor.dart';
export 'account_editor.dart' show NewAccount, accountBadge;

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

Future<int?> migrationSheet(BuildContext context, String bookName) =>
    showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: paper,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Row(
              children: [
                Expanded(child: label('本地迁移', size: 18, bold: true)),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('关闭'),
                ),
              ],
            ),
            label('$bookName · 备份文件未加密', size: 13, color: muted),
            gap(10),
            for (final (i, title) in ['导出备份', '导入轻记备份'].indexed)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Material(
                  color: bg,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    minTileHeight: 50,
                    title: label(title),
                    onTap: () => Navigator.pop(ctx, i),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

class MyPage extends StatelessWidget {
  const MyPage({
    super.key,
    required this.bookName,
    required this.switchBook,
    required this.manage,
    required this.migrate,
    required this.categories,
  });
  final String bookName;
  final VoidCallback switchBook, manage, migrate, categories;

  Widget item(
    String icon,
    String name,
    String detail,
    VoidCallback onTap,
    Color fill,
  ) => ListTile(
    minTileHeight: 68,
    leading: Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: glyph(icon, 20, action),
    ),
    title: label(name, size: 16),
    subtitle: label(detail, size: 12, color: muted),
    trailing: const Icon(Icons.chevron_right, color: muted, size: 20),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      tap(
        panel(
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: paper,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: glyph('bookopen', 22, action),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label('当前账本', size: 12),
                    gap(4),
                    label(bookName, size: 20, bold: true, lines: 1),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: paper,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: label('切换账本', size: 13, color: action),
              ),
            ],
          ),
          gradient: true,
          padding: 20,
        ),
        switchBook,
      ),
      section('基础功能'),
      panel(
        Column(
          children: [
            item('creditcard', '账户管理', '账户与分组', manage, bg),
            const Divider(height: 1, indent: 68, endIndent: 16),
            item(
              'layers',
              '分类管理',
              '收入与支出分类',
              categories,
              lilac.withValues(alpha: .2),
            ),
            const Divider(height: 1, indent: 68, endIndent: 16),
            item('repeat', '本地迁移', '导入或导出当前账本', migrate, blush),
          ],
        ),
      ),
    ],
  );
}

class Accounts extends StatelessWidget {
  final Database db;
  final VoidCallback refresh;
  const Accounts({
    required this.db,
    required this.refresh,
    required this.view,
    super.key,
    required this.groups,
    required this.accounts,
    required this.add,
  });
  final List<String> groups;
  final List<RowData> accounts;
  final ValueChanged<String> add;
  final ValueChanged<RowData> view;
  int sum(Iterable<RowData> list) => list
      .where((a) => a['included'] != 0)
      .fold(0, (v, r) => v + (r['balance'] as int));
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
            label('共 ${accounts.length} 个账户', size: 14),
          ],
        ),
        gradient: true,
        padding: 20,
      ),
      for (final g in groups)
        group(context, g, accounts.where((a) => a['bucket'] == g)),
      if (accounts.any((a) => a['hidden'] == 1))
        ExpansionTile(
          title: label('已隐藏的账户'),
          children: [
            for (final a in accounts)
              if (a['hidden'] == 1)
                ListTile(
                  leading: accountBadge(a),
                  title: label(a['name'] as String),
                  subtitle: label(a['bucket'] as String),
                  trailing: const Text('编辑'),
                  onTap: () => edit(context, a),
                ),
          ],
        ),
      gap(),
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
              if (rows.isNotEmpty && rows.every((a) => a['hidden'] == 1))
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: label('本组账户已隐藏', size: 13, color: muted),
                ),
              if (rows.isEmpty)
                TextButton(onPressed: () => add(g), child: const Text('添加账户')),
              for (final a in rows)
                if (a['hidden'] != 1)
                  SwipeRow(
                    key: ValueKey(a['id']),
                    leading: accountBadge(a),
                    title: a['name'] as String,
                    subtitle: [
                      a['kind'],
                      if ((a['tail'] ?? '') != '') a['tail'],
                      if (a['included'] == 0) '未计入资产',
                    ].join(' · '),
                    amount: money(a['balance'] as int),
                    onTap: () => view(a),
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
