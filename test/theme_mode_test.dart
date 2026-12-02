import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:owntone_sync/main.dart';
import 'package:owntone_sync/presentation/controllers/playback_controller.dart';
import 'package:owntone_sync/presentation/providers/browse_provider.dart';
import 'package:owntone_sync/presentation/providers/sync_provider.dart';
import 'package:owntone_sync/presentation/providers/theme_preference.dart';
import 'package:owntone_sync/presentation/screens/settings_screen.dart';

import 'widget_test_helpers.dart';

/// B8 (issue #28): the theme preference — Light · Dark · Follow system.
///
/// Oracle is `Theme.of(context).brightness` inside the REAL app-shell
/// [OwntonePlayerApp] theme wiring (both seed-derived schemes from
/// `lib/main.dart`), driven only through persisted prefs and
/// `platformDispatcher`. No network, no database: the DB helpers in
/// `widget_test_helpers.dart` (`initWidgetTestDb` / `seedDetailScreens`)
/// are deliberately never called — the shell's `home` is a trivial probe,
/// and `SettingsScreen` needs no rows (harness constraints 1 and 2 in that
/// file's header).
///
/// Harness lessons (from the sibling implementation, owntone_remote #51):
/// * `MaterialApp` wraps the resolved theme in an `AnimatedTheme` (200 ms)
///   — a single `pump` reads a mid-lerp `Theme.of`, so EVERY read here is
///   preceded by `pumpAndSettle`.
/// * `TestPlatformDispatcher.platformBrightnessTestValue` does NOT dispatch
///   the change itself — `binding.handlePlatformBrightnessChanged()` must
///   be called or the System mode never re-skins.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const probeKey = ValueKey('theme-probe');

  /// Pumps the real app shell with a trivial `home`, so the theme contract
  /// is tested against the same `MaterialApp` the app runs — without
  /// [LibraryScreen]'s providers and database.
  ///
  /// The probe is deliberately NOT `const`: a canonicalised const instance
  /// is identical across re-pumps, and `Element.updateChild`'s identity
  /// check can pin the subtree to the first pump's widget instead of
  /// picking up the new [ThemePreference].
  Future<void> pumpThemeShell(WidgetTester tester) async {
    final preference = await ThemePreference.load();
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemePreference>.value(
        value: preference,
        child: OwntonePlayerApp(home: SizedBox.shrink(key: probeKey)),
      ),
    );
    // pumpAndSettle, not pump: the AnimatedTheme wrap (200 ms) must land
    // before Theme.of reports the resolved scheme.
    await tester.pumpAndSettle();
  }

  /// Pumps [SettingsScreen] as the shell's `home`, with the providers the
  /// screen (and its docked mini player) needs — the same provider set
  /// production [MyApp] installs.
  ///
  /// [storedPrefs] seeds the store via `setMockInitialValues` before the
  /// read (the sibling harness's approach). Omit it on a "relaunch" pump to
  /// keep the store as the previous tree left it. `mockAppChannels()` is
  /// only called when seeding (it resets the store to `{}` itself — calling
  /// it on a relaunch pump would wipe the value the tap just persisted).
  Future<void> pumpSettingsInShell(
    WidgetTester tester, {
    Map<String, Object>? storedPrefs,
    String tag = 'settings',
  }) async {
    if (storedPrefs != null) {
      mockAppChannels();
      SharedPreferences.setMockInitialValues(storedPrefs);
    }
    final preference = await ThemePreference.load();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SyncProvider>(create: (_) => SyncProvider()),
          ChangeNotifierProvider<BrowseProvider>(create: (_) => BrowseProvider()),
          Provider<PlaybackController>.value(value: makePlaybackController()),
          ChangeNotifierProvider<ThemePreference>.value(value: preference),
        ],
        child: OwntonePlayerApp(home: SettingsScreen(key: ValueKey('settings-$tag'))),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Live platform brightness flip — TestPlatformDispatcher does not
  /// dispatch the change callback by itself.
  Future<void> setPlatformBrightness(WidgetTester tester, Brightness brightness) async {
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    tester.binding.handlePlatformBrightnessChanged();
    await tester.pumpAndSettle();
  }

  Brightness brightnessAt(WidgetTester tester, Finder probe) =>
      Theme.of(tester.element(probe)).brightness;

  MaterialApp shellOf(WidgetTester tester) => tester.widget<MaterialApp>(find.byType(MaterialApp));

  group('ThemePreference (B8: persisted, read-validated listenable)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('B8 unset → default System', () async {
      final pref = await ThemePreference.load();
      expect(pref.mode, ThemeMode.system);
    });

    test('B8 save → fresh-instance reload survives a "kill/relaunch"', () async {
      final pref = await ThemePreference.load();
      await pref.setMode(ThemeMode.dark);
      expect((await ThemePreference.load()).mode, ThemeMode.dark);
      await (await ThemePreference.load()).setMode(ThemeMode.light);
      expect((await ThemePreference.load()).mode, ThemeMode.light);
    });

    test('B8 corrupt persisted value degrades to System, never a crash', () async {
      for (final junk in ['neon', '', 'LIGHT']) {
        SharedPreferences.setMockInitialValues({'theme_mode': junk});
        expect(
          (await ThemePreference.load()).mode,
          ThemeMode.system,
          reason: "stored '$junk' must read as System",
        );
      }
    });

    test('B8 wrongly-typed stored value degrades to System', () async {
      // An int under the key is exactly what `getString` would THROW on
      // (type 'int' is not a subtype of type 'String?') — the untyped
      // prefs.get read inside load() is what makes this a fallback, not a
      // crash.
      SharedPreferences.setMockInitialValues({'theme_mode': 7});
      expect((await ThemePreference.load()).mode, ThemeMode.system);
    });

    test('B8 setMode notifies once; a no-op re-set notifies zero extra', () async {
      final pref = await ThemePreference.load();
      var notifications = 0;
      pref.addListener(() => notifications++);

      await pref.setMode(ThemeMode.dark);
      expect(pref.mode, ThemeMode.dark);
      expect(notifications, 1);

      await pref.setMode(ThemeMode.dark);
      expect(notifications, 1, reason: 'unchanged mode must not rebuild');
    });
  });

  group('App-shell theme wiring (B8)', () {
    testWidgets('B8 stored Dark renders dark on a light platform; stored '
        'Light renders light', (tester) async {
      // Platform stays light, so dark here can ONLY come from the forced
      // scheme, never from system-follow.
      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      await pumpThemeShell(tester);
      expect(brightnessAt(tester, find.byKey(probeKey)), Brightness.dark);
      expect(shellOf(tester).themeMode, ThemeMode.dark);

      SharedPreferences.setMockInitialValues({'theme_mode': 'light'});
      await pumpThemeShell(tester);
      expect(brightnessAt(tester, find.byKey(probeKey)), Brightness.light);
    });

    testWidgets('B8 default System follows a platform brightness change '
        'live, while running (no restart)', (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      SharedPreferences.setMockInitialValues({});
      await pumpThemeShell(tester);
      expect(brightnessAt(tester, find.byKey(probeKey)), Brightness.light);

      await setPlatformBrightness(tester, Brightness.dark);
      expect(brightnessAt(tester, find.byKey(probeKey)), Brightness.dark);

      await setPlatformBrightness(tester, Brightness.light);
      expect(brightnessAt(tester, find.byKey(probeKey)), Brightness.light);
    });

    testWidgets('B8 corrupt stored value renders System — never a crash, '
        'never a forced scheme', (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      SharedPreferences.setMockInitialValues({'theme_mode': 'garbage!!'});
      await pumpThemeShell(tester); // no exception
      expect(brightnessAt(tester, find.byKey(probeKey)), Brightness.light);
      // It really is System (not forced light): the live flip moves it.
      await setPlatformBrightness(tester, Brightness.dark);
      expect(brightnessAt(tester, find.byKey(probeKey)), Brightness.dark);
    });

    testWidgets('B8 existing seed-derived schemes unchanged (same seed, '
        'same shipped overrides, dark theme present)', (tester) async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      await pumpThemeShell(tester);
      final app = shellOf(tester);
      expect(app.theme, isNotNull);
      expect(app.darkTheme, isNotNull);
      expect(app.darkTheme!.brightness, Brightness.dark);
      // The shipped overrides are the "unchanged" contract (issue #28:
      // "Both schemes stay as defined today") — pinning them here is what
      // a silent bespoke-palette swap would trip on.
      expect(app.theme!.colorScheme.primary, const Color(0xFF37474F));
      expect(app.darkTheme!.colorScheme.surface, const Color(0xFF121212));
      expect(app.darkTheme!.colorScheme.onSurface, const Color(0xFFE0E0E0));
    });
  });

  group('Settings theme picker (B8)', () {
    Finder segment(WidgetTester tester, String label) => find.descendant(
      of: find.byKey(const ValueKey('theme-mode-picker')),
      matching: find.text(label),
    );

    SegmentedButton<ThemeMode> picker(WidgetTester tester) =>
        tester.widget<SegmentedButton<ThemeMode>>(find.byKey(const ValueKey('theme-mode-picker')));

    testWidgets('B8 picker renders three segments, System selected by '
        'default', (tester) async {
      await pumpSettingsInShell(tester, storedPrefs: {});
      expect(picker(tester).segments.map((s) => s.value).toList(), [
        ThemeMode.light,
        ThemeMode.dark,
        ThemeMode.system,
      ]);
      expect(picker(tester).selected, {ThemeMode.system});
      expect(
        brightnessAt(tester, find.byType(SettingsScreen)),
        Brightness.light, // platform is light, mode is System
      );
    });

    testWidgets('B8 tapping Dark re-skins without restart; relaunch over '
        'the same prefs keeps Dark', (tester) async {
      await pumpSettingsInShell(tester, storedPrefs: {});

      // The picker sits below the fold in the 800x600 test viewport — a
      // raw tap on a not-laid-out segment is a silent miss (sibling's
      // about-entry lesson).
      await tester.ensureVisible(segment(tester, 'Dark'));
      await tester.pumpAndSettle();
      await tester.tap(segment(tester, 'Dark'));
      await tester.pumpAndSettle();

      expect(
        brightnessAt(tester, find.byType(SettingsScreen)),
        Brightness.dark,
        reason: 'same widget tree — no app restart happened',
      );
      expect(picker(tester).selected, {ThemeMode.dark});

      // "Kill/relaunch": a fresh tree (and fresh ThemePreference) over the
      // same mock SharedPreferences (no storedPrefs → store left as-is).
      await pumpSettingsInShell(tester, tag: 'relaunch');
      expect(brightnessAt(tester, find.byType(SettingsScreen)), Brightness.dark);
      expect(picker(tester).selected, {ThemeMode.dark});
    });

    testWidgets('B8 corrupt stored value: picker shows System and the app '
        'renders System', (tester) async {
      await pumpSettingsInShell(tester, storedPrefs: {'theme_mode': 'neon'});
      expect(picker(tester).selected, {ThemeMode.system});
      expect(
        brightnessAt(tester, find.byType(SettingsScreen)),
        Brightness.light, // System on the light test platform
      );
    });
  });
}
