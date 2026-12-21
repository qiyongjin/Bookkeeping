import 'dart:async';

import 'package:bookkeeping/backup_stream.dart';
import 'package:bookkeeping/migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('进度抽屉显示百分比和取消状态', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('我的'))),
    );
    for (final action in ['备份', '恢复']) {
      final context = tester.element(find.text('我的'));
      final wait = Completer<void>();
      late BackupProgress tracker;
      final shown = withMigrationProgress<void>(context, action, (p) {
        tracker = p;
        p.update(.26, '账本  1 / 2        图片  3 / 16');
        return wait.future;
      });
      await tester.pumpAndSettle();
      expect(find.text('26%'), findsOneWidget);
      tracker.update(.84, '图片  13 / 16');
      await tester.pump();
      expect(find.text('84%'), findsOneWidget);
      await tester.tap(find.text('取消$action'));
      await tester.pump();
      expect(tracker.cancelled, isTrue);
      expect(find.text('正在取消…'), findsOneWidget);
      wait.complete();
      await shown;
      await tester.pumpAndSettle();
      expect(find.text('正在取消…'), findsNothing);
    }
  });
}
