import 'dart:convert';

import 'package:image_picker/image_picker.dart';

import 'drawers.dart';

import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ui.dart';
import 'ledger.dart';
import 'templates.dart';

class Draft {
  List<RowData> accounts;
  List<RowData> categories;
  int income = 0;
  DateTime at = DateTime.now();
  late int account;
  String parent = '', child = '', amount = '', note = '';
  final RowData? original;
  Draft(List<RowData> accounts, List<RowData> categories, [RowData? template])
    : this._(accounts, categories, template, null);
  Draft.edit(List<RowData> accounts, List<RowData> categories, RowData entry)
    : this._(accounts, categories, entry, entry);
  Draft._(this.accounts, this.categories, RowData? row, this.original) {
    if (original != null) {
      at = parseDate(original!['at'])!;
      income = original!['flow'] == '收支' ? original!['income'] as int : 0;
    }
    account =
        (row?['account'] ?? accounts.firstWhere((a) => a['hidden'] != 1)['id'])
            as int;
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
  // 历史分类即使已删除，编辑其他字段也要保留原分类和图标。
  bool get originalCategory =>
      original?['flow'] == '收支' &&
      original?['income'] == income &&
      original?['parent'] == parent &&
      original?['child'] == child;
  RowData? get selected => originalCategory
      ? original
      : categories
            .where(
              (r) =>
                  r['income'] == income &&
                  r['parent'] == parent &&
                  r['child'] == child,
            )
            .firstOrNull;
  void reset() {
    if (!accounts.any((a) => a['id'] == account)) {
      account = accounts.firstWhere((a) => a['hidden'] != 1)['id'] as int;
    }
    if (originalCategory) return;
    if (!roots.any((r) => r['parent'] == parent)) {
      parent = roots.firstOrNull?['parent'] as String? ?? '';
    }
    if (selected == null) child = '';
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

  Future<void> pickCategory(
    BuildContext context,
    Database db, {
    bool manage = false,
  }) async {
    final r = await pickItem(
      context,
      db,
      income: income,
      selected: selected,
      manage: manage,
    );
    categories = await db.query('categories', orderBy: 'rowid');
    if (r != null) {
      parent = r['parent'] as String;
      child = r['child'] as String;
    }
    reset();
  }

  Future<int?> pickAccount(
    BuildContext context,
    Database db, {
    bool destination = false,
    int? target,
  }) async {
    final current = destination ? target : account;
    final r = await pickItem(
      context,
      db,
      income: null,
      selected: accounts.where((a) => a['id'] == current).firstOrNull,
    );
    accounts = await balances(db);
    final id = r?['id'] as int? ?? current;
    if (!accounts.any((a) => a['id'] == account)) {
      account = accounts.firstWhere((a) => a['hidden'] != 1)['id'] as int;
    }
    if (!accounts.any((a) => a['id'] == id)) return null;
    if (!destination && id != null) account = id;
    return id;
  }
}

class EntryPage extends StatefulWidget {
  const EntryPage({
    super.key,
    required this.db,
    required this.draft,
    this.photo,
    this.paymentId,
    this.merchant,
  });
  final String? paymentId, merchant;
  final String? photo;
  final Database db;
  final Draft draft;
  @override
  State<EntryPage> createState() => _EntryPageState();
}

class _EntryPageState extends State<EntryPage> with Saving {
  Draft get d => widget.draft;
  Future<void> pickDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: d.at,
      firstDate: DateTime(1900),
      lastDate: d.at.isAfter(now) ? d.at : now,
    );
    if (day != null && mounted) {
      setState(
        () => d.at = DateTime(
          day.year,
          day.month,
          day.day,
          d.at.hour,
          d.at.minute,
          d.at.second,
          d.at.millisecond,
          d.at.microsecond,
        ),
      );
    }
  }

  static const kinds = ['模板', '支出', '收入', '转账', '余额', '借贷', '代付', '报销'];
  static const loans = ['借入', '借出', '还款', '收款'];
  String kind = '支出', loan = '借入';
  bool get editing => d.original != null;
  bool get adjusting => editing && kind == '余额';
  bool increase = true;
  @override
  void initState() {
    super.initState();
    final row = d.original;
    if (row == null) {
      if (d.income == 1) kind = '收入';
      if (widget.merchant?.isNotEmpty == true) {
        tags['merchants'] = widget.merchant!;
      }
      return;
    }
    final flow = row['flow'] as String;
    if (loans.contains(flow)) {
      kind = '借贷';
      loan = flow;
    } else if (flow == '收支') {
      kind = d.income == 1 ? '收入' : '支出';
    } else {
      kind = flow;
    }
    if (flow == '余额') increase = row['income'] == 1;
    target = row['target'] as int?;
    photo = widget.photo;
    for (final k in dimensions.keys) {
      final name = row[k] as String?;
      if (name != null) tags[k] = name;
    }
  }

  final tags = <String, String>{};
  int? target;
  String? photo;
  late final amount = TextEditingController(text: d.amount);
  late final note = TextEditingController(text: d.note);
  bool get ordinary => kind == '支出' || kind == '收入';
  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> change(String next) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (next == '模板') {
      final rows = await widget.db.query('templates', orderBy: 'id DESC');
      if (!mounted) return;
      if (rows.isEmpty) {
        message(context, '暂无模板，可先保存支出模板');
        return;
      }
      final r = await choose(context, '选择模板', {
        for (final r in rows)
          r: '${r['title']}  ¥ ${money(r['amount'] as int)}',
      });
      if (!mounted || r == null) return;
      final t = Draft(d.accounts, d.categories, r);
      d.account = t.account;
      d.parent = t.parent;
      d.child = t.child;
      d.amount = amount.text = t.amount;
      d.note = note.text = t.note;
      next = '支出';
    }
    setState(() {
      kind = next;
      if (kind != '转账') target = null;
      d.income = kind == '收入' ? 1 : 0;
      d.reset();
      if (kind == '余额' && !editing) d.at = DateTime.now();
    });
  }

  Future<void> setTag(String table) async {
    final rows = await widget.db.query(table, orderBy: 'rowid DESC');
    if (!mounted) return;
    String value = tags[table] ?? '';
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 12,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                label(dimensions[table]!, size: 18, bold: true),
                gap(),
                TextFormField(
                  initialValue: value,
                  maxLength: 40,
                  autofocus: true,
                  onChanged: (s) => value = s.trim(),
                  onFieldSubmitted: (s) => Navigator.pop(ctx, s.trim()),
                  decoration: InputDecoration(
                    hintText: '请输入${dimensions[table]}名称',
                  ),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final r in rows)
                      ActionChip(
                        label: Text(r['name'] as String),
                        onPressed: () => Navigator.pop(ctx, r['name']),
                      ),
                  ],
                ),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, ''),
                      child: const Text('清除'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, value),
                      child: const Text('确定'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(() {
        if (selected.isEmpty) {
          tags.remove(table);
        } else {
          tags[table] = selected;
        }
      });
    }
  }

  Future<void> attach() async {
    final source = await choose(context, '票据照片', {
      0: '拍照',
      1: '从相册选择',
      if (photo != null) 2: '移除照片',
    });
    if (source == null || !mounted) return;
    if (source == 2) {
      setState(() => photo = null);
      return;
    }
    try {
      final image = await ImagePicker().pickImage(
        source: source == 0 ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 76,
        requestFullMetadata: false,
      );
      if (image != null && mounted) {
        final bytes = await image.readAsBytes();
        if (!mounted) return;
        if (bytes.length > 1000000) return message(context, '请使用 1 MB 以内的票据照片');
        setState(() => photo = base64Encode(bytes));
      }
    } catch (_) {
      if (mounted) message(context, '无法读取照片，请检查权限');
    }
  }

  Future<void> category({bool manage = false}) async {
    await d.pickCategory(context, widget.db, manage: manage);
    if (mounted) setState(() {});
  }

  Future<void> account([bool destination = false]) async {
    final id = await d.pickAccount(
      context,
      widget.db,
      destination: destination,
      target: target,
    );
    if (!mounted) return;
    setState(() {
      if (destination && id != d.account) target = id;
      if (target == d.account || !d.accounts.any((a) => a['id'] == target)) {
        target = null;
      }
    });
    if (destination && id == d.account) message(context, '请选择不同的转入账户');
  }

  Future<void> template() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TemplatePage(
          db: widget.db,
          draft: Draft(d.accounts, d.categories)
            ..parent = d.parent
            ..child = d.child
            ..account = d.account
            ..amount = d.amount
            ..note = d.note,
        ),
      ),
    );
    if (!mounted) return;
    d.categories = await widget.db.query('categories', orderBy: 'rowid');
    d.accounts = await balances(widget.db);
    if (mounted) {
      setState(d.reset);
      if (result == true) message(context, '模板已保存，账单尚未入账', success: true);
    }
  }

  void submit(bool again) {
    final value = cents(amount.text);
    if (value == null || value == 0 && (kind != '余额' || editing)) {
      message(
        context,
        amount.text.trim().isEmpty
            ? '请输入金额'
            : kind == '余额'
            ? '请输入有效余额'
            : '金额须大于零，最多两位小数',
      );
      return;
    }
    if (ordinary && d.selected == null) return message(context, '请选择分类');
    if (kind == '转账' && target == null) return message(context, '请选择转入账户');
    final flow = ordinary
        ? '收支'
        : kind == '借贷'
        ? loan
        : kind;
    final incoming = ordinary
        ? d.income == 1
        : adjusting
        ? increase
        : ['借入', '收款', '报销'].contains(flow);
    if (!editing && widget.paymentId == null) {
      final time = DateTime.now();
      d.at = kind == '余额'
          ? time
          : DateTime(
              d.at.year,
              d.at.month,
              d.at.day,
              time.hour,
              time.minute,
              time.second,
              time.millisecond,
              time.microsecond,
            );
    }
    final fields = <String, Object?>{
      if (editing && d.original?['at'] != d.at.toIso8601String())
        'source': null,
      'amount': value,
      'account': d.account,
      'at': d.at.toIso8601String(),
      'income': incoming ? 1 : 0,
      'parent': ordinary ? d.parent : flow,
      'child': ordinary ? d.child : '',
      'icon': ordinary ? d.selected!['icon'] : 'creditcard',
      'note': note.text.trim(),
    };
    save(
      () => recordEntry(
        widget.db,
        fields,
        entryId: d.original?['id'] as int?,
        paymentId: widget.paymentId,
        flow: flow,
        target: kind == '转账' ? target : null,
        tags: Map.of(tags),
        photo: photo,
      ),
      success: editing ? '已修改' : '已保存$kind',
      again: again
          ? () {
              amount.clear();
              note.clear();
              setState(() {
                d.amount = '';
                d.note = '';
                tags.clear();
                photo = null;
              });
            }
          : null,
    );
  }

  Widget transferAccount(String title, String? name, VoidCallback select) =>
      Expanded(
        child: tap(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
            child: Column(
              children: [
                label(title, size: 13, color: muted),
                gap(5),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: label(
                        name ?? '选择账户',
                        lines: 1,
                        bold: true,
                        color: name == null ? action : ink,
                      ),
                    ),
                    const SizedBox(width: 4),
                    glyph('chevrondown', 15, muted),
                  ],
                ),
              ],
            ),
          ),
          select,
        ),
      );

  Widget detail(
    IconData icon,
    String title,
    String value,
    VoidCallback onTap,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 15),
    leading: title == '分类' && d.selected != null
        ? categoryBadge(categoryKey(d.selected!), size: 20, plain: true)
        : Icon(icon, size: 19, color: muted),
    minLeadingWidth: 20,
    horizontalTitleGap: 10,
    title: Row(
      children: [
        SizedBox(width: 60, child: label(title, color: muted, size: 14)),
        Expanded(child: label(value, lines: 1)),
      ],
    ),
    trailing: glyph('next', 16, muted),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final dest = d.accounts.where((a) => a['id'] == target).firstOrNull;
    final title = adjusting
        ? '调整金额'
        : kind == '余额'
        ? '实际余额'
        : '$kind金额';
    return page(
      context,
      '记一笔',
      [
        sectionTabs(kinds, kinds.indexOf(kind), (i) => change(kinds[i])),
        gap(10),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              label('$title（元）', size: 13, color: muted),
              gap(6),
              Row(
                children: [
                  label('¥ ', size: 28, bold: true),
                  Expanded(
                    child: TextField(
                      key: const Key('amount'),
                      controller: amount,
                      maxLength: 13,
                      onChanged: (s) => d.amount = s,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textInputAction: TextInputAction.done,
                      style: const TextStyle(
                        color: ink,
                        fontSize: 29,
                        fontWeight: FontWeight.bold,
                      ),
                      decoration: const InputDecoration(
                        hintText: '请输入金额',
                        hintStyle: TextStyle(
                          fontSize: 21,
                          color: muted,
                          fontWeight: FontWeight.normal,
                        ),
                        counterText: '',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '票据照片',
                    onPressed: attach,
                    icon: photo == null
                        ? const Icon(Icons.photo_camera_outlined, color: action)
                        : Image.memory(
                            base64Decode(photo!),
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.broken_image_outlined),
                            width: 38,
                            height: 38,
                            fit: BoxFit.cover,
                          ),
                  ),
                ],
              ),
            ],
          ),
          padding: 18,
          color: kind == '支出' ? blush : paper,
        ),
        gap(),
        if (adjusting) ...[
          segment(
            ['调增', '调减'],
            increase ? 0 : 1,
            (i) => setState(() => increase = i == 0),
          ),
          gap(),
        ],
        if (kind == '借贷') ...[
          segment(
            loans,
            loans.indexOf(loan),
            (i) => setState(() => loan = loans[i]),
          ),
          gap(),
        ],
        panel(
          Column(
            children: [
              if (ordinary)
                detail(
                  Icons.grid_view_outlined,
                  '分类',
                  d.selected == null ? '选择分类' : d.category,
                  category,
                ),
              if (kind == '转账') ...[
                Row(
                  children: [
                    transferAccount(
                      '转入',
                      dest?['name'] as String?,
                      () => account(true),
                    ),
                    const Icon(
                      Icons.arrow_forward_rounded,
                      color: action,
                      size: 24,
                    ),
                    transferAccount('转出', d.accountName, account),
                  ],
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
              ] else
                detail(Icons.credit_card, '账户', d.accountName, account),
              if (kind != '余额' || editing)
                detail(
                  Icons.calendar_today_outlined,
                  '日期',
                  date(d.at),
                  pickDate,
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 5,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.edit_outlined, size: 19, color: muted),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 59,
                      child: label('备注', size: 14, color: muted),
                    ),
                    Expanded(
                      child: TextField(
                        controller: note,
                        onChanged: (s) => d.note = s,
                        maxLength: 100,
                        decoration: const InputDecoration(
                          hintText: '添加备注',
                          border: InputBorder.none,
                          counterText: '',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        gap(),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final table in ['members', 'merchants', 'projects'])
              TextButton(
                onPressed: () => setTag(table),
                style: TextButton.styleFrom(backgroundColor: paper),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: label(
                        tags[table] ?? dimensions[table]!,
                        size: 13,
                        color: tags.containsKey(table) ? action : muted,
                        lines: 1,
                      ),
                    ),
                    glyph('chevrondown', 15, muted),
                  ],
                ),
              ),
          ],
        ),
        if (!ordinary) ...[
          gap(),
          label(
            kind == '余额' && !editing ? '按差额调整当前余额，不计入收支。' : '仅记录资金变动，不计入收支。',
            size: 13,
            color: muted,
          ),
        ],
      ],
      trailing: TextButton(
        onPressed: () => category(manage: true),
        child: const Text('分类管理'),
      ),
      save: widget.paymentId != null
          ? button('确认入账', saving ? null : () => submit(false))
          : editing
          ? button('保存修改', saving ? null : () => submit(false))
          : Row(
              children: [
                for (final s in ['再记一笔', if (kind == '支出') '存为模板']) ...[
                  TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: paper,
                      minimumSize: const Size(0, 52),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: saving
                        ? null
                        : s == '再记一笔'
                        ? () => submit(true)
                        : template,
                    child: Text(s, style: const TextStyle(fontSize: 13)),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: button('保存$kind', saving ? null : () => submit(false)),
                ),
              ],
            ),
    );
  }
}
