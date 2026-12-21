import 'package:material_ui/material_ui.dart';

import '../app_services.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('حول OpenScanner')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text('OpenScanner ${AppServices.instance.version}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text('ماسح مستندات مفتوح المصدر يعمل بالكامل على جهازك. لا حسابات، لا سحابة، لا إعلانات، لا تتبّع.'),
        SizedBox(height: 20),
        Text('نصائح', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text('• في الماسح الذكي: بعد التصوير اضغط «تنظيف» (رمز الممحاة) وامسح بإصبعك فوق الأصابع أو البقع لإزالتها.'),
        Text('• «ألوان سحرية» يزيل الظلال ويجعل الورقة بيضاء ويحافظ على الأختام والتواقيع الملونة.'),
        Text('• «أبيض وأسود» يعطي نصاً حاداً وحجم ملف صغير، مثالي للطباعة والفاكس.'),
        Text('• اسحب الصفحات من المقبض لتغيير ترتيبها.'),
        Text('• داخل الصفحة: «قص» لتحريك الزوايا، «ممحاة» لمسح الأصابع والبقع، «ألوان» للإضاءة والتباين.'),
        Text('• «حفظ / تحويل» يحفظ المستند بأي صيغة: PDF أو صور أو ZIP. ويمكنك استيراد ملف PDF وتحويله إلى صور.'),
        Text('• اختر «حجم صغير» عند الإرسال بالإيميل.'),
        SizedBox(height: 20),
        Text('الخصوصية', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text('كل المستندات محفوظة داخل مساحة التطبيق الخاصة على جهازك، ولا تخرج منه إلا عندما تشاركها أو تحفظها بنفسك. '
            'الاتصال بالإنترنت يُستخدم فقط لفحص التحديثات وتنزيلها.'),
        SizedBox(height: 20),
        Text('الرخصة: MIT'),
      ]),
    );
  }
}
