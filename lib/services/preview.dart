import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/scan_document.dart';
import 'image_enhancer.dart';
import 'page_ops.dart';

class PreviewImage {
  const PreviewImage(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width, height;
  double get aspect => width / height;
}

/// Renders a reduced-size preview in a background isolate.
Future<PreviewImage> renderPreview(
  Uint8List original, {
  PageFilter filter = PageFilter.original,
  int rotation = 0,
  PageEdits edits = PageEdits.none,
  int edge = 1400,
}) =>
    Isolate.run(() {
      var image = ImageEnhancer.decodeRgb(original, edge);
      if (edits.crop != null) image = PageOps.warp(image, edits.crop!);
      image = PageOps.rotateFine(image, edits.angle);
      image = PageOps.erase(image, edits.strokes, edits.autoRemoveFingers);
      image = ImageEnhancer.applyFilter(image, filter);
      image = PageOps.adjust(image, edits.adjust);
      final turns = ((rotation % 4) + 4) % 4;
      if (turns != 0) image = img.copyRotate(image, angle: 90 * turns);
      return PreviewImage(img.encodeJpg(image, quality: 85), image.width, image.height);
    });

Future<CropQuad> detectQuad(Uint8List original) =>
    Isolate.run(() => PageOps.detectDocument(ImageEnhancer.decodeRgb(original, 1200)));

Future<Adjustments> suggestAdjustments(Uint8List original, PageEdits edits) => Isolate.run(() {
      var image = ImageEnhancer.decodeRgb(original, 800);
      if (edits.crop != null) image = PageOps.warp(image, edits.crop!);
      return PageOps.autoAdjust(image);
    });

/// Suggests a deskew angle for the cropped page.
Future<double> detectSkewAngle(Uint8List original, CropQuad? crop) => Isolate.run(() {
      var image = ImageEnhancer.decodeRgb(original, 1400);
      if (crop != null) image = PageOps.warp(image, crop);
      return PageOps.detectSkew(image);
    });
