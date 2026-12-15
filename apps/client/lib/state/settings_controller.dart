import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsController extends ChangeNotifier {
  SettingsController({SharedPreferencesAsync? prefs, this.persist = true})
    : _storeOverride = prefs;

  final SharedPreferencesAsync? _storeOverride;
  SharedPreferencesAsync? _prefs;
  final bool persist;
  ThemeMode themeMode = ThemeMode.system;
  String optimizationMode = 'balanced';

  SharedPreferencesAsync get _store =>
      _storeOverride ?? (_prefs ??= SharedPreferencesAsync());

  Future<void> load() async {
    if (!persist) return;
    try {
      final t = await _store.getString('nexus_theme_mode');
      final opt = await _store.getString('nexus_opt_mode');
      if (t == 'light') themeMode = ThemeMode.light;
      if (t == 'dark') themeMode = ThemeMode.dark;
      if (t == 'system') themeMode = ThemeMode.system;
      if (opt == 'fast' || opt == 'balanced' || opt == 'deep') {
        optimizationMode = opt!;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    if (!persist) return;
    try {
      await _store.setString('nexus_theme_mode', mode.name);
    } catch (_) {}
  }

  Future<void> setOptimizationMode(String mode) async {
    if (!['fast', 'balanced', 'deep'].contains(mode)) return;
    optimizationMode = mode;
    notifyListeners();
    if (!persist) return;
    try {
      await _store.setString('nexus_opt_mode', mode);
    } catch (_) {}
  }

  Future<void> reset() async {
    themeMode = ThemeMode.system;
    optimizationMode = 'balanced';
    notifyListeners();
    if (!persist) return;
    try {
      await _store.remove('nexus_theme_mode');
      await _store.remove('nexus_opt_mode');
    } catch (_) {}
  }
}
