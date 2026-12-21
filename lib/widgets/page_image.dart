import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/scan_document.dart';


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

/// A page as the user sees it: the scan plus any filled-in form items.
class FilledPageImage extends StatefulWidget {
  const FilledPageImage(
      {super.key, required this.docId, required this.page, this.thumbWidth, this.fit = BoxFit.contain, this.extraVersion = ''});
  final String docId;
  final ScanPage page;
  final int? thumbWidth;
  final BoxFit fit;
  final String extraVersion;

  @override
  State<FilledPageImage> createState() => _FilledPageImageState();
}

class _FilledPageImageState extends State<FilledPageImage> {
  Future<File>? _filled;

  String get _key => '${widget.page.renderKey}_${widget.page.form.fingerprint}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FilledPageImage old) {
    super.didUpdateWidget(old);
    if (old.docId != widget.docId ||
        old.page.id != widget.page.id ||
        old.page.renderKey != widget.page.renderKey ||
        old.page.form != widget.page.form) {
      _load();
    }
  }

  void _load() {
    _filled = widget.page.form.isEmpty ? null : AppServices.instance.composer.displayFile(widget.docId, widget.page);
  }

  @override
  Widget build(BuildContext context) {
    final base = PageImage(
      file: AppServices.instance.store.outputFile(widget.docId, widget.page.id),
      version: '${widget.page.renderKey}${widget.extraVersion}',
      thumbWidth: widget.thumbWidth,
      fit: widget.fit,
    );
    final f = _filled;
    if (f == null) return base;
    return FutureBuilder<File>(
      future: f,
      builder: (_, snap) => snap.hasData
          ? PageImage(file: snap.data!, version: '$_key${widget.extraVersion}', thumbWidth: widget.thumbWidth, fit: widget.fit)
          : base,
    );
  }
}
