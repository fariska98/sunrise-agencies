import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeProvider extends ChangeNotifier {
  ThemeProvider(this._prefs)
      : mode = ThemeMode.values.asNameMap()[_prefs.getString(_key)] ?? ThemeMode.light;

  static const _key = 'themeMode';
  final SharedPreferences _prefs;
  ThemeMode mode;

  bool isDark(BuildContext context) =>
      mode == ThemeMode.dark ||
      (mode == ThemeMode.system && MediaQuery.platformBrightnessOf(context) == Brightness.dark);

  void toggle(BuildContext context) {
    mode = isDark(context) ? ThemeMode.light : ThemeMode.dark;
    _prefs.setString(_key, mode.name);
    notifyListeners();
  }
}
