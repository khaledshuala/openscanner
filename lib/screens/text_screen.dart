import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../l10n/tr.dart';
import '../models/scan_document.dart';
import '../services/speech.dart';
import '../widgets/ui_helpers.dart';

/// Shows the recognised text of one page (or a whole document) with copy,
/// share and read-aloud.
class TextScreen extends StatefulWidget {
  const TextScreen({super.key, required this.doc, this.pageIndex});
  final ScanDocument doc;

  /// null = whole document.
  final int? pageIndex;

  @override
  State<TextScreen> createState() => _TextScreenState();
}

class _TextScreenState extends State<TextScreen> {
  final _speech = Speech();
  String? _text;
  AppError? _error;
  bool _speaking = false;
  int _done = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _speech.stop();
    super.dispose();
  }

  List<ScanPage> get _pages =>
      widget.pageIndex == null ? widget.doc.pages : [widget.doc.pages[widget.pageIndex!]];

  Future<void> _load() async {
    final ocr = AppServices.instance.ocr;
    final parts = <String>[];
    for (final p in _pages) {
      final r = await ocr.textOf(widget.doc.id, p);
      if (!mounted) return;
      switch (r) {
        case Ok(:final value):
          parts.add(_pages.length > 1
              ? '— ${tr('صفحة {n}', {'n': widget.doc.pages.indexOf(p) + 1})} —\n$value'
              : value);
        case Err(:final error):
          setState(() => _error = error);
          return;
      }
      setState(() => _done++);
    }
    setState(() => _text = parts.join('\n\n'));
  }

  Future<void> _toggleSpeak() async {
    if (_speaking) {
      await _speech.stop();
      setState(() => _speaking = false);
      return;
    }
    final t = _text;
    if (t == null || t.trim().isEmpty) return;
    setState(() => _speaking = true);
    await _speech.speak(t, onDone: () {
      if (mounted) setState(() => _speaking = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = _text;
    final rtl = t != null && Speech.guessLanguage(t) == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('النص المستخرج')),
        actions: [
          IconButton(
            tooltip: tr('قراءة بصوت'),
            icon: Icon(_speaking ? Icons.stop_circle_outlined : Icons.volume_up_outlined),
            onPressed: t == null ? null : _toggleSpeak,
          ),
          IconButton(
            tooltip: tr('نسخ'),
            icon: const Icon(Icons.copy),
            onPressed: t == null
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: t));
                    if (context.mounted) showInfo(context, tr('تم النسخ'));
                  },
          ),
          IconButton(
            tooltip: tr('مشاركة'),
            icon: const Icon(Icons.share),
            onPressed: t == null
                ? null
                : () => SharePlus.instance.share(ShareParams(text: t, subject: widget.doc.title)),
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(tr(_error!.message))))
          : t == null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(tr('جارٍ قراءة النص... {a} من {b}', {'a': _done, 'b': _pages.length})),
                  ]),
                )
              : t.trim().isEmpty
                  ? Center(child: Text(tr('لم يُعثر على نص في هذه الصفحة.')))
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Directionality(
                        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                        child: SelectableText(t, style: const TextStyle(fontSize: 16, height: 1.5)),
                      ),
                    ),
    );
  }
}
