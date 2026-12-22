import 'dart:convert';
import 'dart:io';

import 'package:bookkeeping/feedback_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Directory folder;
  late Database db;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('feedback_');
    db = await databaseFactoryFfiNoIsolate.openDatabase(
      '${folder.path}/books.db',
    );
  });
  tearDown(() async {
    await db.close();
    await folder.delete(recursive: true);
  });

  test('本机反馈不依赖相册缓存。上传失败保留，重试按原编号提交', () async {
    final store = FeedbackStore(db);
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
    );
    final image = await File('${folder.path}/private.png').writeAsBytes(png);
    final record = await store.save(FeedbackType.bug, '  测试描述  ', [
      XFile(image.path),
      XFile(image.path),
    ]);
    await image.delete();
    expect(await store.upload(record), isFalse);
    expect(FeedbackStore(db, endpoint: 'http://example.org').online, isFalse);
    final api = FeedbackStore(db, endpoint: 'https://example.org/feedback');
    final saved = (await api.records()).single;
    expect(saved.sent, isFalse);
    expect(await saved.photos.first.readAsBytes(), png);
    var attempts = 0;
    await http.runWithClient(
      () async {
        expect(await api.upload(saved), isFalse);
        final retry = (await api.records()).single;
        expect(retry.sent, isFalse);
        expect(await api.upload(retry), isTrue);
        final sent = (await api.records()).single;
        expect(sent.sent, isTrue);
        expect(await api.upload(sent), isTrue);
        expect(attempts, 2);
      },
      () => MockClient((request) async {
        attempts++;
        expect(request.method, 'POST');
        expect(request.url.toString(), api.endpoint);
        final body = utf8.decode(request.bodyBytes, allowMalformed: true);
        expect(body, contains(record.id));
        expect(body, contains('bug'));
        expect(body, contains('测试描述'));
        expect(body, contains('image/png'));
        expect(body, isNot(contains('private.png')));
        expect('name="images"'.allMatches(body), hasLength(2));
        return http.Response('', attempts == 1 ? 503 : 201);
      }),
    );
    await api.remove(saved);
    expect(await store.records(), isEmpty);
    expect(await saved.photos.first.exists(), isFalse);
  });
  test('拒绝空描述和无效图片，不留残缺记录', () async {
    final store = FeedbackStore(db);
    final invalid = await File('${folder.path}/photo.jpg')
        .writeAsString('invalid picture');
    await expectLater(
      store.save(FeedbackType.feature, '  ', []),
      throwsFormatException,
    );
    await expectLater(
      store.save(FeedbackType.request, '新需求', [XFile(invalid.path)]),
      throwsFormatException,
    );
    expect(await store.records(), isEmpty);
    expect(Directory('${db.path}.feedback').listSync(), isEmpty);
  });
}
