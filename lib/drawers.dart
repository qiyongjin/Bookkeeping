import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'management.dart';
import 'ui.dart';
import 'theme.dart';

Future<RowData?> pickItem(
  BuildContext context,
  Database db, {
  required int? income,
  required RowData? selected,
  bool manage = false,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  return showModalBottomSheet<RowData>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: paper,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 260),
      reverseDuration: Duration(milliseconds: 200),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: FractionallySizedBox(
        heightFactor: .8,
        child: _Picker(
          db: db,
          income: income,
          selected: selected,
          manage: manage,
        ),
      ),
    ),
  );
}

class _Picker extends StatefulWidget {
  const _Picker({
    required this.db,
    required this.income,
    required this.selected,
    required this.manage,
  });
  final Database db;
  final int? income;
  final RowData? selected;
  final bool manage;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  Database get db => widget.db;
  bool get cat => widget.income != null;
  String get noun => cat ? '分类' : '账户';
  late bool managing = widget.manage;
  late int income = widget.income ?? 0;
  String search = '';
  final searchCtrl = TextEditingController();
  List<RowData> rows = [], recent = [];
  List<String> groups = [];
  String? error;
  bool ready = false;
  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    searchCtrl.dispose();
    super.dispose();
  }

  bool same(RowData r, RowData? other) =>
      other != null &&
      (cat
          ? r['income'] == other['income'] &&
                r['parent'] == other['parent'] &&
                r['child'] == other['child']
          : r['id'] == other['id']);
  Future<void> reload({bool selectNew = false}) async {
    try {
      final data = cat
          ? await db.query('categories', orderBy: 'rowid')
          : await balances(db);
      final all = cat
          ? <String>[]
          : (await db.query(
              'groups_',
              orderBy: 'rowid',
            )).map((r) => r['name'] as String).toList();
      final used = await db.rawQuery(
        cat
            ? 'SELECT parent,child,income FROM entries WHERE archived=0 AND income=? GROUP BY parent,child ORDER BY max(id) DESC LIMIT 10'
            : 'SELECT account id FROM entries WHERE archived=0 GROUP BY account ORDER BY max(id) DESC LIMIT 5',
        cat ? [widget.income] : null,
      );
      if (!mounted) return;
      final newRow = selectNew
          ? data.where((r) => !rows.any((a) => same(a, r))).firstOrNull
          : null;
      if (newRow != null &&
          newRow['hidden'] != 1 &&
          !managing &&
          (!cat || newRow['income'] == widget.income)) {
        Navigator.pop(context, newRow);
        return;
      }
      setState(() {
        rows = data;
        groups = all;
        ready = true;
        error = null;
        recent = [
          for (final u in used)
            ...data.where((r) => same(r, u) && r['hidden'] != 1),
        ];
      });
    } catch (_) {
      if (mounted) setState(() => error = '加载失败，点击重试');
    }
  }

  Future<void> add([String parent = '']) async {
    final done = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => cat
            ? NewCategory(db: db, rows: rows, income: income, parent: parent)
            : NewAccount(
                db: db,
                groups: groups,
                group: parent.isEmpty ? null : parent,
              ),
      ),
    );
    if (done == true && mounted) {
      searchCtrl.clear();
      search = '';
      await reload(selectNew: true);
    }
  }

  Widget optionList(List<RowData> items) {
    if (!cat) {
      return Column(
        children: [
          for (final a in items)
            ListTile(
              leading: accountBadge(a),
              title: label(a['name'] as String, lines: 1),
              subtitle: label(
                '${a['bucket']}  ·  ¥ ${money(a['balance'] as int)}',
                size: 12,
                color: muted,
                lines: 1,
              ),
              trailing: same(a, widget.selected)
                  ? const Icon(Icons.check, color: action)
                  : null,
              onTap: () => Navigator.pop(context, a),
            ),
        ],
      );
    }
    return Wrap(
      runSpacing: 6,
      children: [
        for (final r in items)
          FractionallySizedBox(
            widthFactor: MediaQuery.sizeOf(context).width < 360 ? .25 : .2,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: tap(
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: same(r, widget.selected) ? bg : paper,
                    border: Border.all(
                      color: same(r, widget.selected) ? blue : paper,
                    ),
                  ),
                  child: Column(
                    children: [
                      categoryBadge(categoryKey(r), size: 26, plain: true),
                      gap(5),
                      label(
                        (r['child'] == '' ? r['parent'] : r['child']) as String,
                        size: 12,
                        lines: 2,
                        color: same(r, widget.selected) ? action : ink,
                      ),
                    ],
                  ),
                ),
                () => Navigator.pop(context, r),
              ),
            ),
          ),
      ],
    );
  }

  Widget choices() {
    final visible = rows
        .where((r) => cat ? r['income'] == widget.income : r['hidden'] != 1)
        .where(
          (r) =>
              (cat
                      ? '${r['parent']} ${r['child']}'
                      : '${r['bucket']} ${r['name']}')
                  .toLowerCase()
                  .contains(search),
        )
        .toList();
    final key = cat ? 'parent' : 'bucket';
    final headings = visible.map((a) => a[key] as String).toSet();
    return Column(
      children: [
        TextField(
          controller: searchCtrl,
          decoration: InputDecoration(
            hintText: '搜索$noun',
            prefixIcon: const Icon(Icons.search),
            filled: true,
            fillColor: bg,
            isDense: true,
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onChanged: (s) => setState(() => search = s.trim().toLowerCase()),
        ),
        Expanded(
          child: ListView(
            key: ValueKey(search),
            children: [
              if (recent.isNotEmpty && search.isEmpty) ...[
                section('最近使用'),
                optionList(recent),
              ],
              for (final name in headings) ...[
                section(name),
                optionList(visible.where((a) => a[key] == name).toList()),
              ],
              if (visible.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(22),
                  child: label('暂无匹配$noun', color: muted),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
      child: Column(
        children: [
          Container(
            height: 4,
            width: 44,
            decoration: BoxDecoration(
              color: LedgerColors.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: label(
                  managing ? '$noun管理' : '选择$noun',
                  bold: true,
                  size: 18,
                ),
              ),
              TextButton(
                onPressed: () {
                  searchCtrl.clear();
                  setState(() {
                    managing = !managing;
                    search = '';
                    income = widget.income ?? 0;
                  });
                },
                child: Text(managing ? '返回选择' : '管理'),
              ),
              IconButton(
                tooltip: '收起',
                icon: glyph('chevrondown'),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          Expanded(
            child: error != null
                ? TextButton(onPressed: reload, child: Text(error!))
                : !ready
                ? const Center(child: CircularProgressIndicator())
                : !managing
                ? choices()
                : cat
                ? Categories(
                    db: db,
                    rows: rows,
                    income: income,
                    select: (v) => setState(() => income = v),
                    add: add,
                    refresh: reload,
                  )
                : Accounts(
                    view: (row) => Navigator.pop(context, row),
                    db: db,
                    refresh: reload,
                    groups: groups,
                    accounts: rows,
                    add: add,
                  ),
          ),
          if (ready)
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: add,
                style: TextButton.styleFrom(
                  backgroundColor: bg,
                  minimumSize: const Size(0, 46),
                ),
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: Text('添加$noun'),
              ),
            ),
        ],
      ),
    ),
  );
}
