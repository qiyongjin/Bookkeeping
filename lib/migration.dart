import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;

import 'backup_stream.dart';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

import 'app_name.dart';
import 'backup.dart';
import 'books.dart';
import 'full_backup.dart';
import 'ui.dart';
import 'theme.dart';

Future<int?> migrationSheet(
  BuildContext context,
  String? bookName, {
  required bool hasBooks,
}) => showModalBottomSheet<int>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  isScrollControlled: true,
  backgroundColor: paper,
  builder: (ctx) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Row(
          children: [
            Expanded(child: label('本地迁移', size: 18, bold: true)),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ],
        ),
        gap(10),
        for (final (i, (title, hint)) in [
          ('备份全部账本', '加密保存为 $backupExtension 文件'),
          ('恢复全部账本', '支持 $backupExtension 和旧版 .qingji'),
          ('导入旧版 JSON', '只替换「$bookName」'),
        ].indexed)
          if ((i != 0 || hasBooks) && (i != 2 || bookName != null))
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Material(
                color: bg,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  minTileHeight: 74,
                  subtitle: label(hint, size: 12, color: muted, lines: 1),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: action,
                    size: 20,
                  ),
                  title: label(title),
                  onTap: () => Navigator.pop(ctx, i),
                ),
              ),
            ),
      ],
    ),
  ),
);

Future<T> _busy<T>(
  BuildContext context,
  String title,
  Future<T> Function() task,
) async {
  final navigator = Navigator.of(context);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 16),
            Expanded(child: label(title)),
          ],
        ),
      ),
    ),
  );
  unawaited(navigator.push(route));
  try {
    return await task();
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

Future<T?> _sheet<T>(BuildContext context, Widget body) =>
    showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: paper,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            24 + MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: body,
        ),
      ),
    );

Widget _header(BuildContext context, String title) => Row(
  children: [
    Expanded(child: label(title, bold: true, size: 18)),
    TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('关闭'),
    ),
  ],
);

class _Password extends StatefulWidget {
  const _Password({this.file, this.failed = false});
  final String? file;
  final bool failed;
  @override
  State<_Password> createState() => _PasswordState();
}

class _PasswordState extends State<_Password> {
  final password = TextEditingController(), repeat = TextEditingController();
  bool get creating => widget.file == null;
  bool reveal = false;
  String? error;
  @override
  void dispose() {
    password.dispose();
    repeat.dispose();
    super.dispose();
  }

  void submit() {
    final value = password.text;
    if (value.isEmpty || (creating && value.trim().runes.length < 8)) {
      setState(() => error = creating ? '密码至少 8 位' : '请输入备份密码');
    } else if (creating && value != repeat.text) {
      setState(() => error = '两次密码不一致');
    } else {
      Navigator.pop(context, value);
    }
  }

  Widget input(bool first) => TextField(
    controller: first ? password : repeat,
    autocorrect: false,
    enableSuggestions: false,
    obscureText: !reveal,
    keyboardType: TextInputType.visiblePassword,
    textInputAction: creating && first
        ? TextInputAction.next
        : TextInputAction.done,
    onSubmitted: creating && first ? null : (_) => submit(),
    decoration: InputDecoration(
      filled: true,
      fillColor: bg,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      hintText: first ? (creating ? '备份密码（至少 8 位）' : '输入备份密码') : '再次输入密码',
      suffixIcon: first
          ? IconButton(
              tooltip: reveal ? '隐藏密码' : '显示密码',
              icon: Icon(
                reveal
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () => setState(() => reveal = !reveal),
            )
          : null,
    ),
  );
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _header(context, creating ? '设置备份密码' : '输入备份密码'),
      gap(10),
      label(
        widget.file ?? '全部账本、预算、流水和图片将一起加密。',
        size: 14,
        color: muted,
        lines: 2,
      ),
      gap(18),
      input(true),
      if (creating) ...[gap(10), input(false)],
      gap(),
      label(
        error ??
            (creating
                ? '请记住密码。忘记密码将无法恢复备份。'
                : widget.failed
                ? '密码错误或文件损坏，原账本未更改。'
                : '验证成功后可预览备份内容。'),
        size: 13,
        color: creating || error != null || widget.failed
            ? LedgerColors.danger
            : muted,
      ),
      gap(22),
      button(creating ? '加密并保存' : '验证备份', submit),
    ],
  );
}

class _Preview extends StatelessWidget {
  const _Preview(this.data);
  final PreparedBackup data;

  Widget row(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        label(k, color: muted),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 14, color: ink),
          ),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _header(context, '确认恢复全部账本'),
      gap(),
      panel(
        Column(
          children: [
            row(
              '账本',
              '${data.books.length} 个 · ${data.books.map((b) => b["name"]).join("、")}',
            ),
            row('流水', '${data.entries} 笔'),
            row('图片', '${data.photos} 张'),
          ],
        ),
        color: bg,
        padding: 14,
      ),
      gap(),
      label('将替换本机全部账本，建议先备份现有数据。', color: LedgerColors.danger, size: 14),
      gap(22),
      Row(
        children: [
          Expanded(
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ),
          Expanded(
            flex: 2,
            child: button('替换全部账本', () => Navigator.pop(context, true)),
          ),
        ],
      ),
    ],
  );
}

Future<T> withMigrationProgress<T>(
  BuildContext context,
  String action,
  Future<T> Function(BackupProgress progress) work, {
  bool committing = false,
}) async {
  final p = BackupProgress();
  if (committing) p.update(1, '已验证全部数据，请稍候。');
  final navigator = Navigator.of(context);
  final route = ModalBottomSheetRoute<void>(
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    showDragHandle: true,
    backgroundColor: paper,
    builder: (_) => PopScope(
      canPop: false,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          child: ListenableBuilder(
            listenable: p,
            builder: (context, _) {
              final v = p.value;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: label(
                          p.cancelled ? '正在取消…' : '正在$action全部账本',
                          size: 18,
                          bold: true,
                        ),
                      ),
                      if (v != null)
                        label(
                          '${(v * 100).floor()}%',
                          color: LedgerColors.blue,
                          size: 18,
                          bold: true,
                        ),
                    ],
                  ),
                  gap(28),
                  LinearProgressIndicator(
                    value: v,
                    minHeight: 9,
                    borderRadius: BorderRadius.circular(6),
                    backgroundColor: bg,
                  ),
                  gap(22),
                  label(p.detail, size: 14),
                  if (!committing && v != 1) ...[
                    gap(32),
                    button('取消$action', p.cancel),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
  unawaited(navigator.push(route));
  try {
    return await work(p);
  } finally {
    if (route.isActive) navigator.removeRoute(route);
    unawaited(
      route.completed.then((_) {
        p.dispose();
      }),
    );
  }
}

Future<bool> _save(
  BookShelf shelf,
  int? active,
  String password,
  BackupProgress p,
) async {
  final name = backupFileName(DateTime.now());
  final stream = exportAll(shelf, active, password, progress: p);
  if (FilePicker.supportsSaveFileFromStream) {
    return await FilePicker.saveFileFromStream(
          fileName: name,
          mimeType: 'application/octet-stream',
          data: stream,
        ) !=
        null;
  }
  if (!Platform.isIOS) throw UnsupportedError('当前系统不支持流式保存');
  final dir = await Directory.systemTemp.createTemp('qingji_');
  try {
    final file = File('${dir.path}/$name');
    final sink = file.openWrite();
    try {
      await sink.addStream(stream);
    } finally {
      await sink.close();
    }
    p.check();
    return await const MethodChannel('qingji/files')
            .invokeMethod<bool>('save', file.path) ??
        false;
  } finally {
    await dir.delete(recursive: true);
  }
}

Future<({int? active})?> migrate(
  BuildContext context,
  BookShelf shelf,
  int? active,
) async {
  final name = active == null
      ? null
      : shelf.books.firstWhere((b) => b['id'] == active)['name'] as String;
  final choice = await migrationSheet(
    context,
    name,
    hasBooks: shelf.books.isNotEmpty,
  );
  if (!context.mounted || choice == null) return null;
  PreparedBackup? backup;
  try {
    if (choice == 0) {
      final password = await _sheet<String>(context, const _Password());
      if (!context.mounted || password == null) return null;
      final saved = await withMigrationProgress(
        context,
        '备份',
        (p) => _save(shelf, active, password, p),
      );
      if (context.mounted && saved) message(context, '加密备份已保存', success: true);
      return null;
    }
    // 部分手机无法按自定义扩展名筛选，读取后按文件内容验证。
    final legacy = choice == 2;
    final files = await FilePicker.pickFiles(
      type: legacy ? FileType.custom : FileType.any,
      allowedExtensions: legacy ? ['json'] : null,
    );
    if (files.isEmpty || !context.mounted) return null;
    final file = files.single;
    final length = await file.length();
    if (!context.mounted) return null;
    if (legacy) {
      if (active == null) return null;
      if ((length ?? 0) > backupLimit) {
        message(context, '旧版 JSON 限 20 MB');
        return null;
      }
      final data = readBook(await file.readAsBytes());
      if (!context.mounted) return null;
      if (!await confirm(
            context,
            '导入 ${data["entries"]!.length} 笔账单、${data["accounts"]!.length} 个账户。只替换「$name」，请先备份。',
            action: '替换账本',
          ) ||
          !context.mounted) {
        return null;
      }
      await _busy(
        context,
        '正在导入旧版账本…',
        () async => restoreBook(await shelf.store(active), data),
      );
      if (context.mounted) message(context, '已导入「$name」', success: true);
      return (active: active);
    }
    bool failed = false;
    while (true) {
      if (!context.mounted) return null;
      final password = await _sheet<String>(
        context,
        _Password(file: file.name, failed: failed),
      );
      if (!context.mounted || password == null) return null;
      try {
        backup = await withMigrationProgress(
          context,
          '恢复',
          (p) => prepareBackup(
            file.readAsByteStream(),
            password,
            length: length,
            progress: p,
          ),
        );
        break;
      } on BadPassword {
        failed = true;
      }
    }
    final data = backup;
    if (!context.mounted || data == null) return null;
    if (await _sheet<bool>(context, _Preview(data)) != true ||
        !context.mounted) {
      return null;
    }
    await withMigrationProgress(
      context,
      '替换',
      (_) => data.restore(shelf),
      committing: true,
    );
    if (context.mounted) {
      message(
        context,
        '已恢复 ${data.books.length} 个账本、${data.entries} 笔流水和 ${data.photos} 张图片',
        success: true,
      );
    }
    return (active: data.active);
  } on MigrationCancelled {
    if (context.mounted) message(context, '已取消，原账本未更改');
  } on FileSystemException {
    if (context.mounted) message(context, '文件读写失败，请检查可用空间');
  } on DatabaseException {
    if (context.mounted) message(context, '操作失败，请检查备份和可用空间');
  } catch (_) {
    if (context.mounted) {
      message(context, switch (choice) {
        0 => '备份失败，请检查可用空间',
        1 => '请选择有效的 $backupExtension 或 .qingji 备份',
        _ => '请选择有效的旧版 JSON 备份',
      });
    }
  } finally {
    await backup?.discard();
  }
  return null;
}
