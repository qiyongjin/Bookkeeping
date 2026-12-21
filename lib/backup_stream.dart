import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:async/async.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

class BadPassword implements Exception {}

class MigrationCancelled implements Exception {}

class BackupProgress extends ChangeNotifier {
  double? value;
  String detail = '正在准备…';
  bool cancelled = false;
  void cancel() {
    cancelled = true;
    notifyListeners();
  }

  void check() {
    if (cancelled) throw MigrationCancelled();
  }

  void update(double? ratio, String text) {
    check();
    if (value == ratio && detail == text) return;
    value = ratio;
    detail = text;
    notifyListeners();
  }
}

const _size = 128 * 1024;
final _magic = ascii.encode('QINGJI\x02');
final _cipher = AesGcm.with256bits();

Uint8List randomBytes(int size) {
  final rng = Random.secure();
  return Uint8List.fromList(List.generate(size, (_) => rng.nextInt(256)));
}

Future<SecretKey> _key(String password, Uint8List salt) => Isolate.run(
  () => Pbkdf2.hmacSha256(
    iterations: 600000,
    bits: 256,
  ).deriveKeyFromPassword(password: password, nonce: salt),
);

// 每个文件用新的盐派生密钥。块序号作 nonce，头部和长度参与认证。
// 最后一个空块也有认证标签，缺块、截断和尾部追加都不能通过。
Uint8List _nonce(int index) =>
    (ByteData(12)..setUint64(4, index)).buffer.asUint8List();

Stream<Uint8List> sealBackup(
  Stream<List<int>> source,
  String password,
  BackupProgress progress,
) async* {
  if (password.trim().runes.length < 8) throw const FormatException('密码至少 8 位');
  progress.check();
  final salt = randomBytes(16);
  final header = Uint8List.fromList([..._magic, ...salt]);
  final key = await _key(password, salt);
  final input = ChunkedStreamReader<int>(gzip.encoder.bind(source));
  try {
    progress.check();
    yield header;
    for (int i = 0; ; i++) {
      progress.check();
      final data = await input.readBytes(_size);
      progress.check();
      final length = (ByteData(
        4,
      )..setUint32(0, data.length)).buffer.asUint8List();
      final box = await _cipher.encrypt(
        data,
        secretKey: key,
        nonce: _nonce(i),
        aad: [...header, ...length],
      );
      yield (BytesBuilder(copy: false)
            ..add(length)
            ..add(box.cipherText)
            ..add(box.mac.bytes))
          .takeBytes();
      if (data.isEmpty) {
        progress.update(1, '正在完成保存…');
        break;
      }
    }
  } finally {
    key.destroy();
    await input.cancel();
  }
}

void _require(bool ok) {
  if (!ok) throw const FormatException('备份不完整');
}

Stream<List<int>> _decrypt(
  Stream<List<int>> source,
  String password,
  BackupProgress progress,
) async* {
  final input = ChunkedStreamReader<int>(source);
  SecretKey? key;
  try {
    final header = await input.readBytes(23);
    _require(
      header.length == 23 && ascii.decode(header.sublist(0, 6)) == 'QINGJI',
    );
    final version = header[6];
    _require(version == 1 || version == 2);
    progress.check();
    final derived = await _key(password, header.sublist(7));
    key = derived;
    progress.check();
    if (version == 1) {
      // 仅旧格式为单个认证块，按旧版实际能生成的最大长度读取。
      const maxOld = 64 * 1024 * 1024;
      final bytes = await input.readBytes(maxOld + 1);
      _require(bytes.length > 28 && bytes.length + header.length <= maxOld);
      final clear = await _oldData(bytes, derived, header.sublist(0, 7));
      for (int pos = 0; pos < clear.length; pos += 8192) {
        progress.check();
        yield Uint8List.sublistView(clear, pos, min(pos + 8192, clear.length));
      }
      return;
    }
    for (int i = 0; ; i++) {
      progress.check();
      final length = await input.readBytes(4);
      _require(length.length == 4);
      final n = ByteData.sublistView(length).getUint32(0);
      _require(n <= _size);
      final bytes = await input.readBytes(n + 16);
      _require(bytes.length == n + 16);
      final box = SecretBox(
        Uint8List.sublistView(bytes, 0, n),
        nonce: _nonce(i),
        mac: Mac(bytes.sublist(n)),
      );
      final data = await _cipher.decrypt(
        box,
        secretKey: derived,
        aad: [...header, ...length],
      );
      if (n == 0) {
        _require((await input.readBytes(1)).isEmpty);
        return;
      }
      for (int pos = 0; pos < n; pos += 8192) {
        yield data.sublist(pos, min(pos + 8192, n));
      }
    }
  } on SecretBoxAuthenticationError {
    throw BadPassword();
  } finally {
    key?.destroy();
    await input.cancel();
  }
}

Future<Uint8List> _oldData(Uint8List bytes, SecretKey key, Uint8List magic) =>
    Isolate.run(() async {
      final box = SecretBox.fromConcatenation(
        bytes,
        nonceLength: 12,
        macLength: 16,
      );
      final clear = await _cipher.decrypt(box, secretKey: key, aad: magic);
      return clear is Uint8List ? clear : Uint8List.fromList(clear);
    });

String _mb(int n) => (n / 1048576).toStringAsFixed(1);

Stream<String> openBackup(
  Stream<List<int>> source,
  String password,
  BackupProgress progress,
  int? total,
) {
  int read = 0;
  final counted = source.map((bytes) {
    read += bytes.length;
    final known = total != null && total > 0;
    progress.update(
      known ? min(0.99, read / total) : null,
      known ? '已读取  ${_mb(read)} / ${_mb(total)} MB' : '已读取  ${_mb(read)} MB',
    );
    return bytes;
  });
  return _records(gzip.decoder.bind(_decrypt(counted, password, progress)))
      .transform(utf8.decoder)
      .transform(const LineSplitter());
}

// 只限制单批记录，防止异常文件无限累积未换行的内容。
Stream<List<int>> _records(Stream<List<int>> source) async* {
  int pending = 0;
  await for (final chunk in source) {
    int start = 0;
    while (start < chunk.length) {
      final end = chunk.indexOf(10, start);
      pending += (end < 0 ? chunk.length : end) - start;
      _require(pending <= 32 * 1024 * 1024);
      if (end < 0) break;
      start = end + 1;
      pending = 0;
    }
    yield chunk;
  }
  _require(pending == 0);
}
