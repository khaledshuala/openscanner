import 'dart:io';

import 'package:material_ui/material_ui.dart';


/// FileImage whose cache identity includes a version, so a re-rendered page
/// (same path, new content) is not served stale from Flutter's image cache.
@immutable
class VersionedFileImage extends FileImage {
  const VersionedFileImage(super.file, this.version);
  final String version;

  @override
  bool operator ==(Object other) =>
      other is VersionedFileImage && other.file.path == file.path && other.version == version;

  @override
  int get hashCode => Object.hash(file.path, version);
}

class PageImage extends StatelessWidget {
  const PageImage({super.key, required this.file, required this.version, this.thumbWidth, this.fit = BoxFit.contain});

  final File file;
  final String version;
  final int? thumbWidth;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    ImageProvider provider = VersionedFileImage(file, version);
    if (thumbWidth != null) provider = ResizeImage(provider, width: thumbWidth);
    return Image(
      image: provider,
      fit: fit,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined, size: 40)),
    );
  }
}
