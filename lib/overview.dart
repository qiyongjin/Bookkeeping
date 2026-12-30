import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ui.dart';
import 'ledger.dart';
import 'books.dart';

Future<List<RowData>> dailyTotals(Database db, DateTime now) {
  final year = DateTime(now.year);
  final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
  final sunday = DateTime(monday.year, monday.month, monday.day + 7);
  final end = DateTime(now.year + 1);
  return db.rawQuery(
    '''SELECT substr(at,1,10) day,
    sum(CASE WHEN income=1 THEN amount ELSE 0 END) income,
    sum(CASE WHEN income=0 THEN amount ELSE 0 END) expense
    FROM entries e LEFT JOIN entry_info i ON e.id=i.entry
    WHERE e.archived=0 AND e.at>=? AND e.at<? AND coalesce(i.flow,'收支')='收支'
    GROUP BY day''',
    [
      date(monday.isBefore(year) ? monday : year),
      date(sunday.isAfter(end) ? sunday : end),
    ],
  );
}

class Overview extends StatefulWidget {
  const Overview({
    super.key,
    required this.days,
    required this.budget,
    required this.setBudget,
    required this.accounts,
    required this.reports,
    required this.details,
  });
  final List<RowData> days;
  final int? budget;
  final Future<void> Function(int?) setBudget;
  final VoidCallback accounts, reports, details;
  @override
  State<Overview> createState() => _OverviewState();
}

class _OverviewState extends State<Overview> {
  bool hidden = false, showBudget = true;
  int? picked;
  String display(int n) => hidden ? '••••' : money(n);
  Future<void> budget() async {
    final s = await bookInput(context, '每月预算', '输入金额，填 0 取消预算', amount: true);
    if (!mounted || s == null) return;
    final value = cents(s);
    if (value == null) return message(context, '请输入有效金额');
    await widget.setBudget(value == 0 ? null : value);
    if (mounted) setState(() => showBudget = true);
  }

  void info(String title, String content) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(content),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('知道了')),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - now.weekday + 1);
    final until = DateTime(start.year, start.month, start.day + 7);
    final amounts = List.filled(DateTime(now.year, now.month + 1, 0).day, 0);
    final totals = List.generate(4, (_) => [0, 0]);
    for (final r in widget.days) {
      final d = DateTime.parse(r['day'] as String);
      final flags = [
        DateUtils.isSameMonth(d, now),
        DateUtils.isSameDay(d, now),
        !d.isBefore(start) && d.isBefore(until),
        d.year == now.year,
      ];
      if (flags.first) amounts[d.day - 1] = r['expense'] as int;
      for (int i = 0; i < flags.length; i++) {
        if (!flags[i]) continue;
        totals[i][0] += r['income'] as int;
        totals[i][1] += r['expense'] as int;
      }
    }
    final income = totals[0][0],
        expense = totals[0][1],
        left = (widget.budget ?? 0) - expense;
    final end = DateTime(start.year, start.month, start.day + 6);
    final dates = [
      '',
      date(now),
      '${start.month}月${start.day}日 – ${end.month}月${end.day}日',
      '${now.year} 年',
    ];
    final highlight = math.min(picked ?? now.day - 1, amounts.length - 1);
    return ListView(
      children: [
        Row(
          children: [
            for (final (i, k) in ['账户', '预算', '图表', '功能手册', '客服'].indexed)
              Expanded(
                child: tap(
                  Column(
                    children: [
                      Container(
                        width: 43,
                        height: 43,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          color: [
                            blue.withValues(alpha: .14),
                            pink,
                            lilac,
                            pink,
                            blue.withValues(alpha: .14),
                          ][i],
                        ),
                        child: Icon(
                          [
                            Icons.credit_card,
                            Icons.pie_chart_outline,
                            Icons.bar_chart,
                            Icons.article_outlined,
                            Icons.headset_mic_outlined,
                          ][i],
                          color: i.isEven ? action : ink,
                          size: 22,
                        ),
                      ),
                      gap(6),
                      FittedBox(child: label(k, size: 12)),
                      gap(5),
                    ],
                  ),
                  [
                    widget.accounts,
                    budget,
                    widget.reports,
                    () => info(
                      '功能手册',
                      '点月度卡片查看全部流水。点账户查看单个账户的流水，右上角 ＋ 记账。左滑可编辑或删除。',
                    ),
                    () => info('使用帮助', '账本保存在本机。请在「我的」中逐本导出备份，换机后再导入。'),
                  ][i],
                ),
              ),
          ],
        ),
        gap(12),
        if (showBudget) ...[
          panel(
            Row(
              children: [
                IconButton(
                  tooltip: '关闭提醒',
                  onPressed: () => setState(() => showBudget = false),
                  icon: const Icon(Icons.close, size: 16),
                ),
                Expanded(
                  child: label(
                    widget.budget == null
                        ? '设置每月预算'
                        : '${left < 0 ? '本月超出' : '本月预算还剩'} ¥ ${display(left.abs())}',
                    size: 12,
                  ),
                ),
                TextButton(
                  onPressed: budget,
                  child: Text(widget.budget == null ? '去设置 ›' : '调整预算 ›'),
                ),
              ],
            ),
            color: blush,
          ),
          gap(12),
        ],
        panel(
          tap(
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 12, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: label('本月收支统计', bold: true, size: 16)),
                      IconButton(
                        tooltip: '查看流水',
                        onPressed: widget.details,
                        icon: const Icon(Icons.trending_up),
                      ),
                    ],
                  ),
                  label('总支出', size: 12),
                  Row(
                    children: [
                      Flexible(
                        child: FittedBox(
                          child: label(display(expense), size: 32, bold: true),
                        ),
                      ),
                      IconButton(
                        tooltip: '显示或隐藏金额',
                        onPressed: () => setState(() => hidden = !hidden),
                        icon: Icon(
                          hidden
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 18,
                        ),
                      ),
                    ],
                  ),
                  gap(5),
                  FittedBox(
                    child: label(
                      '总收入  ${display(income)}     结余  ${display(income - expense)}',
                      size: 13,
                    ),
                  ),
                ],
              ),
            ),
            widget.details,
          ),
          gradient: true,
        ),
        gap(13),
        panel(
          Column(
            children: [
              for (int i = 1; i <= 3; i++)
                tap(
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: [
                              bg,
                              blue.withValues(alpha: .12),
                              lilac,
                              pink,
                            ][i],
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Icon(
                            [
                              Icons.event,
                              Icons.today_outlined,
                              Icons.calendar_view_week,
                              Icons.trending_up,
                            ][i],
                            size: 18,
                            color: action,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(['', '今天', '本周', '本年'][i], size: 14),
                              FittedBox(
                                child: label(dates[i], size: 11, color: muted),
                              ),
                            ],
                          ),
                        ),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (int j = 0; j < 2; j++)
                                FittedBox(
                                  child: label(
                                    '${j == 0 ? '总收入' : '总支出'}  ${display(totals[i][j])}',
                                    size: 12,
                                    color: j == 0 ? action : ink,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  i == 3 ? widget.reports : widget.details,
                ),
            ],
          ),
        ),
        gap(13),
        panel(
          Column(
            children: [
              Row(
                children: [
                  Expanded(child: label('本月每日支出统计', size: 15, bold: true)),
                  label('${now.month} 月', size: 12, color: muted),
                ],
              ),
              gap(8),
              label(
                '${highlight + 1} 日  ·  支出 ¥ ${display(amounts[highlight])}',
                size: 12,
                color: action,
              ),
              gap(10),
              LayoutBuilder(
                builder: (ctx, c) {
                  void pick(Offset pos) => setState(
                    () => picked = (pos.dx / c.maxWidth * (amounts.length - 1))
                        .round()
                        .clamp(0, amounts.length - 1),
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => pick(d.localPosition),
                    onHorizontalDragUpdate: (d) => pick(d.localPosition),
                    child: CustomPaint(
                      size: Size(c.maxWidth, 73),
                      painter: _Trend(amounts, highlight),
                    ),
                  );
                },
              ),
              gap(6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final d in [1, 7, 14, 21, amounts.length])
                    label('$d日', size: 11, color: muted),
                ],
              ),
            ],
          ),
          padding: 16,
        ),
        gap(20),
      ],
    );
  }
}

class _Trend extends CustomPainter {
  _Trend(this.data, this.index);
  final List<int> data;
  final int index;
  @override
  void paint(Canvas canvas, Size size) {
    final peak = math.max(1, data.reduce(math.max));
    Offset point(int i) => Offset(
      i * size.width / (data.length - 1),
      size.height * (1 - data[i] / peak),
    );
    final line = Paint()
      ..color = bg
      ..strokeWidth = 1.5;
    for (final t in [0, .5, 1]) {
      final y = t * size.height;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    final path = Path()..moveTo(0, point(0).dy);
    for (int i = 1; i < data.length; i++) {
      final p = point(i);
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      line
        ..style = PaintingStyle.stroke
        ..color = blue
        ..strokeWidth = 2,
    );
    canvas.drawCircle(
      point(index),
      4,
      line
        ..style = PaintingStyle.fill
        ..color = action,
    );
  }

  @override
  bool shouldRepaint(_Trend old) => old.index != index || old.data != data;
}
