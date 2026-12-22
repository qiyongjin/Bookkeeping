import 'dart:convert';
import 'dart:io';

import 'package:bookkeeping/feedback_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// 仅用于离线测试。对应的私钥未保存。
const testPublicKey = '''-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEA13SILlZRtELXTR+oX42T
3c6dYWb+RiCinbcW0e5hVCzoaKspkis3fC6xIqsRUtCyNSXaY6swg7hmeyz4/5y0
Qe0UOmnjvF9Y4Bp+JJnW5qLCaVBR37ElmRHjVIYFURoIzCYdoXInlScVv0VXyyjj
ZowTAEemf671K/gOq8rPbZg153ShKjB5HwGWNVzRvYcNif/5dEKvCX8wK6mYAU5F
k3tQEY990g/7qN3a6uR6q9usBmSFut65HkYUUP+Fvv8PuCRo/lE5Kq5bZHlLCE3l
zpicg79hjJObNz9mCqfyJjKKszzwi2vIJMte1KbStF55XbQK/aj5KLhoxfgHzozP
U+/W8LPl/2j3hvvUCBCKwGG2v819fUG2EIiD7d7xlgPzwKZX3fnQm6j+u8fFMo/F
P6XjrrHUDHm5gs+UV/BJvS1v+K4l37TpnZ3M2RFARtnG8EdbgWZF0HBfKfnQ8ZDU
G0VStgkANBkHHI30QAMB2Lk5nCvoiE+WYfr/8uVcfLNdAgMBAAE=
-----END PUBLIC KEY-----''';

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
    expect(await store.upload(record), UploadResult.local);
    expect(
      FeedbackStore(db, publicKey: testPublicKey, signingKey: 'short').online,
      isFalse,
    );
    expect(
      FeedbackStore(db, publicKey: 'bad', signingKey: 'x' * 32).online,
      isFalse,
    );
    final api = FeedbackStore(
      db,
      publicKey: testPublicKey,
      signingKey: 'x' * 32,
    );
    expect(api.online, isTrue);
    expect(await api.installation, await store.installation);
    final saved = (await api.records()).single;
    expect(saved.sent, isFalse);
    expect(await saved.photos.first.readAsBytes(), png);
    var attempts = 0;
    String? previousId;
    String? previousProof;
    await http.runWithClient(
      () async {
        expect(await api.upload(saved), UploadResult.unavailable);
        final retry = (await api.records()).single;
        expect(retry.sent, isFalse);
        expect(await api.upload(retry), UploadResult.limited);
        expect(await api.upload(retry), UploadResult.unauthorized);
        expect(await api.upload(retry), UploadResult.failed);
        expect(await api.upload(retry), UploadResult.daily);
        expect(await api.upload(retry), UploadResult.failed);
        expect(await api.upload(retry), UploadResult.sent);
        final sent = (await api.records()).single;
        expect(sent.sent, isTrue);
        expect(sent.receipt, 42);
        expect(await api.upload(sent), UploadResult.sent);
        expect(attempts, 7);
      },
      () => MockClient((request) async {
        attempts++;
        expect(request.method, 'POST');
        expect(request.url.toString(), 'https://qyjai.com/api/feedback');
        expect(
          request.headers['content-type'],
          startsWith('multipart/form-data; boundary='),
        );
        final proof = request.headers['x-feedback-proof']!;
        expect(base64Decode(proof), hasLength(384));
        expect(proof, isNot(previousProof));
        previousProof = proof;
        final body = utf8.decode(request.bodyBytes, allowMalformed: true);
        final uuid = RegExp(
          r'[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}',
        );
        final id = uuid.allMatches(body).single.group(0)!;
        expect(id, previousId ?? id);
        expect(id, isNot(await api.installation));
        previousId = id;
        expect(body, contains('name="clientId"'));
        expect(body, isNot(contains('created_at')));
        expect(body, contains('Bug'));
        expect(body, contains('测试描述'));
        expect(body, contains('image/png'));
        expect(body, isNot(contains('private.png')));
        expect('name="images"'.allMatches(body), hasLength(2));
        final data = switch (attempts) {
          5 => '{"message":"每天最多提交 10 条反馈。"}',
          7 =>
            '{"id":42,"createdAt":"2026-12-22T08:54:02.647Z","imageCount":2}',
          _ => '',
        };
        return http.Response.bytes(
          utf8.encode(data),
          [503, 429, 401, 200, 429, 201, 201][attempts - 1],
        );
      }),
    );
    await api.remove(saved);
    expect(await store.records(), isEmpty);
    expect(await saved.photos.first.exists(), isFalse);
  });
  test('旧版待上传记录保留，断网后按原编号重试', () async {
    await db.execute('''CREATE TABLE feedback(
      id TEXT PRIMARY KEY, type TEXT, description TEXT, created_at TEXT,
      photos INTEGER, sent INTEGER DEFAULT 0)''');
    await db.insert('feedback', {
      'id': 'a' * 32,
      'type': 'request',
      'description': '旧反馈',
      'created_at': '2026-12-01T00:00:00Z',
      'photos': 0,
    });
    final api = FeedbackStore(
      db,
      publicKey: testPublicKey,
      signingKey: 'x' * 32,
    );
    final old = (await api.records()).single;
    expect(old.description, '旧反馈');
    expect(old.receipt, isNull);
    http.Request? first;
    await http.runWithClient(
      () async {
        expect(await api.upload(old), UploadResult.sent);
      },
      () => MockClient((request) async {
        if (first == null) {
          first = request;
          throw http.ClientException('offline');
        }
        expect(request.bodyBytes, first!.bodyBytes);
        expect(
          request.headers['x-feedback-proof'],
          isNot(first!.headers['x-feedback-proof']),
        );
        return http.Response(
          '{"id":7,"createdAt":"2026-12-22T08:54:02.647Z","imageCount":0}',
          201,
        );
      }),
    );
    expect((await FeedbackStore(db).records()).single.receipt, 7);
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
