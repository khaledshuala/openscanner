import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:uuid/uuid.dart';

import '../core/lock.dart';
import '../core/result.dart';

@immutable
class SavedSignature {
  const SavedSignature({required this.id, required this.name, required this.createdAt, required this.width, required this.height});
  final String id;
  final String name;
  final DateTime createdAt;
  final int width, height;

  double get aspect => height == 0 ? 0.4 : height / width;

  Map<String, Object?> toJson() =>
      {'id': id, 'name': name, 'createdAt': createdAt.toUtc().toIso8601String(), 'w': width, 'h': height};

  static SavedSignature? tryParse(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'], w = j['w'], h = j['h'];
    if (id is! String || id.isEmpty || id.contains('/') || id.contains('..')) return null;
    if (w is! int || h is! int || w <= 0 || h <= 0) return null;
    return SavedSignature(
      id: id,
      name: name is String ? name : '',
      createdAt: (j['createdAt'] is String ? DateTime.tryParse(j['createdAt'] as String) : null)?.toLocal() ?? DateTime.now(),
      width: w,
      height: h,
    );
  }
}

/// Saved signatures: transparent PNGs in the app's private storage
/// (`<root>/signatures/<id>.png`) plus an index. Never leaves the phone
/// unless placed on a page that the user exports.
class SignatureStore extends ChangeNotifier {
  SignatureStore(Directory root) : dir = Directory('${root.path}/signatures');
  final Directory dir;
  final _lock = AsyncLock();
  static const _uuid = Uuid();

  File get _index => File('${dir.path}/index.json');
  File file(String id) => File('${dir.path}/$id.png');

  Future<List<SavedSignature>> list() async {
    try {
      if (!await _index.exists()) return const [];
      final j = jsonDecode(await _index.readAsString());
      if (j is! List) return const [];
      final out = <SavedSignature>[];
      for (final e in j) {
        final s = SavedSignature.tryParse(e);
        if (s != null && await file(s.id).exists()) out.add(s);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _write(List<SavedSignature> all) async {
    final tmp = File('${_index.path}.tmp');
    await tmp.writeAsString(jsonEncode(all.map((s) => s.toJson()).toList()), flush: true);
    await tmp.rename(_index.path);
  }

  /// Stores a transparent PNG. Returns the new signature.
  Future<Result<SavedSignature>> add(Uint8List png, String name) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر حفظ التوقيع.', () async {
            final size = pngSize(png);
            if (size == null) {
              throw const AppErrorException(AppError(ErrorCode.signatureInvalid, 'التوقيع فارغ أو غير صالح.'));
            }
            await dir.create(recursive: true);
            final sig = SavedSignature(
                id: _uuid.v4(), name: name.trim(), createdAt: DateTime.now(), width: size.$1, height: size.$2);
            final f = file(sig.id), tmp = File('${file(sig.id).path}.tmp');
            await tmp.writeAsBytes(png, flush: true);
            await tmp.rename(f.path);
            await _write([...await list(), sig]);
            notifyListeners();
            return sig;
          }));

  Future<Result<void>> delete(String id) => _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر حذف التوقيع.', () async {
        await _write((await list()).where((s) => s.id != id).toList());
        if (await file(id).exists()) await file(id).delete();
        notifyListeners();
      }));

  Future<Result<void>> rename(String id, String name) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر حفظ التوقيع.', () async {
            await _write([
              for (final s in await list())
                s.id == id ? SavedSignature(id: s.id, name: name.trim(), createdAt: s.createdAt, width: s.width, height: s.height) : s
            ]);
            notifyListeners();
          }));
}

(int, int)? pngSize(Uint8List png) {
  // IHDR: bytes 16..23 hold width and height (big endian).
  if (png.length < 24 || png[0] != 0x89 || png[1] != 0x50 || png[2] != 0x4E || png[3] != 0x47) return null;
  final bd = ByteData.sublistView(png);
  final w = bd.getUint32(16), h = bd.getUint32(20);
  if (w == 0 || h == 0 || w > 8000 || h > 8000) return null;
  return (w, h);
}

Future<Uint8List> signatureFromPhotoInIsolate(Uint8List photo) => Isolate.run(() => signatureFromPhoto(photo));

/// Lifts the ink of a signature photographed on paper: paper becomes
/// transparent, ink keeps its colour, the result is trimmed to the ink.
/// Throws [AppErrorException] when no ink is found.
Uint8List signatureFromPhoto(Uint8List photo) {
  var src = img.decodeImage(photo);
  if (src == null) throw const AppErrorException(AppError(ErrorCode.imageDecode, 'تعذّر قراءة الصورة.'));
  src = img.bakeOrientation(src);
  final longest = math.max(src.width, src.height);
  if (longest > 1600) {
    final s = 1600 / longest;
    src = img.copyResize(src, width: (src.width * s).round(), height: (src.height * s).round(), interpolation: img.Interpolation.average);
  }
  final w = src.width, h = src.height;
  final rgb = src.convert(numChannels: 3).getBytes(order: img.ChannelOrder.rgb);
  final luma = Uint8List(w * h);
  for (var i = 0; i < w * h; i++) {
    luma[i] = (rgb[i * 3] * 77 + rgb[i * 3 + 1] * 150 + rgb[i * 3 + 2] * 29) >> 8;
  }
  // Local paper brightness (coarse 32 px blocks, max-filtered) handles shadows.
  const block = 32;
  final bw = (w + block - 1) ~/ block, bh = (h + block - 1) ~/ block;
  final paper = Float64List(bw * bh);
  for (var by = 0; by < bh; by++) {
    for (var bx = 0; bx < bw; bx++) {
      final hist = List<int>.filled(256, 0);
      var n = 0;
      for (var y = by * block; y < math.min(h, (by + 1) * block); y++) {
        for (var x = bx * block; x < math.min(w, (bx + 1) * block); x++) {
          hist[luma[y * w + x]]++;
          n++;
        }
      }
      // 80th percentile = paper.
      var acc = 0, v = 255;
      for (var i = 0; i < 256; i++) {
        acc += hist[i];
        if (acc >= n * 0.8) {
          v = i;
          break;
        }
      }
      paper[by * bw + bx] = v.toDouble();
    }
  }
  final out = img.Image(width: w, height: h, numChannels: 4);
  var minX = w, minY = h, maxX = -1, maxY = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final bg = paper[(y ~/ block) * bw + (x ~/ block)];
      final diff = bg - luma[i];
      // Ink: clearly darker than its paper. Soft edge between 25 and 70.
      final a = ((diff - 25) / 45).clamp(0.0, 1.0);
      if (a <= 0) continue;
      final alpha = (a * 255).round();
      // Darken the ink a little so faint pens stay readable.
      int ink(int c) => (c * 0.7).round();
      out.setPixelRgba(x, y, ink(rgb[i * 3]), ink(rgb[i * 3 + 1]), ink(rgb[i * 3 + 2]), alpha);
      if (alpha > 128) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (maxX < 0 || (maxX - minX) < 10 || (maxY - minY) < 5) {
    throw const AppErrorException(AppError(ErrorCode.signatureInvalid, 'لم أجد توقيعاً واضحاً في الصورة.'));
  }
  final pad = math.max(4, ((maxX - minX) * 0.04).round());
  final x0 = math.max(0, minX - pad), y0 = math.max(0, minY - pad);
  final x1 = math.min(w - 1, maxX + pad), y1 = math.min(h - 1, maxY + pad);
  final cropped = img.copyCrop(out, x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1);
  return img.encodePng(cropped, level: 6);
}
