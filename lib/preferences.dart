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
    defaultValue: true,
  );
  final media = MediaPrefs();
  ThemeMode theme = ThemeMode.system;
  bool started = false;
  final profiles = <Provider, Profile>{};
  final _confirmed = <Provider>{};
  bool needsVectorConsent(Provider source) =>
      profiles.containsKey(source) && !_confirmed.contains(source);

  Profile? current;
  bool storageError = false;
  bool legacyRemoved = false;

  Future<void> load() async {
    theme =
        ThemeMode.values
            .where((m) => m.name == store.getString('theme'))
            .firstOrNull ??
        ThemeMode.system;
    started = store.getBool('started') ?? false;
    await media.load();
    profiles.clear();
    _confirmed.clear();
    current = null;
    storageError = false;
    legacyRemoved = false;
    if (!allowWeb) return;
    for (final provider in Provider.values) {
      try {
        final raw = await vault.read(key: provider.name);
        if (raw == null) continue;
        final record = jsonDecode(raw) as Map<String, dynamic>;
        // A 0.1 relay token is never a provider key, even if it has the
        // same shape. Remove only identified obsolete records.
        if (record['source'] == provider.name &&
            record['url'] is String &&
            record['token'] is String &&
            !record.containsKey('apiKey')) {
          await vault.delete(key: provider.name);
          legacyRemoved = true;
          if (store.getString('current') == provider.name) {
            await store.remove('current');
            await store.remove('started');
            started = false;
          }
          continue;
        }
        final p = Profile.decode(record);
        if (p.source != provider || p.enabled.isEmpty) {
          storageError = true;
          continue;
        }
        profiles[provider] = p;
        // Until 0.3, "map" meant a provider's static image. That permission
        // does not cover sending the visible region to a separate tile host.
        // Keep old keys in the vault for the edit screen, never auto-select.
        if (record['vectorConsent'] == true &&
            p.enabled.contains('map') &&
            p.enabled.length > 1) {
          _confirmed.add(provider);
        }
      } catch (_) {
        storageError = true;
      }
    }
    final selected = store.getString('current');
    current = profiles.values
        .where(
          (p) => p.source.name == selected && _confirmed.contains(p.source),
        )
        .firstOrNull;
    if (current == null && selected != null) started = false;
  }

  Future<void> select(Profile? p) async {
    if (p == null) {
      await store.remove('current');
    } else {
      if (!_confirmed.contains(p.source) || profiles[p.source] != p) {
        throw const ServiceError('permission');
      }
      await store.setString('current', p.source.name);
    }
    await store.setBool('started', true);
    started = true;
    current = p;
    notifyListeners();
  }

  Future<void> save(Profile p, {required bool vectorConsent}) async {
    if (!vectorConsent) throw const ServiceError('permission');
    if (!allowWeb ||
        !Profile.validKey(p.apiKey) ||
        !p.enabled.contains('map') ||
        p.enabled.length < 2 ||
        !p.enabled.every(const {'map', 'locate', 'search', 'plan'}.contains)) {
      throw const ServiceError('invalid');
    }
    await vault.write(
      key: p.source.name,
      value: jsonEncode({...p.encode(), 'vectorConsent': true}),
    );
    profiles[p.source] = p;
    _confirmed.add(p.source);
    legacyRemoved = false;
    await select(p);
  }

  Future<void> remove(Provider source) async {
    await vault.delete(key: source.name);
    profiles.remove(source);
    _confirmed.remove(source);
    if (current?.source == source) {
      await select(null);
      return;
    }
    if (store.getString('current') == source.name) {
      await store.remove('current');
      await store.remove('started');
    }
    notifyListeners();
  }

  Future<void> changeTheme(ThemeMode value) async {
    await store.setString('theme', value.name);
    theme = value;
    notifyListeners();
  }

  Future<void> reset() async {
    for (final source in Provider.values) {
      await vault.delete(key: source.name);
    }
    await media.reset();
    for (final key in ['theme', 'started', 'current']) {
      await store.remove(key);
    }
    profiles.clear();
    _confirmed.clear();
    current = null;
    storageError = false;
    legacyRemoved = false;
    theme = ThemeMode.system;
    started = false;
    notifyListeners();
  }
}
