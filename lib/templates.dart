import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ui.dart';
import 'ledger.dart';
import 'entry.dart';
import 'schedule.dart';
import 'theme.dart';

typedef Plan = ({Repeat rule, DateTime start, DateTime? end});

class Templates extends StatelessWidget {
  const Templates({
    super.key,
    required this.rows,
    required this.edit,
    required this.record,
  });
  final List<RowData> rows;
  final ValueChanged<RowData> edit, record;

  @override
  Widget build(BuildContext context) {
    final next = rows.firstOrNull;
    final time = parseDate(next?['due']);
    return ListView(
      children: [
        if (next != null && time != null)
          tap(
            panel(
              Column(
                children: [
                  Row(
                    children: [
                      badge('clock'),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          label('下一笔定时支出', bold: true, size: 16),
                          label(
                            '${date(time)}   ${clock(time)}',
                            color: muted,
                            size: 13,
                          ),
                        ],
                      ),
                    ],
                  ),
                  gap(),
                  Row(
                    children: [
                      Expanded(
                        child: label(
                          next['title'] as String,
                          bold: true,
                          size: 17,
                          lines: 1,
                        ),
                      ),
                      label(
                        '−${money(next['amount'] as int)}',
                        size: 22,
                        bold: true,
                      ),
                    ],
                  ),
                ],
              ),
              color: blush,
              padding: 18,
            ),
            () => edit(next),
          ),
        section('我的模板', label('共 ${rows.length} 个', size: 13, color: action)),
        if (rows.isEmpty)
          panel(label('点右上角 ＋ 新建支出模板', color: muted), padding: 20),
        panel(
          Column(
            children: [
              for (final row in rows)
                ListTile(
                  minTileHeight: 76,
                  leading: categoryBadge(categoryKey(row)),
                  title: label(row['title'] as String, bold: true, lines: 1),
                  subtitle: label(
                    row['due'] == null
                        ? '未开启定时'
                        : '${Repeat.values.byName(row['rule'] as String).label}  ${clock(parseDate(row['due'])!)}',
                    size: 12,
                    color: muted,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      label(money(row['amount'] as int), bold: true, size: 16),
                      IconButton(
                        tooltip: '使用模板',
                        icon: glyph('plus', 19, action),
                        onPressed: () => record(row),
                      ),
                    ],
                  ),
                  onTap: () => edit(row),
                ),
            ],
          ),
        ),
        if (rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: label('点模板编辑，点 ＋ 记一笔', size: 13, color: muted),
          ),
      ],
    );
  }
}

class TemplatePage extends StatefulWidget {
  const TemplatePage({
    super.key,
    required this.db,
    required this.draft,
    this.existing,
  });
  final Database db;
  final Draft draft;
  final RowData? existing;
  @override
  State<TemplatePage> createState() => _TemplatePageState();
}

class _TemplatePageState extends State<TemplatePage> with Saving {
  Draft get d => widget.draft;
  Plan? plan;
  late String title;
  @override
  void initState() {
    super.initState();
    final row = widget.existing;
    title =
        row?['title'] as String? ??
        (d.amount.isEmpty
            ? ''
            : d.child.isEmpty
            ? d.parent
            : d.child);
    if (row != null && row['due'] != null) {
      plan = (
        rule: Repeat.values.byName(row['rule'] as String),
        start: parseDate(row['start'])!,
        end: parseDate(row['until']),
      );
    }
  }

  Future<void> schedule() async {
    final picked = await Navigator.push<Plan>(
      context,
      MaterialPageRoute(
        builder: (_) => SchedulePage(plan: plan, draft: d, title: title),
      ),
    );
    if (mounted && picked != null) setState(() => plan = picked);
  }

  Future<void> submit() async {
    final p = plan;
    final pending = parseDate(widget.existing?['due']);
    DateTime? due;
    if (p != null) {
      due = nextTime(p.rule, p.start, DateTime.now(), p.end);
      if (due == null) return message(context, '请重新选择执行时间');
    }
    final values = {
      ...d.fields,
      'title': title,
      'rule': p?.rule.name,
      'start': p?.start.toIso8601String(),
      'until': p?.end?.toIso8601String(),
      'due': due?.toIso8601String(),
    };
    await save(() async {
      if (widget.existing == null) {
        await widget.db.insert('templates', values);
      } else {
        if (pending != null) await postDue(widget.db, DateTime.now());
        await widget.db.update(
          'templates',
          values,
          where: 'id=?',
          whereArgs: [widget.existing!['id']],
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return page(
      context,
      editing ? '编辑支出模板' : '新建支出模板',
      [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  categoryBadge(
                    d.selected == null
                        ? 'squares-four'
                        : categoryKey(d.selected!),
                    size: 46,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: label(
                      title.isEmpty ? '支出模板' : title,
                      bold: true,
                      size: 18,
                      lines: 1,
                    ),
                  ),
                ],
              ),
              gap(),
              FittedBox(
                child: label(
                  d.amount.isEmpty
                      ? '请输入金额'
                      : '¥ ${money(cents(d.amount) ?? 0)}',
                  size: 29,
                  bold: true,
                ),
              ),
            ],
          ),
          padding: 18,
          color: blush,
        ),
        section('支出信息'),
        panel(
          Column(
            children: [
              field(
                '模板名称',
                (v) => setState(() => title = v.trim()),
                initial: title,
              ),
              field(
                '支出金额',
                (v) => setState(() => d.amount = v),
                initial: d.amount,
                number: true,
              ),
              line('支出分类', d.category, () async {
                await d.pickCategory(context, widget.db);
                if (mounted) setState(() {});
              }),
              line('付款账户', d.accountName, () async {
                await d.pickAccount(context, widget.db);
                if (mounted) setState(() {});
              }),
              field('备注', (v) => d.note = v, initial: d.note),
            ],
          ),
        ),
        gap(),
        panel(
          Column(
            children: [
              SwitchListTile(
                title: label('定时记账', bold: true),
                value: plan != null,
                activeTrackColor: blue,
                onChanged: (enabled) {
                  if (enabled) {
                    schedule();
                  } else {
                    setState(() => plan = null);
                  }
                },
              ),
              if (plan != null)
                line(
                  '执行时间',
                  '${plan!.rule.label}  ${clock(plan!.start)}',
                  schedule,
                ),
            ],
          ),
        ),
        gap(),
        label('只生成账单，不会发起付款。', size: 13, color: muted),
        if (editing)
          TextButton(
            onPressed: () async {
              if (await confirm(context, '删除模板并取消定时，已有账单会保留。') && mounted) {
                save(() async {
                  await widget.db.delete(
                    'templates',
                    where: 'id=?',
                    whereArgs: [widget.existing!['id']],
                  );
                });
              }
            },
            child: label('删除模板', color: LedgerColors.danger),
          ),
      ],
      save: button(
        '保存模板',
        saving
            ? null
            : () {
                if (title.isEmpty) return message(context, '请输入模板名称');
                if (!d.valid) {
                  return message(
                    context,
                    d.selected == null ? '请选择分类' : '请输入大于零的金额，最多两位小数',
                  );
                }
                submit();
              },
      ),
    );
  }
}

class SchedulePage extends StatefulWidget {
  const SchedulePage({
    super.key,
    required this.plan,
    required this.draft,
    required this.title,
  });
  final Plan? plan;
  final Draft draft;
  final String title;
  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  late Repeat rule = widget.plan?.rule ?? Repeat.monthly;
  late DateTime start =
      widget.plan?.start ?? DateTime.now().add(const Duration(minutes: 5));
  late DateTime? end = widget.plan?.end;
  Future<void> pickDay(bool first) async {
    if (!first && end != null) {
      final change = await choose(context, '结束日期', {0: '不设结束日期', 1: '更改日期'});
      if (change == 0) setState(() => end = null);
      if (change != 1 || !mounted) return;
    }
    final day = await showDatePicker(
      context: context,
      initialDate: first ? start : end ?? start,
      firstDate: first ? DateTime(1900) : DateUtils.dateOnly(start),
      lastDate: DateTime(2200),
    );
    if (day == null || !mounted) return;
    setState(() {
      if (first) {
        start = DateTime(
          day.year,
          day.month,
          day.day,
          start.hour,
          start.minute,
        );
        if (end?.isBefore(start) ?? false) end = null;
      } else {
        end = DateTime(day.year, day.month, day.day, 23, 59);
      }
    });
  }

  Future<void> pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start),
    );
    if (t != null && mounted) {
      setState(
        () => start = DateTime(
          start.year,
          start.month,
          start.day,
          t.hour,
          t.minute,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    final anchor = DateTime(
      start.year,
      start.month,
      start.day,
      start.hour,
      start.minute,
    );
    final limit = rule == Repeat.once ? null : end;
    final next = nextTime(rule, anchor, DateTime.now(), limit);
    return page(
      context,
      '定时记账',
      [
        panel(
          ListTile(
            leading: d.selected == null
                ? badge('clock')
                : categoryBadge(categoryKey(d.selected!)),
            title: label(
              widget.title.isEmpty ? '支出模板' : widget.title,
              bold: true,
              lines: 1,
            ),
            subtitle: label(d.category, size: 12, lines: 1),
            trailing: label(
              d.amount.isEmpty ? '未填写金额' : '−${money(cents(d.amount) ?? 0)}',
              bold: true,
            ),
          ),
        ),
        section('重复频率'),
        Wrap(
          runSpacing: 10,
          children: [
            for (final r in Repeat.values)
              FractionallySizedBox(
                widthFactor: 1 / 3,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: choice(
                    r.label,
                    rule == r,
                    () => setState(() => rule = r),
                  ),
                ),
              ),
          ],
        ),
        section('执行时间'),
        panel(
          Column(
            children: [
              line('开始日期', date(start), () => pickDay(true)),
              line('记账时间', clock(start), pickTime),
              if (rule != Repeat.once)
                line(
                  '结束日期',
                  limit == null ? '不设结束日期' : date(limit),
                  () => pickDay(false),
                ),
            ],
          ),
        ),
        gap(20),
        panel(
          Column(
            children: [
              Row(
                children: [
                  glyph('repeat', 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: label(
                      next == null
                          ? '所选时间内没有可执行日期'
                          : '下次记账   ${date(next)}  ${clock(next)}',
                      size: 14,
                      bold: true,
                    ),
                  ),
                ],
              ),
              gap(8),
              label(
                rule.needsCalendar
                    ? '中国大陆 2026–2027，工作日含补班。'
                    : switch (rule) {
                        Repeat.monthly => '每月 ${start.day} 日，短月按最后一天记账。',
                        Repeat.weekly => '每周${"一二三四五六日"[start.weekday - 1]}记账。',
                        _ => '关闭应用期间的账单将在打开时补记。',
                      },
                size: 13,
              ),
            ],
          ),
          color: lilac,
          padding: 18,
        ),
      ],
      save: button(
        '确定',
        next == null
            ? null
            : () => Navigator.pop(context, (
                rule: rule,
                start: anchor,
                end: limit,
              )),
      ),
    );
  }
}
