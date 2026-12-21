import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../l10n/tr.dart';

import '../../models/scan_document.dart';
import '../../services/preview.dart';

/// Professional colour & light controls with live preview.
class AdjustScreen extends StatefulWidget {
  const AdjustScreen({super.key, required this.original, required this.page});
  final Uint8List original;
  final ScanPage page;

  @override
  State<AdjustScreen> createState() => _AdjustScreenState();
}

class _AdjustScreenState extends State<AdjustScreen> {
  late Adjustments _a = widget.page.edits.adjust;
  late PageFilter _filter = widget.page.filter;
  PreviewImage? _preview;
  Timer? _debounce;
  int _seq = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _render);
  }

  Future<void> _render() async {
    final seq = ++_seq;
    setState(() => _busy = true);
    final p = await renderPreview(
      widget.original,
      filter: _filter,
      rotation: widget.page.rotation,
      edits: widget.page.edits.copyWith(adjust: _a),
      edge: 1000,
    );
    if (mounted && seq == _seq) {
      setState(() {
        _preview = p;
        _busy = false;
      });
    }
  }

  Future<void> _auto() async {
    final a = await suggestAdjustments(widget.original, widget.page.edits);
    if (!mounted) return;
    setState(() => _a = a);
    _render();
  }

  Widget _slider(String label, IconData icon, int value, int min, ValueChanged<int> set) => Row(children: [
        const SizedBox(width: 8),
        Icon(icon, size: 20, color: Colors.white70),
        SizedBox(width: 64, child: Text(label, style: const TextStyle(color: Colors.white))),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: min.toDouble(),
            max: 100,
            divisions: 100 - min,
            label: '$value',
            onChanged: (v) {
              setState(() => set(v.round()));
              _schedule();
            },
          ),
        ),
        SizedBox(width: 36, child: Text('$value', style: const TextStyle(color: Colors.white70))),
      ]);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('الألوان والإضاءة')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, (filter: _filter, adjust: _a)),
            child: Text(tr('تم'), style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: Stack(alignment: Alignment.center, children: [
            if (_preview != null)
              InteractiveViewer(child: Image.memory(_preview!.bytes, gaplessPlayback: true)),
            if (_busy) const Positioned(top: 8, child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
          ]),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (final f in PageFilter.values)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ChoiceChip(
                    label: Text(f.label),
                    selected: _filter == f,
                    onSelected: (_) {
                      setState(() => _filter = f);
                      _render();
                    },
                  ),
                ),
            ],
          ),
        ),
        _slider(tr('السطوع'), Icons.brightness_6, _a.brightness, -100, (v) => _a = _a.copyWith(brightness: v)),
        _slider(tr('التباين'), Icons.contrast, _a.contrast, -100, (v) => _a = _a.copyWith(contrast: v)),
        _slider(tr('الظلال'), Icons.wb_shade, _a.shadows, -100, (v) => _a = _a.copyWith(shadows: v)),
        _slider(tr('التشبّع'), Icons.palette_outlined, _a.saturation, -100, (v) => _a = _a.copyWith(saturation: v)),
        _slider(tr('الدفء'), Icons.thermostat, _a.warmth, -100, (v) => _a = _a.copyWith(warmth: v)),
        _slider(tr('الحدّة'), Icons.deblur, _a.sharpness, 0, (v) => _a = _a.copyWith(sharpness: v)),
        SafeArea(
          top: false,
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            TextButton.icon(onPressed: _auto, icon: Icon(Icons.auto_fix_high), label: Text(tr('تلقائي'))),
            TextButton.icon(
              onPressed: () {
                setState(() => _a = Adjustments.none);
                _render();
              },
              icon: const Icon(Icons.restart_alt),
              label: Text(tr('إعادة الضبط')),
            ),
          ]),
        ),
      ]),
    );
  }
}
