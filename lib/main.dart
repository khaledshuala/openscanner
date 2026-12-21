import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;

import 'app_services.dart';
import 'l10n/tr.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppServices.init();
  runApp(const OpenScannerApp());
}

class OpenScannerApp extends StatelessWidget {
  const OpenScannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF1565C0);
    final settings = AppServices.instance.settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        Tr.lang = Tr.resolve(settings.language);
        return MaterialApp(
      key: ValueKey(Tr.lang), // rebuild every screen when the language changes
      themeMode: settings.themeMode,
      title: 'OpenScanner',
      debugShowCheckedModeBanner: false,
      locale: Locale(Tr.lang),
      supportedLocales: const [Locale('ar'), Locale('en'), Locale('de')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
      home: const HomeScreen(),
    );
      });
  }
}
