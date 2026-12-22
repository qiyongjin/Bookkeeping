import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:sqflite/sqflite.dart';

enum FeedbackType {
  question('问题', '哪里不清楚？请描述遇到的问题。'),
  request('需求', '你想解决什么问题？在哪种场景下会用到？'),
  feature('功能建议', '希望增加什么功能？你想怎么用？'),
  bug('Bug', '做了哪些操作？实际结果和预期有什么不同？');

  const FeedbackType(this.label, this.hint);
  final String label, hint;
}

class FeedbackRecord {
  FeedbackRecord(this.row, this.photos);
  final Map<String, Object?> row;
  final List<File> photos;
  String get id => row['id'] as String;
  bool get sent => row['sent'] == 1;
  String get description => row['description'] as String;
  FeedbackType get type => FeedbackType.values.byName(row['type'] as String);
  DateTime get created => DateTime.parse(row['created_at'] as String).toLocal();
}

class FeedbackStore {
  FeedbackStore(
    this.db, {
    this.endpoint = const String.fromEnvironment('FEEDBACK_URL'),
  });
  final Database db;
  final String endpoint;
  static const maxPhotos = 6;
  static const maxText = 1000;

  bool get online {
    final url = Uri.tryParse(endpoint);
    return url != null &&
        url.isScheme('https') &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty;
  }

  late final _ready = db.execute('''CREATE TABLE IF NOT EXISTS feedback(
    id TEXT PRIMARY KEY, type TEXT NOT NULL, description TEXT NOT NULL,
    created_at TEXT NOT NULL, photos INTEGER NOT NULL, sent INTEGER NOT NULL DEFAULT 0
  )''');

  Directory _folder(String id) {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) throw const FormatException();
    return Directory('${db.path}.feedback/$id');
  }

  FeedbackRecord _read(Map<String, Object?> row) {
    final folder = _folder(row['id'] as String);
    return FeedbackRecord(row, [
      for (var i = 0; i < (row['photos'] as int); i++)
        File('${folder.path}/$i'),
    ]);
  }

  Future<List<FeedbackRecord>> records() async {
    await _ready;
    return (await db.query(
      'feedback',
      orderBy: 'created_at DESC',
    )).map(_read).toList();
  }

  Future<String> _imageType(XFile image) async {
    if (await image.length() > 5 * 1024 * 1024) {
      throw const FormatException('每张图片不能超过 5 MB');
    }
    final bytes = await image.openRead(0, 32).expand((chunk) => chunk).toList();
    final type = lookupMimeType('', headerBytes: bytes);
    if (!const [
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/gif',
      'image/heic',
      'image/heif',
    ].contains(type)) {
      throw const FormatException('图片格式不支持，请换一张');
    }
    return type!;
  }

  Future<FeedbackRecord> save(
    FeedbackType type,
    String description,
    List<XFile> photos,
  ) async {
    if (description.trim().isEmpty) throw const FormatException('请填写反馈内容');
    if (photos.length > maxPhotos) throw const FormatException('最多添加 6 张图片');
    await _ready;
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final record = _read({
      'id': id,
      'type': type.name,
      'description': description.trim(),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'photos': photos.length,
    });
    final folder = _folder(id);
    try {
      if (photos.isNotEmpty) await folder.create(recursive: true);
      for (var i = 0; i < photos.length; i++) {
        await _imageType(photos[i]);
        await photos[i].saveTo(record.photos[i].path);
      }
      await db.insert('feedback', record.row);
      return record;
    } catch (_) {
      if (await folder.exists()) await folder.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> remove(FeedbackRecord record) async {
    if (record.photos.isNotEmpty) {
      final folder = _folder(record.id);
      if (await folder.exists()) await folder.delete(recursive: true);
    }
    await db.delete('feedback', where: 'id = ?', whereArgs: [record.id]);
  }

  Future<bool> upload(FeedbackRecord record) async {
    if (!online || record.sent) return record.sent;
    final client = http.Client();
    try {
      final request = http.MultipartRequest('POST', Uri.parse(endpoint))
        ..followRedirects = false
        ..fields.addAll({
          for (final key in ['id', 'type', 'description', 'created_at'])
            key: record.row[key] as String,
        });
      for (final file in record.photos) {
        final mime = await _imageType(XFile(file.path));
        request.files.add(
          await http.MultipartFile.fromPath(
            'images',
            file.path,
            filename: 'photo${request.files.length}.${extensionFromMime(mime)}',
            contentType: http.MediaType.parse(mime),
          ),
        );
      }
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 60));
      if (response.statusCode < 200 || response.statusCode >= 300) return false;
      await db.update(
        'feedback',
        {'sent': 1},
        where: 'id = ?',
        whereArgs: [record.id],
      );
      return true;
    } on Exception {
      return false;
    } finally {
      client.close();
    }
  }
}
