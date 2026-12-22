import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/api.dart';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/asymmetric/api.dart';
import 'package:pointycastle/asymmetric/oaep.dart';
import 'package:pointycastle/asymmetric/rsa.dart';

class FeedbackProof {
  FeedbackProof._(this._key, this._secret);
  final RSAPublicKey _key;
  final String _secret;

  static FeedbackProof? load(String pem, String secret) {
    if (secret.runes.length < 32 || pem.trim().isEmpty) return null;
    try {
      final der = base64Decode(
        pem
            .replaceAll('-----BEGIN PUBLIC KEY-----', '')
            .replaceAll('-----END PUBLIC KEY-----', '')
            .replaceAll(RegExp(r'\s'), ''),
      );
      final info = ASN1SubjectPublicKeyInfo.fromSequence(
        ASN1Parser(der).nextObject() as ASN1Sequence,
      );
      if (info.algorithm.algorithm.objectIdentifierAsString !=
          '1.2.840.113549.1.1.1') {
        return null;
      }
      final data = Uint8List.fromList(info.subjectPublicKey.stringValues!);
      final values = (ASN1Parser(data).nextObject() as ASN1Sequence).elements!;
      final modulus = (values[0] as ASN1Integer).integer!;
      final exponent = (values[1] as ASN1Integer).integer!;
      if (modulus.bitLength < 3072 ||
          !modulus.isOdd ||
          !exponent.isOdd ||
          exponent < BigInt.from(3)) {
        return null;
      }
      return FeedbackProof._(RSAPublicKey(modulus, exponent), secret);
    } catch (_) {
      return null;
    }
  }

  String sign(
    String installation,
    String submission,
    String contentType,
    String digest,
  ) {
    final stamp = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final ids = [stamp, installation, submission];
    final canonical = [
      'v1',
      'POST',
      '/api/feedback',
      ...ids,
      contentType,
      digest,
    ].join('\n');
    final mac = Hmac(
      sha256,
      utf8.encode(_secret),
    ).convert(ascii.encode(canonical));
    final plain = ['v1', ...ids, digest, mac.toString()].join('\n');
    final rsa = OAEPEncoding.withSHA256(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(_key));
    return base64Encode(rsa.process(ascii.encode(plain)));
  }

  // 只生成一次 multipart。摘要与上传读取同一份字节。
  Future<http.Response> send(
    http.MultipartRequest form,
    String installation,
    String submission,
  ) async {
    final dir = await Directory.systemTemp.createTemp('qi-feedback-');
    try {
      final body = File('${dir.path}/body');
      await form.finalize().pipe(body.openWrite());
      final digest = await _digest(body);
      final contentType = form.headers['content-type']!;
      Future<http.Response> attempt() async {
        final client = http.Client();
        try {
          final request = _BodyRequest(form.url, body)
            ..followRedirects = false
            ..contentLength = await body.length()
            ..headers['content-type'] = contentType
            ..headers['X-Feedback-Proof'] = sign(
              installation,
              submission,
              contentType,
              digest,
            );
          final response = await client
              .send(request)
              .timeout(const Duration(seconds: 60));
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in response.stream.timeout(
            const Duration(seconds: 10),
          )) {
            if (bytes.length + chunk.length > 16384) {
              throw const HttpException('Invalid receipt');
            }
            bytes.add(chunk);
          }
          return http.Response.bytes(bytes.takeBytes(), response.statusCode);
        } finally {
          client.close();
        }
      }

      try {
        return await attempt();
      } on Exception catch (e) {
        if (e is! TimeoutException &&
            e is! http.ClientException &&
            e is! SocketException) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        return await attempt();
      }
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }
}

Future<String> _digest(File body) => Isolate.run(
  () async => (await sha256.bind(body.openRead()).single).toString(),
);

class _BodyRequest extends http.BaseRequest {
  _BodyRequest(Uri url, this.file) : super('POST', url);
  final File file;
  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(file.openRead());
  }
}
