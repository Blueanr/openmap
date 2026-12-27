import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo.dart';
import 'design.dart';
import 'preferences.dart';
import 'settings.dart';
import 'web_home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = Preferences(await SharedPreferences.getInstance());
  await prefs.load();
  runApp(OpenMap(prefs));
}

class OpenMap extends StatelessWidget {
  const OpenMap(this.prefs, {super.key});
  final Preferences prefs;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (context, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '择途',
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      themeMode: prefs.theme,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: Builder(
        builder: (context) {
          void settings() => pushPage(context, SettingsPage(prefs));
          void services() => pushPage(context, ServicesPage(prefs));
          final profile = prefs.current;
          if (profile != null) {
            return WebHome(
              key: ObjectKey(profile),
              profile: profile,
              media: prefs.media,
              onSettings: settings,
              onServices: services,
            );
          }
          return Demo(
            key: ValueKey(prefs.started),
            prefs: prefs,
            onSettings: settings,
            onServices: services,
          );
        },
      ),
    ),
  );
}
