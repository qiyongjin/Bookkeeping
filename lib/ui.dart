import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:sqflite/sqflite.dart';

import 'theme.dart';

export 'category_icons.dart';

const ink = LedgerColors.ink,
    muted = LedgerColors.muted,
    blue = LedgerColors.blue,
    action = LedgerColors.action,
    lilac = LedgerColors.lilac,
    pink = LedgerColors.pink,
    blush = LedgerColors.blush,
    paper = LedgerColors.paper,
    bg = LedgerColors.bg;

Widget glyph(String name, [double size = 21, Color color = ink]) {
  final variant = switch (size.toInt()) {
    22 || 24
        when const [
          'coffee',
          'truck',
          'gift',
          'heart',
          'home',
          'layers',
          'music',
        ].contains(name) =>
      '$name${size.toInt()}',
    42 || 23 when name == 'coffee' => '$name${size.toInt()}',
    _ when ['gift', 'heart', 'layers'].contains(name) => '${name}22',
    _ => name,
  };
  return SvgPicture.asset(
    'assets/$variant.svg',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
}

Widget badge(
  String icon, {
  double size = 42,
  bool selected = false,
  bool plain = false,
}) {
  final outline =
      selected || (!plain && ['briefcase', 'creditcard'].contains(icon));
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: plain || outline
          ? paper
          : ['truck', 'home', 'music', 'layers'].contains(icon)
          ? lilac
          : pink,
      borderRadius: BorderRadius.circular(size * .36),
      border: outline ? Border.all(color: blue, width: 1.5) : null,
    ),
    child: glyph(icon, size / 2),
  );
}

Widget label(
  String text, {
  double size = 15,
  Color color = ink,
  bool bold = false,
  int? lines,
}) => Text(
  text,
  maxLines: lines,
  overflow: lines == null ? null : TextOverflow.ellipsis,
  style: TextStyle(
    color: color,
    fontSize: size,
    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
  ),
);

Widget gap([double h = 16]) => SizedBox(height: h);
Widget panel(
  Widget child, {
  Color color = paper,
  bool gradient = false,
  double padding = 0,
}) => Container(
  width: double.infinity,
  padding: EdgeInsets.all(padding),
  decoration: BoxDecoration(
    color: color,
    gradient: gradient ? LedgerColors.balanceGradient : null,
    borderRadius: BorderRadius.circular(21),
  ),
  child: Material(type: MaterialType.transparency, child: child),
);

Widget section(String title, [Widget? right]) => Padding(
  padding: const EdgeInsets.fromLTRB(2, 20, 2, 12),
  child: Row(
    children: [
      Expanded(child: label(title, size: 17, bold: true)),
      ?right,
    ],
  ),
);
Widget button(String title, VoidCallback? onTap) => SizedBox(
  width: double.infinity,
  child: FilledButton(
    onPressed: onTap,
    child: Text(title, style: const TextStyle(fontFamily: 'Roboto')),
  ),
);
Widget tap(Widget child, VoidCallback onTap) =>
    _Press(onTap: onTap, child: child);

class _Press extends StatefulWidget {
  const _Press({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;
  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  bool pressed = false;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: widget.onTap,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      onHighlightChanged: (v) => setState(() => pressed = v),
      child: AnimatedContainer(
        duration: Duration(milliseconds: pressed ? 60 : 130),
        foregroundDecoration: BoxDecoration(
          color: blue.withValues(alpha: pressed ? 0.12 : 0),
          borderRadius: BorderRadius.circular(14),
        ),
        child: widget.child,
      ),
    ),
  );
}

Widget sectionTabs(
  List<String> titles,
  int index,
  ValueChanged<int> select,
) => LayoutBuilder(
  builder: (context, c) {
    final font = MediaQuery.textScalerOf(context).scale(14);
    final widths = [
      for (final t in titles)
        (t.length * font + 14).clamp(42.0, double.infinity).toDouble(),
    ];
    final spare = (c.maxWidth - widths.reduce((a, b) => a + b)) / titles.length;
    final height = (font * 1.6 + 24).clamp(48.0, double.infinity).toDouble();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (i, title) in titles.indexed)
            Semantics(
              selected: i == index,
              child: tap(
                SizedBox(
                  key: ValueKey('tab-$title'),
                  width: widths[i] + (spare > 0 ? spare : 0),
                  height: height,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      label(
                        title,
                        size: 14,
                        bold: i == index,
                        color: i == index ? action : muted,
                      ),
                      Positioned(
                        bottom: 4,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOut,
                          width: i == index ? 22 : 0,
                          height: 3,
                          decoration: BoxDecoration(
                            color: blue,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                () => select(i),
              ),
            ),
        ],
      ),
    );
  },
);

Widget choice(String text, bool active, VoidCallback onTap) => Semantics(
  selected: active,
  child: tap(
    Container(
      constraints: const BoxConstraints(minHeight: 42),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: paper,
        borderRadius: BorderRadius.circular(13),
        border: active ? Border.all(color: blue, width: 1.5) : null,
      ),
      child: label(text, size: 14, color: active ? action : ink, bold: active),
    ),
    onTap,
  ),
);

Widget segment(List<String> titles, int index, ValueChanged<int> select) =>
    Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: LedgerColors.line,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (final (i, t) in titles.indexed)
            Expanded(
              child: Semantics(
                selected: i == index,
                child: tap(
                  Container(
                    alignment: Alignment.center,
                    height: 40,
                    decoration: BoxDecoration(
                      color: i == index ? paper : null,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: label(
                      t,
                      bold: i == index,
                      color: i == index ? action : muted,
                    ),
                  ),
                  () => select(i),
                ),
              ),
            ),
        ],
      ),
    );

Widget line(String title, String value, VoidCallback onTap) => ListTile(
  title: label(title, color: muted),
  trailing: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 164),
        child: label(value, lines: 1),
      ),
      const SizedBox(width: 10),
      glyph('next', 16, muted),
    ],
  ),
  onTap: onTap,
);

Widget field(
  String title,
  ValueChanged<String> change, {
  String initial = '',
  bool number = false,
}) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 16),
  child: ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 56),
    child: Center(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          label(title, color: muted),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              label: title,
              child: TextFormField(
                key: ValueKey(title),
                initialValue: initial,
                textInputAction: TextInputAction.done,
                keyboardType: number
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : TextInputType.text,
                onChanged: change,
                textAlign: TextAlign.right,
                textAlignVertical: TextAlignVertical.center,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: ink,
                ),
                maxLength: number ? 13 : 40,
                decoration: InputDecoration(
                  hintText: number ? '请输入金额' : '请输入$title',
                  hintStyle: const TextStyle(color: muted),
                  counterText: '',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: InputBorder.none,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);

Widget page(
  BuildContext context,
  String title,
  List<Widget> children, {
  Widget? save,
  Widget? trailing,
}) => Scaffold(
  appBar: AppBar(
    leading: IconButton(
      tooltip: '返回',
      onPressed: () => Navigator.pop(context),
      icon: glyph('back', 22),
    ),
    centerTitle: true,
    title: label(title, size: 18, bold: true),
    actions: [?trailing],
  ),
  body: SafeArea(
    child: ListView(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 16),
      children: children,
    ),
  ),
  bottomNavigationBar: save == null
      ? null
      : SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(22, 8, 22, 16),
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: save,
          ),
        ),
);

Future<T?> choose<T>(
  BuildContext context,
  String title,
  Map<T, String> options,
) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  builder: (ctx) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      children: [
        ListTile(title: label(title, bold: true, size: 18)),
        for (final e in options.entries)
          ListTile(
            title: label(e.value),
            onTap: () => Navigator.pop(ctx, e.key),
          ),
      ],
    ),
  ),
);

void message(BuildContext c, String text) => ScaffoldMessenger.of(c)
  ..removeCurrentSnackBar()
  ..showSnackBar(
    SnackBar(content: Text(text), duration: const Duration(milliseconds: 1400)),
  );
Future<bool> confirm(
  BuildContext context,
  String text, {
  String action = '删除',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('确认$action？'),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: label(action, color: LedgerColors.danger),
          ),
        ],
      ),
    ) ??
    false;

mixin Saving<T extends StatefulWidget> on State<T> {
  bool saving = false;
  Future<void> save(
    Future<void> Function() write, {
    VoidCallback? again,
    String success = '已保存',
  }) async {
    if (saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => saving = true);
    try {
      await write();
      if (!mounted) return;
      message(context, success);
      if (again != null) {
        again();
      } else {
        Navigator.pop(context, true);
      }
    } on FormatException catch (e) {
      if (mounted) message(context, e.message);
    } on DatabaseException catch (e) {
      if (mounted) {
        message(
          context,
          e.isUniqueConstraintError() ? '名称已存在' : '保存失败，请检查存储空间',
        );
      }
    } catch (_) {
      if (mounted) message(context, '保存失败，请重试');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }
}

String two(int n) => n.toString().padLeft(2, '0');
String date(DateTime t) => '${t.year}-${two(t.month)}-${two(t.day)}';
String clock(DateTime t) => '${two(t.hour)}:${two(t.minute)}';

class SwipeRow extends StatefulWidget {
  const SwipeRow({
    required super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.amount,
    this.amountColor = ink,
    this.onTap,
    required this.edit,
    required this.remove,
  });
  final Widget leading;
  final String title, subtitle, amount;
  final Color amountColor;
  final VoidCallback? onTap;
  final VoidCallback edit, remove;
  @override
  State<SwipeRow> createState() => _SwipeRowState();
}

class _SwipeRowState extends State<SwipeRow>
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

  Widget actionButton(
    String title,
    Color color,
    VoidCallback run, {
    Color textColor = paper,
  }) => SizedBox(
    width: width / 2,
    child: Material(
      color: color,
      child: InkWell(
        onTap: () {
          close();
          run();
        },
        child: Center(child: label(title, color: textColor, bold: true)),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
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
                  onTap: () {
                    if (slide.isDismissed) {
                      widget.onTap?.call();
                    } else {
                      close();
                    }
                  },
                  excludeFromSemantics: widget.onTap == null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        SizeTransition(
                          axis: Axis.horizontal,
                          alignment: Alignment.centerLeft,
                          sizeFactor: ReverseAnimation(slide),
                          child: Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: widget.leading,
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(widget.title, bold: true, lines: 1),
                              gap(2),
                              label(
                                widget.subtitle,
                                size: 12,
                                color: muted,
                                lines: 1,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: label(
                                widget.amount,
                                color: widget.amountColor,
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
                    actionButton(
                      '编辑',
                      LedgerColors.edit,
                      widget.edit,
                      textColor: ink,
                    ),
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
