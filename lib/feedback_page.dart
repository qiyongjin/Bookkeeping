import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'feedback_store.dart';
import 'theme.dart';
import 'ui.dart';

class FeedbackPage extends StatefulWidget {
  const FeedbackPage(this.store, {super.key});
  final FeedbackStore store;

  @override
  State<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends State<FeedbackPage> {
  final description = TextEditingController();
  final photos = <XFile>[];
  FeedbackType type = FeedbackType.question;
  bool busy = false;

  @override
  void dispose() {
    description.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    FocusScope.of(context).unfocus();
    final source = await choose(context, '添加图片', {
      ImageSource.gallery: '从相册选择',
      ImageSource.camera: '拍照',
    });
    if (source == null || !mounted) return;
    final left = FeedbackStore.maxPhotos - photos.length;
    final picker = ImagePicker();
    setState(() => busy = true);
    try {
      final List<XFile> selected;
      if (source == ImageSource.gallery && left > 1) {
        selected = await picker.pickMultiImage(
          limit: left,
          maxWidth: 1920,
          maxHeight: 2400,
          imageQuality: 85,
          requestFullMetadata: false,
        );
      } else {
        final photo = await picker.pickImage(
          source: source,
          maxWidth: 1920,
          maxHeight: 2400,
          imageQuality: 85,
          requestFullMetadata: false,
        );
        selected = [?photo];
      }
      if (!mounted) return;
      if (selected.length > left) message(context, '最多添加 6 张图片');
      photos.addAll(selected.take(left));
    } catch (_) {
      if (mounted) message(context, '无法读取图片，请检查权限');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    if (busy) return;
    if (description.text.trim().isEmpty) {
      message(context, '请填写反馈内容');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    try {
      final store = widget.store;
      final record = await store.save(type, description.text, photos);
      final result = await store.upload(record);
      if (!mounted) return;
      description.clear();
      photos.clear();
      message(
        context,
        result == UploadResult.sent || result == UploadResult.local
            ? result.message
            : '已保存。${result.message}',
        success: result == UploadResult.sent || result == UploadResult.local,
      );
    } on FormatException catch (e) {
      if (mounted) message(context, e.message);
    } catch (_) {
      if (mounted) message(context, '保存失败，请检查图片和存储空间');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget option(FeedbackType value) {
    final selected = value == type;
    final icon = switch (value) {
      FeedbackType.question => Icons.help_outline_rounded,
      FeedbackType.request => Icons.playlist_add_rounded,
      FeedbackType.feature => Icons.lightbulb_outline_rounded,
      FeedbackType.bug => Icons.bug_report_outlined,
    };
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        child: tap(
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: selected ? blue.withValues(alpha: .09) : paper,
              border: Border.all(color: selected ? blue : paper, width: 1.5),
              borderRadius: BorderRadius.circular(16),
            ),
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(
              children: [
                Icon(icon, color: selected ? action : muted, size: 24),
                gap(6),
                label(value.label, color: selected ? action : ink, size: 13),
              ],
            ),
          ),
          () => setState(() => type = value),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AbsorbPointer(
      absorbing: busy,
      child: page(
        context,
        '意见反馈',
        [
          section('反馈类型'),
          Row(children: FeedbackType.values.map(option).toList()),
          section('反馈内容'),
          panel(
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: description,
                minLines: 5,
                maxLines: 8,
                maxLength: FeedbackStore.maxText,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: type.hint,
                  hintMaxLines: 3,
                  hintStyle: const TextStyle(color: muted, fontSize: 15),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                ),
              ),
            ),
          ),
          section(
            '图片',
            label(
              '${photos.length} / ${FeedbackStore.maxPhotos}',
              color: muted,
              size: 13,
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final file in photos)
                _photo(
                  context,
                  File(file.path),
                  remove: () => setState(() => photos.remove(file)),
                ),
              if (photos.length < FeedbackStore.maxPhotos)
                tap(panelTile(), pick),
            ],
          ),
          gap(12),
          label('选填，静态 JPEG、PNG、WebP，每张最多 5 MB。', size: 12, color: muted),
          gap(20),
          label(
            widget.store.online
                ? '提交时会发送反馈、所选图片和安装标识，服务器会记录 IP。请遮挡隐私信息。'
                : '反馈服务暂未开通，内容仅保存在本机。',
            size: 13,
            color: muted,
          ),
        ],
        trailing: TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => _History(widget.store)),
          ),
          child: const Text('反馈记录'),
        ),
        save: button(
          busy
              ? '处理中…'
              : widget.store.online
              ? '提交反馈'
              : '保存反馈',
          busy ? null : submit,
        ),
      ),
    ),
  );

  Widget panelTile() => SizedBox.square(
    dimension: 82,
    child: panel(
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.add_photo_alternate_outlined, color: action),
          gap(4),
          label('添加图片', size: 12, color: action),
        ],
      ),
    ),
  );
}

Widget _photo(BuildContext context, File file, {VoidCallback? remove}) => Stack(
  children: [
    tap(
      ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.file(
          file,
          width: 82,
          height: 82,
          cacheWidth: 240,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.square(
            dimension: 82,
            child: Icon(Icons.broken_image_outlined),
          ),
        ),
      ),
      () => showDialog<void>(
        context: context,
        builder: (ctx) => Dialog.fullscreen(
          backgroundColor: ink,
          child: SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: InteractiveViewer(
                    child: Image.file(
                      file,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) =>
                          Center(child: label('无法显示图片', color: paper)),
                    ),
                  ),
                ),
                const Align(
                  alignment: Alignment.topRight,
                  child: CloseButton(color: paper),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    if (remove != null)
      Positioned(
        top: 0,
        right: 0,
        child: IconButton(
          tooltip: '移除图片',
          onPressed: remove,
          icon: const CircleAvatar(
            radius: 12,
            backgroundColor: ink,
            child: Icon(Icons.close, size: 16, color: paper),
          ),
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
        ),
      ),
  ],
);

class _History extends StatefulWidget {
  const _History(this.store);
  final FeedbackStore store;

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  late Future<List<FeedbackRecord>> records = widget.store.records();
  bool busy = false;

  Future<void> change(FeedbackRecord record, {bool delete = false}) async {
    if (busy) return;
    if (delete && !await confirm(context, '删除本机的这条反馈及图片？')) return;
    if (!mounted) return;
    setState(() => busy = true);
    try {
      if (delete) {
        await widget.store.remove(record);
      } else {
        final result = await widget.store.upload(record);
        if (mounted) {
          message(
            context,
            result.message,
            success: result == UploadResult.sent,
          );
        }
      }
      records = widget.store.records();
    } catch (_) {
      if (mounted) message(context, '操作失败，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AbsorbPointer(
      absorbing: busy,
      child: FutureBuilder(
        future: records,
        builder: (context, snapshot) => page(context, '反馈记录', [
          if (busy || snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator()
          else if (snapshot.hasError)
            Center(child: label('读取失败，请稍后重试', color: muted))
          else if (snapshot.requireData.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 80),
              child: Center(child: label('暂无反馈', color: muted)),
            )
          else
            for (final record in snapshot.requireData) ...[
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        label(record.type.label, bold: true),
                        const Spacer(),
                        label(
                          record.receipt != null
                              ? '已提交 #${record.receipt}'
                              : record.sent
                              ? '已提交'
                              : '待上传',
                          color: action,
                          size: 13,
                        ),
                      ],
                    ),
                    gap(10),
                    label(record.description),
                    if (record.photos.isNotEmpty) ...[
                      gap(12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final file in record.photos)
                            _photo(context, file),
                        ],
                      ),
                    ],
                    gap(8),
                    Row(
                      children: [
                        Expanded(
                          child: label(
                            record.created.toString().substring(0, 16),
                            size: 12,
                            color: muted,
                          ),
                        ),
                        if (!record.sent && widget.store.online)
                          TextButton(
                            onPressed: () => change(record),
                            child: const Text('上传'),
                          ),
                        IconButton(
                          tooltip: '删除反馈',
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: LedgerColors.danger,
                          ),
                          onPressed: () => change(record, delete: true),
                        ),
                      ],
                    ),
                  ],
                ),
                padding: 16,
              ),
              gap(12),
            ],
        ]),
      ),
    ),
  );
}
