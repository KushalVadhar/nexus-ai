import 'package:shared_preferences/shared_preferences.dart';

class HistoryStore {
  static const key = 'nexus.history.v1';
  final prefs = SharedPreferencesAsync();
  Future<String?> read() => prefs.getString(key);
  Future<void> write(String value) => prefs.setString(key, value);
}
