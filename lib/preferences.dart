import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'personalization.dart';
import 'web_service.dart';

class Preferences extends ChangeNotifier {
  Preferences(this.store);
  final SharedPreferences store;
  static const vault = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  static const allowWeb = bool.fromEnvironment(
    'OPENMAP_WEB',
    defaultValue: false,
  );
  final media = MediaPrefs();
  ThemeMode theme = ThemeMode.system;
  bool started = false;
  final profiles = <Provider, Profile>{};
  Profile? current;
  bool storageError = false;

  Future<void> load() async {
    theme =
        ThemeMode.values
            .where((m) => m.name == store.getString('theme'))
            .firstOrNull ??
        ThemeMode.system;
    started = store.getBool('started') ?? false;
    await media.load();
    if (!allowWeb) return;
    for (final provider in Provider.values) {
      try {
        final raw = await vault.read(key: provider.name);
        if (raw == null) continue;
        final p = Profile.decode(jsonDecode(raw));
        if (p.source == provider && Profile.validUrl(p.url)) {
          profiles[provider] = p;
        }
      } catch (_) {
        storageError = true;
      }
    }
    current = profiles.values
        .where((p) => p.source.name == store.getString('current'))
        .firstOrNull;
    if (current == null && store.getString('current') != null) started = false;
  }

  Future<void> select(Profile? p) async {
    if (p == null) {
      await store.remove('current');
    } else {
      await store.setString('current', p.source.name);
    }
    await store.setBool('started', true);
    started = true;
    current = p;
    notifyListeners();
  }

  Future<void> save(Profile p) async {
    await vault.write(key: p.source.name, value: jsonEncode(p.encode()));
    profiles[p.source] = p;
    await select(p);
  }

  Future<void> remove(Provider source) async {
    await vault.delete(key: source.name);
    profiles.remove(source);
    if (current?.source == source) await select(null);
    notifyListeners();
  }

  Future<void> changeTheme(ThemeMode value) async {
    await store.setString('theme', value.name);
    theme = value;
    notifyListeners();
  }

  Future<void> reset() async {
    if (allowWeb) {
      for (final source in Provider.values) {
        await vault.delete(key: source.name);
      }
    }
    await media.reset();
    for (final key in ['theme', 'started', 'current']) {
      await store.remove(key);
    }
    profiles.clear();
    current = null;
    storageError = false;
    theme = ThemeMode.system;
    started = false;
    notifyListeners();
  }
}
