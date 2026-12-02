import 'package:flutter/foundation.dart' show ChangeNotifier, debugPrint;
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// The user's theme preference (B8, issue #28): Light · Dark · Follow
/// system.
///
/// A [ChangeNotifier] because `MaterialApp.themeMode` needs a rebuild on
/// change and the persisted value alone is not listenable — the same
/// ChangeNotifier-provider pattern as SyncProvider. The key is snake_case
/// (`theme_mode`) like every other key in this repo's
/// SharedPreferences usage (`server_url`, `delete_orphaned_files`).
class ThemePreference extends ChangeNotifier {
  static const _modeKey = 'theme_mode';

  ThemePreference._(this._prefs, this._mode);

  final SharedPreferences _prefs;
  ThemeMode _mode;

  ThemeMode get mode => _mode;

  /// Reads and validates the persisted value. Awaited by `main()` before
  /// `runApp`, so the first frame already uses the stored scheme — no
  /// light-then-dark flash on a cold start. A corrupt stored value cannot
  /// abort startup; the `getInstance()` channel read itself is a fast prefs
  /// lookup, acceptable to await pre-frame (unlike the A8 queue restore).
  static Future<ThemePreference> load() async {
    final prefs = await SharedPreferences.getInstance();
    return ThemePreference._(prefs, _read(prefs));
  }

  /// Read-validate: unknown, wrong-case, empty or wrongly-typed stored
  /// values degrade to [ThemeMode.system], never a crash (B8 acceptance).
  ///
  /// The read is deliberately UNTYPED (`prefs.get`, not `getString`):
  /// `getString` THROWS (TypeError on its `as String?` cast) on a value
  /// stored under the key with the wrong type (e.g. an int), which would
  /// make "corrupt → system, never a crash" false. The untyped read hands
  /// the raw value to the switch, whose `default` catches everything
  /// non-conforming.
  static ThemeMode _read(SharedPreferences prefs) {
    switch (prefs.get(_modeKey)) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  /// Optimistic — deliberately NOT the SyncProvider idiom (those setters
  /// persist, then notify): here the scheme flip must not be gated on the
  /// disk write, so notify happens first and a FAILED write rolls the mode
  /// back rather than letting UI and storage drift apart. A no-op when the
  /// mode is unchanged, so a re-selection does not cause a rebuild storm.
  Future<void> setMode(ThemeMode mode) async {
    if (mode == _mode) return;
    final previous = _mode;
    _mode = mode;
    notifyListeners();
    try {
      await _prefs.setString(_modeKey, mode.name);
    } catch (e) {
      _mode = previous;
      notifyListeners();
      debugPrint('[ThemePreference] persist failed, reverted: $e');
    }
  }
}
