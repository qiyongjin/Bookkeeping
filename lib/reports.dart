import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'ui.dart';

const reportTabs = ['基础统计', '分类', '账户', '成员', '项目', '商家'];

class ReportData {
  final List<RowData> rows;
  final totals = [0, 0];
  final int dimension;
  final parts = [<String, int>{}, <String, int>{}];
  final icons = <(int, String), String>{};
  ReportData(this.rows, this.dimension) {
    for (final r in rows) {
      if (r['flow'] != '收支') continue;
      final side = r['income'] as int, amount = r['amount'] as int;
      totals[side] += amount;
      final name = groupName(r);
      parts[side].update(name, (n) => n + amount, ifAbsent: () => amount);
      icons[(side, name)] = switch (dimension) {
        0 => categoryKey({'parent': name, 'icon': r['parentIcon']}),
        1 => categoryKey(r),
        _ => ['creditcard', 'heart', 'layers', 'shoppingbag'][dimension - 2],
      };
    }
  }
  String groupName(RowData r) => switch (dimension) {
    0 => r['parent'] as String,
    1 => [r['parent'], if (r['child'] != '') r['child']].join(' / '),
    2 => '${r['bucket']} / ${r['accountName']}',
    _ => r[dimensions.keys.elementAt(dimension - 3)] as String? ?? '未填写',
  };

  List<RowData> matching(int side, String name) => rows
      .where(
        (r) => r['flow'] == '收支' && r['income'] == side && groupName(r) == name,
      )
      .toList();

  List<MapEntry<String, int>> ranking(int side) =>
      parts[side].entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  String csv(int year) {
    final lines = ['年份,维度,收支,分组,金额（元）,占比'];
    for (final side in [1, 0]) {
      for (final e in ranking(side)) {
        final name = e.key.replaceAll('"', '""');
        final safe = RegExp(r'^\s*[-=+@]').hasMatch(name) ? "'$name" : name;
        lines.add(
          '$year,${reportTabs[dimension]},${side == 1 ? '收入' : '支出'},"$safe",${money(e.value).replaceAll(',', '')},${(100 * e.value / totals[side]).toStringAsFixed(2)}%',
        );
      }
    }
    return '\uFEFF${lines.join('\r\n')}';
  }
}

class Reports extends StatefulWidget {
  const Reports({
    super.key,
    required this.db,
    required this.year,
    required this.revision,
    required this.buildDays,
  });
  final Database db;
  final int year, revision;
  final Widget Function(List<RowData>, VoidCallback) buildDays;
  @override
  State<Reports> createState() => _ReportsState();
}

class _ReportsState extends State<Reports> {
  late int year = widget.year;
  int dimension = 0;
  bool hidden = false;
  late Future<List<RowData>> query = load();
  Future<List<RowData>> load() =>
      transactions(widget.db, DateTime(year), DateTime(year + 1));
  @override
  void didUpdateWidget(Reports old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision) query = load();
  }

  void changeYear(int y) => setState(() {
    year = y;
    query = load();
  });
  Future<void> pickYear() async {
    final selected = await showDialog<DateTime>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('选择年份'),
        content: SizedBox(
          width: 300,
          height: 300,
          child: YearPicker(
            firstDate: DateTime(1900),
            lastDate: DateTime(2200),
            selectedDate: DateTime(year),
            onChanged: (d) => Navigator.pop(ctx, d),
          ),
        ),
      ),
    );
    if (selected != null && mounted) changeYear(selected.year);
  }

  Future<void> export(ReportData data, bool share) async {
    if (hidden) return message(context, '请先显示金额');
    if (data.totals.every((v) => v == 0)) return message(context, '本年暂无收支');
    try {
      final bytes = utf8.encode(data.csv(year));
      final name = '$year-${reportTabs[dimension]}.csv';
      if (share) {
        final box = context.findRenderObject() as RenderBox;
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(bytes, mimeType: 'text/csv')],
            fileNameOverrides: [name],
            sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
          ),
        );
      } else {
        final saved = await FilePicker.saveFile(
          fileName: name,
          bytes: bytes,
          mimeType: 'text/csv',
        );
        if (saved != null && mounted) message(context, '已导出', success: true);
      }
    } catch (_) {
      if (mounted) message(context, '操作失败，请重试');
    }
  }

  String total(int n) => hidden ? '••••' : money(n);

  void showGroup(ReportData data, int side, String name) {
    if (hidden) return message(context, '请先显示金额');
    Future<ReportData>? update;
    Widget body(BuildContext ctx, StateSetter rebuild) {
      void reload() {
        if (!ctx.mounted) return;
        rebuild(() {
          update = load().then((rows) => ReportData(rows, data.dimension));
        });
      }

      return FutureBuilder<ReportData>(
        future: update,
        initialData: data,
        builder: (_, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: reload,
                child: const Text('加载失败，点击重试'),
              ),
            );
          }
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          return groupDetails(snapshot.requireData, side, name, reload);
        },
      );
    }

    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: label(name, size: 18, lines: 1),
            centerTitle: true,
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: StatefulBuilder(builder: body),
            ),
          ),
        ),
      ),
    );
  }

  Widget groupDetails(
    ReportData report,
    int side,
    String name,
    VoidCallback reload,
  ) {
    final rows = report.matching(side, name);
    final amount = report.parts[side][name] ?? 0;
    return Column(
      children: [
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: label(
                      '$year 年  ·  ${side == 1 ? '收入' : '支出'}',
                      size: 14,
                    ),
                  ),
                  label('${rows.length} 笔', size: 14),
                ],
              ),
              gap(10),
              FittedBox(
                child: label('¥ ${money(amount)}', size: 31, bold: true),
              ),
            ],
          ),
          gradient: true,
          padding: 18,
        ),
        Expanded(
          child: rows.isEmpty
              ? Center(child: label('暂无记录', color: muted))
              : widget.buildDays(rows, reload),
        ),
      ],
    );
  }

  Widget breakdown(ReportData data, int side) {
    final title = dimension == 0
        ? (side == 1 ? '收入来源' : '支出分布')
        : '${reportTabs[dimension]}${side == 1 ? '收入' : '支出'}';
    final list = data.ranking(side);
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label(title, bold: true, size: 16),
          gap(10),
          if (list.isEmpty) label('暂无记录', color: muted, size: 13),
          for (final (i, item) in list.indexed)
            tap(
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    if (dimension < 2)
                      categoryBadge(data.icons[(side, item.key)]!, size: 32)
                    else
                      badge(data.icons[(side, item.key)]!, size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: label(item.key, size: 13, lines: 2),
                              ),
                              label(
                                '${(item.value / data.totals[side] * 100).toStringAsFixed(2)}%',
                                color: muted,
                                size: 11,
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                fit: FlexFit.loose,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: label(
                                    total(item.value),
                                    bold: true,
                                    size: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          gap(5),
                          LinearProgressIndicator(
                            value: item.value / data.totals[side],
                            color: [blue, lilac, pink][i % 3],
                            backgroundColor: bg,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              () => showGroup(data, side, item.key),
            ),
        ],
      ),
      padding: 16,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<RowData>>(
    future: query,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: TextButton(
            onPressed: () => changeYear(year),
            child: const Text('财报加载失败，点击重试'),
          ),
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final data = ReportData(snapshot.data!, dimension);
      final sums = data.totals;
      return Column(
        children: [
          Row(
            children: [
              SizedBox(width: 72, child: label('财报', size: 24, bold: true)),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: '上一年',
                        onPressed: year > 1900
                            ? () => changeYear(year - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      TextButton.icon(
                        onPressed: pickYear,
                        icon: const Icon(
                          Icons.calendar_today_outlined,
                          size: 17,
                        ),
                        label: label('$year 年', bold: true, size: 15),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: '下一年',
                        onPressed: year < 2200
                            ? () => changeYear(year + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 72,
                child: TextButton(
                  onPressed: () async {
                    final choice = await choose(context, '报表库', {
                      for (final (i, s) in reportTabs.indexed) i: s,
                      -1: '导出 CSV',
                      -2: '分享报表',
                    });
                    if (choice != null && mounted) {
                      if (choice < 0) {
                        await export(data, choice == -2);
                      } else {
                        setState(() => dimension = choice);
                      }
                    }
                  },
                  style: TextButton.styleFrom(backgroundColor: paper),
                  child: const Text('报表库'),
                ),
              ),
            ],
          ),
          sectionTabs(
            reportTabs,
            dimension,
            (i) => setState(() => dimension = i),
          ),
          Expanded(
            child: ListView(
              key: ValueKey((year, dimension)),
              children: [
                gap(6),
                panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: label('年度结余', bold: true)),
                          tap(
                            Icon(
                              hidden
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 21,
                            ),
                            () => setState(() => hidden = !hidden),
                          ),
                        ],
                      ),
                      gap(4),
                      FittedBox(
                        child: label(
                          '¥ ${total(sums[1] - sums[0])}',
                          size: 31,
                          bold: true,
                        ),
                      ),
                      gap(12),
                      Row(
                        children: [
                          for (final i in [1, 0])
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: label(
                                    '${i == 1 ? '总收入' : '总支出'}  ${total(sums[i])}',
                                    size: 13,
                                    bold: true,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  gradient: true,
                  padding: 17,
                ),
                gap(10),
                panel(
                  Row(
                    children: [
                      const Icon(Icons.trending_up, color: action),
                      const SizedBox(width: 10),
                      Expanded(child: label('记账里程碑', bold: true, size: 14)),
                      label('${data.rows.length} 笔', color: action, bold: true),
                    ],
                  ),
                  padding: 14,
                ),
                gap(12),
                breakdown(data, 1),
                gap(12),
                breakdown(data, 0),
                gap(14),
                label('转账、调余额、借贷、代付及报销只计笔数。', size: 12, color: muted),
                gap(),
              ],
            ),
          ),
        ],
      );
    },
  );
}
