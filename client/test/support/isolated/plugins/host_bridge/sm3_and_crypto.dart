import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart' as cryptography;

import 'memory_lru_cache.dart';

int _rotl32(int x, int n) =>
    (((x << n) & 0xffffffff) | ((x & 0xffffffff) >>> (32 - n))) & 0xffffffff;

/// Pure-Dart SM3 cryptographic hash (GB/T 32905-2016) returning 64-char hex.
String sm3Hex(Uint8List input) {
  final msgLen = input.length;
  final bitLen = msgLen * 8;
  final padZeroBytes = (55 - (msgLen % 64) + 64) % 64;
  final padded = Uint8List(msgLen + 1 + padZeroBytes + 8);
  padded.setAll(0, input);
  padded[msgLen] = 0x80;

  final bd = ByteData.sublistView(padded);
  bd.setUint32(padded.length - 8, (bitLen ~/ 0x100000000) & 0xffffffff);
  bd.setUint32(padded.length - 4, bitLen & 0xffffffff);

  var v0 = 0x7380166f;
  var v1 = 0x4914b2b9;
  var v2 = 0x172442d7;
  var v3 = 0xda8a0600;
  var v4 = 0xa96f30bc;
  var v5 = 0x163138aa;
  var v6 = 0xe38dee4d;
  var v7 = 0xb0fb0e4e;

  final w = Uint32List(68);
  final w1 = Uint32List(64);

  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var j = 0; j < 16; j++) {
      w[j] = bd.getUint32(offset + j * 4);
    }
    for (var j = 16; j < 68; j++) {
      final x = w[j - 16] ^ w[j - 9] ^ _rotl32(w[j - 3], 15);
      final p1 = x ^ _rotl32(x, 15) ^ _rotl32(x, 23);
      w[j] = (p1 ^ _rotl32(w[j - 13], 7) ^ w[j - 6]) & 0xffffffff;
    }
    for (var j = 0; j < 64; j++) {
      w1[j] = (w[j] ^ w[j + 4]) & 0xffffffff;
    }

    var a = v0, b = v1, c = v2, d = v3, e = v4, f = v5, g = v6, h = v7;
    for (var j = 0; j < 64; j++) {
      final t = j < 16 ? 0x79cc4519 : 0x7a879d8a;
      final ss1 = _rotl32(
        (_rotl32(a, 12) + e + _rotl32(t, j % 32)) & 0xffffffff,
        7,
      );
      final ss2 = (ss1 ^ _rotl32(a, 12)) & 0xffffffff;
      final ff = j < 16
          ? (a ^ b ^ c) & 0xffffffff
          : ((a & b) | (a & c) | (b & c)) & 0xffffffff;
      final gg = j < 16
          ? (e ^ f ^ g) & 0xffffffff
          : ((e & f) | ((~e & 0xffffffff) & g)) & 0xffffffff;
      final tt1 = (ff + d + ss2 + w1[j]) & 0xffffffff;
      final tt2 = (gg + h + ss1 + w[j]) & 0xffffffff;
      d = c;
      c = _rotl32(b, 9);
      b = a;
      a = tt1;
      h = g;
      g = _rotl32(f, 19);
      f = e;
      e = (tt2 ^ _rotl32(tt2, 9) ^ _rotl32(tt2, 17)) & 0xffffffff;
    }
    v0 = (v0 ^ a) & 0xffffffff;
    v1 = (v1 ^ b) & 0xffffffff;
    v2 = (v2 ^ c) & 0xffffffff;
    v3 = (v3 ^ d) & 0xffffffff;
    v4 = (v4 ^ e) & 0xffffffff;
    v5 = (v5 ^ f) & 0xffffffff;
    v6 = (v6 ^ g) & 0xffffffff;
    v7 = (v7 ^ h) & 0xffffffff;
  }

  final out = StringBuffer();
  for (final word in [v0, v1, v2, v3, v4, v5, v6, v7]) {
    out.write(word.toRadixString(16).padLeft(8, '0'));
  }
  return out.toString();
}

Uint8List hexToBytes(String hex) {
  final cleaned = hex.trim();
  if (cleaned.length.isOdd) {
    throw const FormatException('Hex string must have even length');
  }
  final out = Uint8List(cleaned.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String bytesToHex(Uint8List bytes) {
  final out = StringBuffer();
  for (final b in bytes) {
    out.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return out.toString();
}

class AesCtrSegment {
  const AesCtrSegment({
    required this.offset,
    required this.length,
    required this.ivHex,
    this.skipBytes = 0,
  });

  final int offset;
  final int length;
  final String ivHex;
  final int skipBytes;
}

/// Host crypto helper suite backing `host.crypto.*` (T-06).
class HostCryptoSuite {
  const HostCryptoSuite();

  String md5(Uint8List bytes) => crypto.md5.convert(bytes).toString();
  String sha1(Uint8List bytes) => crypto.sha1.convert(bytes).toString();
  String sha256(Uint8List bytes) => crypto.sha256.convert(bytes).toString();
  String sha512(Uint8List bytes) => crypto.sha512.convert(bytes).toString();
  String sm3(Uint8List bytes) => sm3Hex(bytes);

  String hmacSha256(String key, String text, {String encoding = 'hex'}) {
    final hmac = crypto.Hmac(crypto.sha256, utf8.encode(key));
    final digest = hmac.convert(utf8.encode(text));
    return encoding == 'base64'
        ? base64Encode(digest.bytes)
        : digest.toString();
  }

  /// Batch unaligned AES-CTR decryption operating directly on [cache] keys.
  Future<({String cacheKey, int byteLength})> aesCtrDecryptBatch({
    required MemoryLruByteCache cache,
    required Uint8List keyBytes,
    required String sourceCacheKey,
    required String outputCacheKey,
    required List<AesCtrSegment> segments,
    int? ttlMs,
  }) async {
    final source = cache.getBytes(sourceCacheKey);
    if (source == null) {
      throw StateError('Missing source cacheKey: $sourceCacheKey');
    }
    final cipher = switch (keyBytes.length) {
      16 => cryptography.AesCtr.with128bits(
        macAlgorithm: cryptography.MacAlgorithm.empty,
      ),
      32 => cryptography.AesCtr.with256bits(
        macAlgorithm: cryptography.MacAlgorithm.empty,
      ),
      _ => throw ArgumentError(
        'AES-CTR requires 16-byte or 32-byte key, got ${keyBytes.length}',
      ),
    };
    final secretKey = cryptography.SecretKey(keyBytes);
    final builder = BytesBuilder(copy: false);

    for (final seg in segments) {
      final slice = Uint8List.sublistView(
        source,
        seg.offset,
        seg.offset + seg.length,
      );
      final rawIv = hexToBytes(seg.ivHex);
      final nonce = Uint8List(16);
      final copyLen = rawIv.length < 16 ? rawIv.length : 16;
      nonce.setRange(0, copyLen, rawIv);

      final input = seg.skipBytes > 0
          ? (BytesBuilder(copy: false)
                  ..add(Uint8List(seg.skipBytes))
                  ..add(slice))
                .takeBytes()
          : slice;
      final plain = await cipher.decrypt(
        cryptography.SecretBox(
          input,
          nonce: nonce,
          mac: cryptography.Mac.empty,
        ),
        secretKey: secretKey,
      );
      final outSlice = seg.skipBytes > 0 ? plain.sublist(seg.skipBytes) : plain;
      builder.add(outSlice);
    }

    final result = builder.takeBytes();
    final written = cache.setBytes(outputCacheKey, result, ttlMs: ttlMs);
    return (cacheKey: outputCacheKey, byteLength: written);
  }
}
