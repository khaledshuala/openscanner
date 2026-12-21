import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../l10n/tr.dart';
import '../models/scan_document.dart';
import '../services/speech.dart';
import '../services/text_tools.dart';
import '../widgets/ui_helpers.dart';
import 'document_screen.dart';
import 'text_screen.dart';

class _Turn {
  _Turn.user(this.text)
      : isUser = true,
        hits = const [],
        facts = const [];
  _Turn.bot(this.text, this.hits, this.facts) : isUser = false;
  final bool isUser;
  final String text;
  final List<SearchHit> hits;
  final List<String> facts;
}

/// Document assistant: answers questions about your scans by searching the
/// recognised text on the phone (Arabic, English, German), pulling out dates,
/// amounts and contacts, and reading results aloud. Nothing leaves the phone.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _speech = Speech();
  final _turns = <_Turn>[];
  List<SearchDoc>? _corpus;
  Map<String, ScanDocument> _docs = {};
  bool _thinking = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _speech.stop();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    final s = AppServices.instance;
    await s.ocr.indexAll();
    final docs = (await s.store.listDocuments()).valueOrNull ?? const [];
    final corpus = await s.ocr.corpus();
    if (!mounted) return;
    setState(() {
      _docs = {for (final d in docs) d.id: d};
      _corpus = corpus;
    });
  }

  Future<void> _ask(String q) async {
    q = q.trim();
    if (q.isEmpty || _thinking) return;
    _input.clear();
    setState(() {
      _turns.add(_Turn.user(q));
      _thinking = true;
    });
    // Refresh text in case indexing finished meanwhile.
    final corpus = await AppServices.instance.ocr.corpus();
    final hits = search(q, corpus, limit: 6);
    final pq = parseQuery(q);
    final facts = <String>[];
    String answer;
    final norm = ' ${normalizeText(q)} ';
    final wantsFill = RegExp(r'(املا|املي|عبي|تعبيه|اكمل النموذج|fill|ausfuell|ausfuellen)').hasMatch(norm);
    if (wantsFill) {
      answer = tr('لتعبئة نموذج: افتح صفحته واضغط «تعبئة وتوقيع» ثم «تعبئة تلقائية». أستخدم «معلوماتي وتواقيعي» وأعرض عليك كل خانة لتراجعها قبل إضافتها.');
      if (hits.isNotEmpty) answer = '$answer\n${tr('وجدت {n} نتائج، الأقرب أولاً:', {'n': hits.length})}';
    } else if (hits.isEmpty) {
      answer = tr('لم أجد مستنداً يطابق سؤالك. جرّب كلمات أخرى، أو انتظر حتى تنتهي قراءة نصوص الصفحات.');
    } else {
      final top = hits.first;
      final title = top.doc.title;
      switch (pq.intent) {
        case QueryIntent.amount:
          facts.addAll(extractAmounts(top.doc.text));
          answer = facts.isEmpty
              ? tr('وجدت «{t}» لكن لم أجد فيه مبلغاً واضحاً.', {'t': title})
              : tr('في «{t}» وجدت هذه المبالغ:', {'t': title});
        case QueryIntent.date:
          facts.addAll(extractDates(top.doc.text).map((d) => d.raw));
          answer = facts.isEmpty
              ? tr('وجدت «{t}» لكن لم أجد فيه تاريخاً واضحاً.', {'t': title})
              : tr('في «{t}» وجدت هذه التواريخ:', {'t': title});
        case QueryIntent.contact:
          facts.addAll(extractContacts(top.doc.text));
          answer = facts.isEmpty
              ? tr('وجدت «{t}» لكن لم أجد فيه أرقاماً أو عناوين.', {'t': title})
              : tr('في «{t}» وجدت:', {'t': title});
        case QueryIntent.find:
          answer = hits.length == 1
              ? tr('وجدت مستنداً واحداً:')
              : tr('وجدت {n} نتائج، الأقرب أولاً:', {'n': hits.length});
      }
    }
    if (!mounted) return;
    setState(() {
      _corpus = corpus;
      _turns.add(_Turn.bot(answer, hits, facts));
      _thinking = false;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  Future<void> _openHit(SearchHit h, {bool text = false}) async {
    final d = _docs[h.doc.docId] ?? (await AppServices.instance.store.getDocument(h.doc.docId)).valueOrNull;
    if (d == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => text ? TextScreen(doc: d, pageIndex: h.doc.pageIndex) : DocumentScreen(docId: d.id),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ocr = AppServices.instance.ocr;
    return Scaffold(
      appBar: AppBar(title: Text(tr('المساعد'))),
      body: Column(children: [
        ListenableBuilder(
          listenable: ocr,
          builder: (_, _) => ocr.pendingPages == 0
              ? const SizedBox.shrink()
              : Material(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(children: [
                      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 12),
                      Expanded(child: Text(tr('جارٍ قراءة نصوص {n} صفحة في الخلفية...', {'n': ocr.pendingPages}))),
                    ]),
                  ),
                ),
        ),
        Expanded(
          child: _turns.isEmpty
              ? _Intro(onAsk: _ask, ready: _corpus != null)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  itemCount: _turns.length + (_thinking ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i == _turns.length) {
                      return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
                    }
                    final t = _turns[i];
                    return t.isUser ? _UserBubble(t.text) : _botBubble(context, t);
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _ask,
                  decoration: InputDecoration(
                    hintText: tr('اسأل عن مستنداتك... مثلاً: كم مبلغ فاتورة الكهرباء؟'),
                    border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(onPressed: () => _ask(_input.text), icon: const Icon(Icons.send)),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _botBubble(BuildContext context, _Turn t) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Card(
        color: scheme.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.text, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (t.facts.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in t.facts)
                  ActionChip(
                    label: Text(f),
                    avatar: const Icon(Icons.copy, size: 16),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: f));
                      if (context.mounted) showInfo(context, tr('تم النسخ'));
                    },
                  ),
              ]),
            ],
            for (final h in t.hits) ...[
              const Divider(),
              Text(
                '${h.doc.title} · ${tr('صفحة {n}', {'n': h.doc.pageIndex + 1})}',
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.bold),
              ),
              if (h.snippet.isNotEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(h.snippet)),
              Wrap(spacing: 4, children: [
                TextButton.icon(onPressed: () => _openHit(h), icon: const Icon(Icons.open_in_new, size: 18), label: Text(tr('فتح'))),
                TextButton.icon(
                    onPressed: () => _openHit(h, text: true),
                    icon: const Icon(Icons.article_outlined, size: 18),
                    label: Text(tr('النص'))),
                TextButton.icon(
                  onPressed: h.doc.text.isEmpty ? null : () => _speech.speak(h.doc.text),
                  icon: const Icon(Icons.volume_up_outlined, size: 18),
                  label: Text(tr('قراءة بصوت')),
                ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(padding: const EdgeInsets.all(12), child: Text(text)),
        ),
      );
}

class _Intro extends StatelessWidget {
  const _Intro({required this.onAsk, required this.ready});
  final void Function(String) onAsk;
  final bool ready;

  @override
  Widget build(BuildContext context) {
    final examples = [
      tr('أين فاتورة الكهرباء؟'),
      tr('كم مبلغ آخر فاتورة؟'),
      tr('متى موعد الطبيب؟'),
      tr('ما هو رقم IBAN في كشف البنك؟'),
    ];
    return ListView(padding: const EdgeInsets.all(24), children: [
      Icon(Icons.auto_awesome, size: 56, color: Theme.of(context).colorScheme.primary),
      const SizedBox(height: 12),
      Text(tr('اسألني عن أي شيء في مستنداتك'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(
        tr('أقرأ نصوص كل الصفحات بالعربية والإنجليزية والألمانية داخل هاتفك، وأبحث فيها، وأستخرج المبالغ والتواريخ والأرقام. لا شيء يخرج من الهاتف.'),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 20),
      if (!ready) const Center(child: CircularProgressIndicator()),
      for (final e in examples)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: OutlinedButton(onPressed: () => onAsk(e), child: Text(e)),
        ),
    ]);
  }
}
