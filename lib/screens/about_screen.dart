import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../l10n/tr.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('حول OpenScanner'))),
      body: ListView(padding: EdgeInsets.all(20), children: [
        Text('OpenScanner ${AppServices.instance.version}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        SizedBox(height: 4),
        Text(tr('المطوّر: خالد أحمد'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        SizedBox(height: 8),
        Text(tr('ماسح مستندات مفتوح المصدر يعمل بالكامل على جهازك. لا حسابات، لا سحابة، لا إعلانات، لا تتبّع.')),
        SizedBox(height: 20),
        Text(tr('نصائح'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text(tr('• في الماسح الذكي: بعد التصوير اضغط «تنظيف» (رمز الممحاة) وامسح فوق العناصر المتداخلة أو البقع لإزالتها.')),
        Text(tr('• «ألوان سحرية» يزيل الظلال ويجعل الورقة بيضاء ويحافظ على الأختام والتواقيع الملونة.')),
        Text(tr('• «أبيض وأسود» يعطي نصاً حاداً وحجم ملف صغير، مثالي للطباعة والفاكس.')),
        Text(tr('• اسحب الصفحات من المقبض لتغيير ترتيبها.')),
        Text(tr('• داخل الصفحة: «قص» لتحريك الزوايا، «إزالة» لمسح العناصر المتداخلة والبقع، «ألوان» للإضاءة والتباين.')),
        Text(tr('• «حفظ / تحويل» يحفظ المستند بأي صيغة: PDF أو صور أو ZIP. ويمكنك استيراد ملف PDF وتحويله إلى صور.')),
        Text(tr('• اختر «حجم صغير» عند الإرسال بالإيميل.')),
        SizedBox(height: 20),
        Text(tr('الخصوصية'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text('${tr('كل المستندات محفوظة داخل مساحة التطبيق الخاصة على جهازك، ولا تخرج منه إلا عندما تشاركها أو تحفظها بنفسك.')} '
            '${tr('الاتصال بالإنترنت يُستخدم فقط لفحص التحديثات وتنزيلها.')}'),
        SizedBox(height: 20),
        Text(tr('الرخصة: MIT')),
        Text(tr('© 2026 خالد أحمد')),
      ]),
    );
  }
}
