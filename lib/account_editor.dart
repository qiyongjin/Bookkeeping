import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'ui.dart';
import 'theme.dart';

const _types = [
  (title: '现金', hint: '钱包里的现金', icon: 'money', group: '日常资金', kind: '现金账户'),
  (
    title: '信用卡',
    hint: '信用卡、花呗、京东白条',
    icon: 'credit-card',
    group: '信用与借贷',
    kind: '信用卡',
  ),
  (
    title: '储蓄卡',
    hint: '选择银行或添加其他银行卡',
    icon: 'bank',
    group: '银行储蓄',
    kind: '储蓄卡',
  ),
  (
    title: '基金账户',
    hint: '货币基金、指数基金等',
    icon: 'chart-line-up',
    group: '投资理财',
    kind: '基金账户',
  ),
  (title: '股票账户', hint: '证券账户中的资金', icon: 'coins', group: '投资理财', kind: '股票账户'),
  (
    title: '一般投资产品',
    hint: '银行理财、定期产品',
    icon: 'piggy-bank',
    group: '投资理财',
    kind: '一般投资产品',
  ),
  (
    title: '虚拟账户',
    hint: '支付宝、微信零钱、饭卡、公交卡',
    icon: 'device-mobile',
    group: '日常资金',
    kind: '虚拟账户',
  ),
  (
    title: '负债账户',
    hint: '我欠别人的钱',
    icon: 'receipt',
    group: '信用与借贷',
    kind: '负债账户',
  ),
  (
    title: '债权账户',
    hint: '别人欠我的钱',
    icon: 'hand-coins',
    group: '信用与借贷',
    kind: '债权账户',
  ),
];
const _banks = ['招商银行', '工商银行', '建设银行', '其他银行'];
const _institutions = [
  '',
  '招商银行',
  '工商银行',
  '建设银行',
  '中国银行',
  '农业银行',
  '交通银行',
  '支付宝',
  '微信',
  '天天基金',
];
const _wallets = ['支付宝', '微信零钱', '饭卡', '公交卡'];
String _icon(String kind) =>
    _types.where((t) => t.kind == kind).firstOrNull?.icon ?? 'wallet';
Widget accountBadge(RowData a) =>
    categoryBadge(a['badge'] as String? ?? _icon(a['kind'] as String));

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

class _NewAccountState extends State<NewAccount> {
  String? expanded;

  Future<void> open(Widget form) async {
    final done = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => form),
    );
    if (done == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final old = widget.existing;
    if (old != null) {
      return _Form(widget, old['kind'] as String, old['bucket'] as String, '');
    }
    return page(
      context,
      '新建账户',
      [
        panel(
          Column(
            children: [
              for (final (index, t) in _types.indexed) ...[
                if (index > 0)
                  const Divider(height: 1, indent: 68, endIndent: 16),
                typeRow(t.title, t.hint, t.kind, widget.group ?? t.group),
              ],
            ],
          ),
        ),
        gap(),
        label('选择类型后自动分组，也可以自行调整。', size: 13, color: muted),
      ],
      trailing: TextButton(
        onPressed: () => open(_Group(widget.db)),
        child: const Text('新建分组'),
      ),
    );
  }

  Widget typeRow(String title, String hint, String kind, String group) {
    final options = switch (kind) {
      '储蓄卡' => _banks,
      '虚拟账户' => _wallets,
      _ => const <String>[],
    };
    final active = expanded == kind;
    return Column(
      children: [
        ListTile(
          minTileHeight: 70,
          horizontalTitleGap: 12,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          leading: categoryBadge(_icon(kind)),
          title: label(title, size: 16),
          subtitle: label(hint, size: 12, color: muted),
          trailing: Icon(
            options.isEmpty
                ? Icons.chevron_right
                : active
                ? Icons.expand_less
                : Icons.expand_more,
            size: 20,
            color: muted,
          ),
          onTap: () {
            if (options.isEmpty) {
              open(_Form(widget, kind, group, ''));
              return;
            }
            setState(() => expanded = active ? null : kind);
          },
        ),
        if (options.isNotEmpty)
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: active
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: Column(
                      children: [
                        for (var i = 0; i < options.length; i += 2)
                          Row(
                            children: [
                              for (final s in options.skip(i).take(2))
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        backgroundColor: bg,
                                      ),
                                      onPressed: () => open(
                                        _Form(
                                          widget,
                                          kind,
                                          group,
                                          s == '其他银行' ? '' : s,
                                        ),
                                      ),
                                      child: Text(s),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
      ],
    );
  }
}

class _Group extends StatefulWidget {
  const _Group(this.db);
  final Database db;
  @override
  State<_Group> createState() => _GroupState();
}

class _GroupState extends State<_Group> with Saving {
  String name = '';
  @override
  Widget build(BuildContext context) => page(
    context,
    '新建分组',
    [
      panel(field('分组名称', (v) => name = v.trim())),
      gap(),
      label('分组用来整理账户，例如「家庭开支」。', size: 13, color: muted),
    ],
    save: button(
      '保存分组',
      saving
          ? null
          : () => save(() async {
              if (name.isEmpty) throw const FormatException('请输入分组名称');
              await widget.db.insert('groups_', {'name': name});
            }),
    ),
  );
}

class _Form extends StatefulWidget {
  const _Form(this.source, this.kind, this.group, this.preset);
  final NewAccount source;
  final String kind, group, preset;
  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> with Saving {
  RowData get old => widget.source.existing ?? const {};
  bool get editing => widget.source.existing != null;
  String value(String key, [String fallback = '']) =>
      old[key] as String? ?? fallback;
  late String kind = widget.kind,
      group = widget.group,
      name = value('name', widget.preset),
      institution = value('institution', kind == '储蓄卡' ? widget.preset : ''),
      tail = value('tail'),
      icon = value('badge', _icon(kind)),
      currency = value('currency', 'CNY'),
      rate = currency == 'CNY' ? '' : value('rate'),
      purchase = value('purchase'),
      redemption = value('redemption'),
      memo = value('memo');
  late String custom = _institutions.contains(institution) ? '' : institution;
  late int original = (old['original'] ?? old['opening'] ?? 0) as int;
  late String opening = original == 0
      ? ''
      : money(original.abs()).replaceAll(',', '');
  late bool hidden = old['hidden'] == 1, included = old['included'] != 0;
  bool get fund => kind == '基金账户';
  bool get foreign => currency != 'CNY';
  int get limit => value('name').characters.length > 16
      ? value('name').characters.length
      : 16;

  Future<void> submit() => save(() async {
    if (name.trim().isEmpty) throw const FormatException('请输入账户名称');
    if (tail.isNotEmpty && tail.length != 4) {
      throw const FormatException('请填写完整的后四位');
    }
    final native = opening.isEmpty ? 0 : cents(opening);
    if (native == null) throw const FormatException('金额最多两位小数');
    if (fund && (!validFee(purchase) || !validFee(redemption))) {
      throw const FormatException('费率为 0 至 100，最多四位小数');
    }
    final fx = foreign ? rate : '1';
    final values = {
      'name': name.trim(),
      'kind': kind,
      'bucket': group,
      'opening': openingCents(native, kind, fx),
    };
    await widget.source.db.transaction((tx) async {
      await tx.insert('groups_', {
        'name': group,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      final int id;
      if (editing) {
        id = old['id'] as int;
        final count = await tx.update(
          'accounts',
          values,
          where: 'id=?',
          whereArgs: [id],
        );
        if (count == 0) throw const FormatException('账户不存在');
      } else {
        id = await tx.insert('accounts', values);
      }
      await tx.insert('account_options', {
        'account': id,
        'institution':
            institution == '其他' || !_institutions.contains(institution)
            ? custom
            : institution,
        'tail': tail,
        'badge': icon,
        'currency': currency,
        'rate': fx,
        'original': native,
        'purchase': fund ? purchase : '',
        'redemption': fund ? redemption : '',
        'hidden': hidden ? 1 : 0,
        'included': included ? 1 : 0,
        'memo': memo.trim(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (hidden) await ensureVisibleAccount(tx);
    });
  });

  Future<void> pickIcon() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: ListView(
            shrinkWrap: true,
            children: [
              Center(child: label('账户图标', size: 18, bold: true)),
              gap(),
              Wrap(
                runSpacing: 12,
                children: [
                  for (final t in _types)
                    FractionallySizedBox(
                      widthFactor: .33,
                      child: tap(
                        Column(
                          children: [
                            categoryBadge(t.icon, selected: t.icon == icon),
                            gap(4),
                            label(t.title, size: 12),
                          ],
                        ),
                        () => Navigator.pop(c, t.icon),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && selected != null) setState(() => icon = selected);
  }

  Widget pick(
    String title,
    String current,
    Iterable<String> options,
    ValueChanged<String> apply,
  ) => line(title, current, () async {
    final s = await choose(context, title, {for (final v in options) v: v});
    if (s != null && mounted) setState(() => apply(s));
  });
  Widget card(List<Widget> rows) => panel(
    ListTileTheme(
      data: const ListTileThemeData(minTileHeight: 48),
      child: Column(
        children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
            row,
          ],
        ],
      ),
    ),
  );
  Widget toggle(String title, bool on, ValueChanged<bool> change) =>
      SwitchListTile(
        title: label(title),
        activeTrackColor: blue,
        activeThumbColor: paper,
        inactiveTrackColor: LedgerColors.line,
        inactiveThumbColor: paper,
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        dense: true,
        value: on,
        onChanged: (v) => setState(() => change(v)),
      );

  @override
  Widget build(BuildContext context) {
    final action = saving ? null : submit;
    final title = kind == '一般投资产品' ? '投资账户' : kind;
    return page(
      context,
      editing ? '编辑账户' : '新建$title',
      [
        panel(
          Row(
            children: [
              const SizedBox(width: 14),
              categoryBadge(icon),
              Expanded(
                child: field(
                  '账户名称',
                  (v) => setState(() => name = v),
                  initial: name,
                  limit: limit,
                ),
              ),
              label(
                '${limit - name.characters.length}',
                size: 12,
                color: muted,
              ),
              const SizedBox(width: 14),
            ],
          ),
          padding: 4,
        ),
        gap(10),
        card([
          if (editing)
            pick('账户类型', kind, {kind, ..._types.map((t) => t.kind)}, (v) {
              if (icon == _icon(kind)) icon = _icon(v);
              kind = v;
            }),
          line('开户机构', institution.isEmpty ? '无' : institution, () async {
            final s = await choose(context, '开户机构', {
              for (final v in [..._institutions, '其他']) v: v.isEmpty ? '无' : v,
            });
            if (s != null && mounted) {
              setState(() {
                institution = s;
                if (s != '其他') custom = '';
              });
            }
          }),
          if (institution == '其他' || !_institutions.contains(institution))
            field('机构名称', (v) => custom = v.trim(), initial: custom),
          field(
            '账号后四位',
            (v) => tail = v,
            initial: tail,
            limit: 4,
            digits: true,
            hint: '选填',
            height: 48,
          ),
          line(
            '账户图标',
            icon == _icon(kind)
                ? '默认'
                : _types.where((t) => t.icon == icon).firstOrNull?.title ??
                      '钱包',
            pickIcon,
          ),
          field(
            isDebt(kind) ? '初始欠款' : '初始余额',
            (v) => opening = v,
            initial: opening,
            height: 48,
            number: true,
          ),
          line('币种', '${currencies[currency]}（$currency）', () async {
            final s = await choose(context, '币种', {
              for (final e in currencies.entries) e.key: '${e.value}（${e.key}）',
            });
            if (s != null && s != currency && mounted) {
              setState(() {
                currency = s;
                rate = '';
              });
            }
          }),
          if (foreign)
            KeyedSubtree(
              key: ValueKey(currency),
              child: field(
                '参考汇率',
                (v) => rate = v.trim(),
                initial: rate,
                number: true,
                hint: '请输入汇率',
              ),
            ),
        ]),
        if (foreign) ...[
          gap(8),
          label(
            '1 $currency 折合的人民币金额。仅折算初始余额，后续流水以人民币记账。',
            size: 12,
            color: muted,
          ),
        ],
        gap(10),
        card([
          if (fund) ...[
            field(
              '申购费率（%）',
              (v) => purchase = v.trim(),
              initial: purchase,
              number: true,
              hint: '选填',
              height: 48,
            ),
            field(
              '赎回费率（%）',
              (v) => redemption = v.trim(),
              initial: redemption,
              number: true,
              hint: '选填',
              height: 48,
            ),
          ],
          pick('分组', group, {
            ...widget.source.groups,
            group,
            ..._types.map((t) => t.group),
          }, (v) => group = v),
        ]),
        gap(10),
        card([
          toggle('隐藏账户', hidden, (v) => hidden = v),
          toggle('计入资产', included, (v) => included = v),
          field('备注', (v) => memo = v, initial: memo, height: 48),
        ]),
        if (hidden) ...[gap(), label('可在「已隐藏的账户」中恢复。', size: 12, color: muted)],
      ],
      trailing: TextButton(onPressed: action, child: const Text('保存')),
      save: button(editing ? '保存修改' : '保存账户', action),
    );
  }
}
