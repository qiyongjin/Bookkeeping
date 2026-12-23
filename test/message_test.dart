import 'package:bookkeeping/message.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<BuildContext> start(WidgetTester tester, {double width = 382}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 840);
    tester.view.viewPadding = const FakeViewPadding(top: 48);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => MessageHost(child: child!),
        home: const Scaffold(body: Text('首页')),
      ),
    );
    return tester.element(find.text('首页'));
  }

  testWidgets('提示避开顶部安全区，单行居中，停留后自动收起', (tester) async {
    final context = await start(tester);
    message(context, '反馈已提交', success: true);
    await tester.pump();
    final pill = find
        .ancestor(of: find.text('反馈已提交'), matching: find.byType(Container))
        .first;
    expect(tester.getTopLeft(pill).dy, 94);
    await tester.pump(const Duration(milliseconds: 201));
    final rect = tester.getRect(pill);
    expect(rect.top, 104);
    expect(rect.center.dx, 191);
    expect(rect.width, 132);
    expect(rect.height, 42);
    expect(
      tester.getSize(find.byIcon(Icons.check_circle_rounded)),
      const Size.square(20),
    );
    expect(find.byType(SnackBar), findsNothing);
    await tester.pump(const Duration(milliseconds: 1799));
    expect(tester.getRect(pill), rect);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getTopLeft(pill).dy, lessThan(104));
    await tester.pumpAndSettle();
    expect(find.text('反馈已提交'), findsNothing);
  });

  testWidgets('窄屏长消息单行省略，连续提示替换且重新计时', (tester) async {
    final context = await start(tester, width: 300);
    message(context, '第一条');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 1500));
    final long = '请检查网络和剩余空间' * 5;
    message(context, '提示\n$long');
    await tester.pumpAndSettle();
    expect(find.text('第一条'), findsNothing);
    final finder = find.text('提示 $long');
    final text = tester.widget<Text>(finder);
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(finder).width, 206);
    expect(find.byIcon(Icons.info_rounded), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(finder, findsOneWidget);
    message(context, '已更新', success: true);
    await tester.pumpAndSettle();
    expect(finder, findsNothing);
    expect(find.text('已更新'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('抽屉和弹窗可触发提示，返回后仍显示且不拦截点击', (tester) async {
    final context = await start(tester);
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => TextButton(
        onPressed: () {
          message(ctx, '已保存', success: true);
          Navigator.pop(ctx);
        },
        child: const Text('保存'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        actions: [
          TextButton(
            onPressed: () => message(ctx, '请填写'),
            child: const Text('检查'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查'));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsNothing);
    expect(find.text('请填写'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text('请填写')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
