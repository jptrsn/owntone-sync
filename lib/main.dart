import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:audio_service/audio_service.dart';

import 'data/repositories/local_database_repository.dart';
import 'presentation/controllers/playback_controller.dart';
import 'presentation/providers/browse_provider.dart';
import 'presentation/providers/sync_provider.dart';
import 'presentation/providers/theme_preference.dart';
import 'presentation/screens/library_screen.dart';
import 'presentation/services/audio_handler.dart';
import 'presentation/services/playback_stats_recorder.dart';
import 'presentation/services/track_uri_resolver.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final audioHandler = await AudioService.init(
    builder: () => OwnToneAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.owntone.sync.channel.audio',
      androidNotificationChannelName: 'Audio playback',
      androidNotificationOngoing: true,
    ),
  );
  final dbRepo = LocalDatabaseRepository();
  final playbackController = PlaybackController(
    handler: audioHandler,
    resolver: TrackUriResolver(dbRepo: dbRepo),
    dbRepo: dbRepo,
  );
  // Records play/skip events straight into pending_events. Lives for the
  // process lifetime, like the handler.
  PlaybackStatsRecorder(
    mediaItem: audioHandler.mediaItem,
    playbackState: audioHandler.playbackState,
    durationStream: audioHandler.durationStream,
    position: AudioService.position,
    consumeUserInitiatedTransition: audioHandler.consumeUserInitiatedTransition,
    insertEvent: dbRepo.insertEvent,
  ).start();
  // A8: persist queue/state changes, and restore the previous session's
  // queue (paused) if one was persisted. The restore is deliberately NOT
  // awaited: a cold content-URI cache makes resolution slow, and it must not
  // block the first frame. The restored queue simply appears once ready.
  playbackController.start();
  unawaited(
    playbackController.restorePlaybackState().catchError((Object e) {
      debugPrint('[main] restorePlaybackState failed: $e');
    }),
  );
  // B8 (issue #28): read the theme preference before the first frame, so a
  // stored Dark/Light boots straight into that scheme (no system-default
  // flash). A corrupt stored VALUE cannot abort startup (it degrades to
  // system); the prefs channel read itself is a fast lookup — unlike the
  // A8 queue restore above, it is fine to await here.
  final themePreference = await ThemePreference.load();
  runApp(
    MyApp(
      playbackController: playbackController,
      themePreference: themePreference,
    ),
  );
}

/// Public composition root: wires the app-wide providers and hands the
/// screen tree to [OwntonePlayerApp], which owns the `MaterialApp` and the
/// theme wiring.
class MyApp extends StatelessWidget {
  final PlaybackController playbackController;
  final ThemePreference themePreference;

  const MyApp({
    super.key,
    required this.playbackController,
    required this.themePreference,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SyncProvider()),
        ChangeNotifierProvider(create: (_) => BrowseProvider()),
        Provider<PlaybackController>.value(value: playbackController),
        ChangeNotifierProvider<ThemePreference>.value(
          value: themePreference,
        ),
      ],
      child: const OwntonePlayerApp(),
    );
  }
}

/// The app shell: `MaterialApp` with both seed-derived schemes and
/// [themeMode] watching [ThemePreference] (B8). It lives below the
/// [MultiProvider] (via a [Consumer]) so a picker change rebuilds
/// [MaterialApp] and the scheme flips with no restart.
///
/// [home] is injectable for **widget tests, not decoration**: the theme
/// contract (stored mode → `Theme.of(context).brightness`, System following
/// a live platform flip) is testable against this REAL theme wiring — the
/// same MaterialApp the app runs — without [LibraryScreen]'s full provider
/// and database stack. Production passes no `home`.
class OwntonePlayerApp extends StatelessWidget {
  const OwntonePlayerApp({super.key, this.home = const LibraryScreen()});

  final Widget home;

  @override
  Widget build(BuildContext context) {
    return Consumer<ThemePreference>(
      builder: (context, preference, _) => MaterialApp(
        title: 'Owntone Player',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF37474F),
            brightness: Brightness.light,
            primary: const Color(0xFF37474F),
            secondary: const Color(0xFFF4511E),
            surface: Colors.white,
            onSurface: const Color(0xFF37474F),
          ),
          appBarTheme: const AppBarTheme(centerTitle: false, elevation: 0),
          cardTheme: CardThemeData(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          chipTheme: ChipThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF37474F),
            brightness: Brightness.dark,
            primary: const Color(0xFFB0BEC5),
            secondary: const Color(0xFFFF7043),
            surface: const Color(0xFF121212),
            onSurface: const Color(0xFFE0E0E0),
          ),
          appBarTheme: const AppBarTheme(centerTitle: false, elevation: 0),
          cardTheme: CardThemeData(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          chipTheme: ChipThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        themeMode: preference.mode,
        home: home,
      ),
    );
  }
}
