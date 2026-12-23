import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

void message(BuildContext context, String text, {bool success = false}) {
  context.findAncestorStateOfType<_MessageHostState>()!.show(text, success);
}

// 放在导航器上方，保存后返回上一页时提示仍然可见。
class MessageHost extends StatefulWidget {
  const MessageHost({super.key, required this.child});
  final Widget child;

  @override
  State<MessageHost> createState() => _MessageHostState();
}

class _MessageHostState extends State<MessageHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation;
  Timer? _timer;
  String? _text;
  bool _success = false;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 160),
    );
  }

  void show(String text, bool success) {
    _timer?.cancel();
    setState(() {
      _text = text.replaceAll(RegExp(r'[\r\n]+'), ' ');
      _success = success;
    });
    _animation.forward(from: 0).then((_) {
      _timer = Timer(const Duration(milliseconds: 1800), () {
        _animation.reverse().then((_) => setState(() => _text = null));
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_text != null)
        Positioned(
          top: MediaQuery.viewPaddingOf(context).top + kToolbarHeight,
          left: MediaQuery.viewPaddingOf(context).left + 16,
          right: MediaQuery.viewPaddingOf(context).right + 16,
          child: IgnorePointer(
            child: Center(
              child: AnimatedBuilder(
                animation: _animation,
                builder: (_, child) {
                  final value = Curves.easeOut.transform(_animation.value);
                  return Opacity(
                    opacity: value,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (value - 1)),
                      child: child,
                    ),
                  );
                },
                child: _MessagePill(_text!, _success),
              ),
            ),
          ),
        ),
    ],
  );
}

class _MessagePill extends StatelessWidget {
  const _MessagePill(this.text, this.success);
  final String text;
  final bool success;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      constraints: const BoxConstraints(maxWidth: 302),
      padding: const EdgeInsets.fromLTRB(16, 11, 18, 11),
      decoration: BoxDecoration(
        color: LedgerColors.ink,
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: LedgerColors.ink.withValues(alpha: .2),
            offset: const Offset(0, 5),
            blurRadius: 14,
            spreadRadius: -2,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            success ? Icons.check_circle_rounded : Icons.info_rounded,
            size: 20,
            color: LedgerColors.lilac,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                letterSpacing: 0,
                color: LedgerColors.paper,
                fontSize: 14,
                height: 20 / 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
