import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../l10n/tr.dart';
import '../../services/profile.dart';
import '../../services/signature_store.dart';
import '../../widgets/ui_helpers.dart';
import 'signature_pad_screen.dart';

/// "My details & signatures": what the assistant uses to fill forms.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _s = AppServices.instance;
  late final Map<ProfileField, TextEditingController> _c = {
    for (final f in ProfileField.values) f: TextEditingController(text: _s.profile.current[f] ?? ''),
  };
  List<SavedSignature> _sigs = const [];
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _loadSigs();
    for (final c in _c.values) {
      c.addListener(() {
        if (!_dirty) setState(() => _dirty = true);
      });
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadSigs() async {
    final l = await _s.signatures.list();
    if (mounted) setState(() => _sigs = l);
  }

  Profile get _profile => Profile({for (final e in _c.entries) e.key: e.value.text});

  Future<void> _save() async {
    await _s.profile.save(_profile);
    if (!mounted) return;
    setState(() => _dirty = false);
    showInfo(context, tr('تم الحفظ'));
  }

  Future<void> _suggest() async {
    final suggestions = await withProgress(context, tr('أبحث في مستنداتك...'), () async {
      return suggestProfile(await _s.ocr.corpus());
    });
    if (!mounted) return;
    if (suggestions.isEmpty) {
      showInfo(context, tr('لم أجد معلومات شخصية واضحة في مستنداتك بعد. انتظر حتى تنتهي قراءة النصوص أو أدخلها يدوياً.'));
      return;
    }
    // Pre-select the top suggestion of each empty field.
    final picked = <ProfileSuggestion>{};
    final seen = <ProfileField>{};
    for (final s in suggestions) {
      if (_c[s.field]!.text.trim().isEmpty && seen.add(s.field)) picked.add(s);
    }
    final chosen = await showModalBottomSheet<Set<ProfileSuggestion>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          builder: (_, scroll) => Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(tr('وجدت هذه المعلومات في مستنداتك. اختر الصحيح منها فقط.'),
                  style: Theme.of(ctx).textTheme.titleSmall),
            ),
            Expanded(
              child: ListView(controller: scroll, children: [
                for (final s in suggestions)
                  CheckboxListTile(
                    value: picked.contains(s),
                    onChanged: (v) => set(() {
                      if (v == true) {
                        picked.removeWhere((p) => p.field == s.field);
                        picked.add(s);
                      } else {
                        picked.remove(s);
                      }
                    }),
                    title: Text(s.value, textDirection: TextDirection.ltr, textAlign: TextAlign.start),
                    subtitle: Text('${tr(s.field.arLabel)} · ${s.sources.take(2).join('، ')}'),
                  ),
              ]),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء')))),
                  const SizedBox(width: 12),
                  Expanded(
                      child: FilledButton(onPressed: () => Navigator.pop(ctx, picked), child: Text(tr('استخدام المحدد')))),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    for (final s in chosen) {
      _c[s.field]!.text = s.value;
    }
    await _save();
  }

  Future<void> _newSignature() async {
    final r = await Navigator.of(context).push<SavedSignature>(MaterialPageRoute(builder: (_) => const SignaturePadScreen()));
    if (r != null) await _loadSigs();
  }

  Future<void> _deleteSignature(SavedSignature s) async {
    if (!await confirm(context, tr('حذف هذا التوقيع؟ سيختفي من الصفحات التي وُضع عليها.'))) return;
    await _s.signatures.delete(s.id);
    _s.composer.forget(s.id);
    await _loadSigs();
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<ProfileField>>{
      'الاسم': [ProfileField.firstName, ProfileField.lastName, ProfileField.birthDate, ProfileField.birthPlace, ProfileField.nationality],
      'العنوان': [ProfileField.street, ProfileField.houseNumber, ProfileField.postalCode, ProfileField.city],
      'التواصل': [ProfileField.phone, ProfileField.email],
      'البنك والأرقام الرسمية': [
        ProfileField.iban,
        ProfileField.bic,
        ProfileField.bank,
        ProfileField.taxId,
        ProfileField.socialInsurance,
        ProfileField.healthInsurer
      ],
    };
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _save();
        if (context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('معلوماتي وتواقيعي')),
          actions: [TextButton(onPressed: _dirty ? _save : null, child: Text(tr('حفظ')))],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text(tr('تُستخدم هذه المعلومات لتعبئة النماذج تلقائياً، وتبقى على هاتفك فقط.'),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.auto_awesome),
            label: Text(tr('اقتراح من مستنداتي')),
            onPressed: _suggest,
          ),
          for (final g in groups.entries) ...[
            const SizedBox(height: 20),
            Text(tr(g.key), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final f in g.value)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: _c[f],
                  keyboardType: switch (f) {
                    ProfileField.phone => TextInputType.phone,
                    ProfileField.email => TextInputType.emailAddress,
                    _ => TextInputType.text,
                  },
                  decoration: InputDecoration(labelText: tr(f.arLabel), border: const OutlineInputBorder(), isDense: true),
                ),
              ),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: Text(tr('التواقيع المحفوظة'), style: Theme.of(context).textTheme.titleMedium)),
            TextButton.icon(icon: const Icon(Icons.add), label: Text(tr('توقيع جديد')), onPressed: _newSignature),
          ]),
          if (_sigs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(tr('لا توجد تواقيع بعد.')),
            ),
          for (final s in _sigs)
            Card(
              child: ListTile(
                leading: Container(
                  width: 90,
                  height: 44,
                  color: Colors.white,
                  child: Image.file(_s.signatures.file(s.id), fit: BoxFit.contain),
                ),
                title: Text(s.name.isEmpty ? tr('توقيع') : s.name),
                trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _deleteSignature(s)),
                onTap: () async {
                  final n = await askText(context, title: tr('اسم التوقيع'), initial: s.name);
                  if (n != null && n.trim().isNotEmpty) {
                    await _s.signatures.rename(s.id, n);
                    await _loadSigs();
                  }
                },
              ),
            ),
        ]),
      ),
    );
  }
}
