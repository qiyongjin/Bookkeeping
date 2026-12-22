import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'feedback_proof.dart';

enum UploadResult {
  local('已保存到反馈记录，待上传'),
  sent('反馈已提交'),
  invalid('请检查反馈内容和图片格式'),
  unauthorized('验证失败，请检查手机时间或更新应用'),
  notFound('反馈接口未找到（404）'),
  conflict('反馈编号冲突，请检查提交记录'),
  tooLarge('图片过大，请减小图片后提交'),
  limited('提交次数已达上限，请稍后再试'),
  daily('每天最多提交 10 条反馈，请明天再试'),
  unavailable('反馈服务暂不可用，请稍后重试'),
  failed('上传失败，请在反馈记录中重试');

  const UploadResult(this.message);
  final String message;
}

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
  int? get receipt => row['receipt_id'] as int?;
  String get description => row['description'] as String;
  FeedbackType get type => FeedbackType.values.byName(row['type'] as String);
  DateTime get created => DateTime.parse(row['created_at'] as String).toLocal();
}

class FeedbackStore {
  FeedbackStore(
    this.db, {
    String publicKey = const String.fromEnvironment('FEEDBACK_PUBLIC_KEY'),
    String signingKey = const String.fromEnvironment('FEEDBACK_SIGNING_KEY'),
  }) : _proof = FeedbackProof.load(publicKey, signingKey);
  final Database db;
  static const endpoint = 'https://qyjai.com/api/feedback';
  final FeedbackProof? _proof;
  static const maxPhotos = 6;
  static const maxText = 1000;

  bool get online => _proof != null;

  static Future<FeedbackStore> configured(Database db) async {
    final store = FeedbackStore(db);
    if (store.online) return store;
    try {
      final json = jsonDecode(
        await rootBundle.loadString('assets/feedback.local.json'),
      );
      return FeedbackStore(
        db,
        publicKey: json['FEEDBACK_PUBLIC_KEY'],
        signingKey: json['FEEDBACK_SIGNING_KEY'],
      );
    } catch (_) {
      return store;
    }
  }

  // 旧反馈继续使用原来的图片目录，首次上传时分配提交 UUID。
  Future<String> _identity(String key) => db.transaction((tx) async {
    await tx.execute('''CREATE TABLE IF NOT EXISTS feedback_ids(
      ref TEXT PRIMARY KEY, uuid TEXT NOT NULL UNIQUE
    )''');
    final rows = await tx.query(
      'feedback_ids',
      where: 'ref = ?',
      whereArgs: [key],
    );
    if (rows.isNotEmpty) return rows.single['uuid'] as String;
    final id = const Uuid().v4();
    await tx.insert('feedback_ids', {'ref': key, 'uuid': id});
    return id;
  });

  late final installation = _identity('installation');

  late final _ready = db.transaction((tx) async {
    await tx.execute('''CREATE TABLE IF NOT EXISTS feedback(
    id TEXT PRIMARY KEY, type TEXT NOT NULL, description TEXT NOT NULL,
    created_at TEXT NOT NULL, photos INTEGER NOT NULL, sent INTEGER NOT NULL DEFAULT 0
  )''');
    final columns = await tx.rawQuery('PRAGMA table_info(feedback)');
    if (!columns.any((column) => column['name'] == 'receipt_id')) {
      await tx.execute('ALTER TABLE feedback ADD COLUMN receipt_id INTEGER');
      await tx.execute('ALTER TABLE feedback ADD COLUMN receipt_at TEXT');
      await tx.execute(
        'ALTER TABLE feedback ADD COLUMN receipt_images INTEGER',
      );
    }
  });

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
    if (!const ['image/jpeg', 'image/png', 'image/webp'].contains(type)) {
      throw const FormatException('仅支持静态 JPEG、PNG、WebP 图片');
    }
    return type!;
  }

  Future<FeedbackRecord> save(
    FeedbackType type,
    String description,
    List<XFile> photos,
  ) async {
    if (description.trim().isEmpty) throw const FormatException('请填写反馈内容');
    if (description.trim().runes.length > maxText) {
      throw const FormatException('反馈内容最多 1000 字');
    }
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
      await installation;
      await db.transaction((tx) async {
        await tx.insert('feedback', record.row);
        await tx.insert('feedback_ids', {
          'ref': record.id,
          'uuid': const Uuid().v4(),
        });
      });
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
    await installation;
    await db.transaction((tx) async {
      await tx.delete('feedback_ids', where: 'ref = ?', whereArgs: [record.id]);
      await tx.delete('feedback', where: 'id = ?', whereArgs: [record.id]);
    });
  }

  Future<UploadResult> upload(FeedbackRecord record) async {
    if (record.sent) return UploadResult.sent;
    final proof = _proof;
    if (proof == null) return UploadResult.local;
    try {
      await _ready;
      final installId = await installation;
      final submission = await _identity(record.id);
      final request = http.MultipartRequest('POST', Uri.parse(endpoint))
        ..fields.addAll({
          'type': record.type.label,
          'description': record.description,
          'clientId': submission,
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
      final response = await proof.send(request, installId, submission);
      final status = response.statusCode;
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (status != 201) {
        return switch (status) {
          400 || 422 => UploadResult.invalid,
          401 || 403 => UploadResult.unauthorized,
          404 => UploadResult.notFound,
          409 => UploadResult.conflict,
          413 => UploadResult.tooLarge,
          429 when body.contains('每天最多') => UploadResult.daily,
          429 => UploadResult.limited,
          503 => UploadResult.unavailable,
          _ => UploadResult.failed,
        };
      }
      final Object? receipt;
      try {
        receipt = jsonDecode(body);
      } on FormatException {
        return UploadResult.failed;
      }
      if (receipt is! Map ||
          receipt['id'] is! int ||
          receipt['createdAt'] is! String ||
          DateTime.tryParse(receipt['createdAt']) == null ||
          receipt['imageCount'] != record.photos.length) {
        return UploadResult.failed;
      }
      await db.update(
        'feedback',
        {
          'sent': 1,
          'receipt_id': receipt['id'],
          'receipt_at': receipt['createdAt'],
          'receipt_images': receipt['imageCount'],
        },
        where: 'id = ?',
        whereArgs: [record.id],
      );
      return UploadResult.sent;
    } on FormatException {
      return UploadResult.invalid;
    } on Exception {
      return UploadResult.failed;
    }
  }
}
