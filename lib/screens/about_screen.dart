import 'package:material_ui/material_ui.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const version = '1.0.0';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('حول OpenScanner')),
      body: ListView(padding: const EdgeInsets.all(20), children: const [
        Text('OpenScanner $version', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text('ماسح مستندات مفتوح المصدر يعمل بالكامل على جهازك. لا حسابات، لا سحابة، لا إعلانات، لا تتبّع.'),
        SizedBox(height: 20),
        Text('نصائح', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text('• في الماسح الذكي: بعد التصوير اضغط «تنظيف» (رمز الممحاة) وامسح بإصبعك فوق الأصابع أو البقع لإزالتها.'),
        Text('• «ألوان سحرية» يزيل الظلال ويجعل الورقة بيضاء ويحافظ على الأختام والتواقيع الملونة.'),
        Text('• «أبيض وأسود» يعطي نصاً حاداً وحجم ملف صغير، مثالي للطباعة والفاكس.'),
        Text('• اسحب الصفحات من المقبض لتغيير ترتيبها.'),
        Text('• اختر «حجم صغير» عند الإرسال بالإيميل.'),
        SizedBox(height: 20),
        Text('الخصوصية', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text('كل المستندات محفوظة داخل مساحة التطبيق الخاصة على جهازك، ولا تخرج منه إلا عندما تشاركها أو تحفظها بنفسك.'),
        SizedBox(height: 20),
        Text('الرخصة: MIT'),
      ]),
    );
  }
}
