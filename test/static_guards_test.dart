import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Static guards for architectural invariants: tests that fail if a
/// forbidden pattern reappears in the source. These catch what behavioural
/// unit tests cannot (a forbidden construction that "works").
void main() {
  late List<File> dartFilesInLib;

  setUp(() {
    dartFilesInLib = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  });

  /// Lines of [file] that are not whole-line comments, with 1-based numbers.
  /// Only whole-line comments are skipped: code is never hidden inside one,
  /// and string literals (e.g. content:// URIs) are left untouched.
  Iterable<(int, String)> codeLines(File file) sync* {
    final lines = file.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trimLeft().startsWith('//')) continue;
      yield (i + 1, line);
    }
  }

  List<String> findToken(List<File> files, String token) => [
    for (final file in files)
      for (final (lineNo, line) in codeLines(file))
        if (line.contains(token))
          '${file.path}:$lineNo: ${line.trim()}',
  ];

  test('no ConcatenatingAudioSource anywhere in lib/ (invariant 4: '
      'setAudioSources, not the deprecated ConcatenatingAudioSource)', () {
    expect(
      findToken(dartFilesInLib, 'ConcatenatingAudioSource'),
      isEmpty,
      reason: 'invariant 4 broken — ConcatenatingAudioSource reappeared',
    );
  });

  test('no FloatingActionButton anywhere in lib/ (invariant 17: on '
      'Flutter 3.41.7 a scaffold with a FAB suppresses ScaffoldMessenger '
      'snackbars — the A9 skipped-track notice)', () {
    expect(
      findToken(dartFilesInLib, 'FloatingActionButton'),
      isEmpty,
      reason: 'invariant 17 broken — a FloatingActionButton would '
          'suppress snackbars',
    );
  });

  test('no Dart-side parallel queue list in the handler or controller '
      '(invariant 3: the player owns the queue; it was reintroduced once as '
      '_backingQueue)', () {
    final files = [
      File('lib/presentation/services/audio_handler.dart'),
      File('lib/presentation/controllers/playback_controller.dart'),
    ];
    final violations = <String>[];
    for (final file in files) {
      for (final (lineNo, line) in codeLines(file)) {
        // A field declaration: the type starts the declaration (not a
        // parameter, which follows '(', and not a generic argument of
        // another type such as Stream<List<MediaItem>>), on a line that
        // declares/initialises a variable.
        for (final match
            in RegExp(r'List<(MediaItem|SyncedTrack)>').allMatches(line)) {
          final before = match.start > 0 ? line[match.start - 1] : ' ';
          if (before == '<' || before == '(') continue;
          if (line.contains(';') || line.contains('=')) {
            violations.add('${file.path}:$lineNo: ${line.trim()}');
          }
        }
      }
    }
    expect(violations, isEmpty,
        reason:
            'invariant 3 broken — a parallel Dart queue list reappeared:\n'
            '${violations.join('\n')}');
  });

  test('no `--` comment inside a CREATE TABLE string in '
      'database_helper.dart (SQLite stores CREATE TABLE text verbatim in '
      'sqlite_master, comments included — a comment inside the SQL is itself '
      'a fresh-vs-upgraded schema diff; see backlog check C)', () {
    final file = File('lib/data/database/database_helper.dart');
    final source = file.readAsStringSync();
    final violations = <String>[];
    final stringBlocks =
        RegExp("'''(?:[^']|'(?!''))*'''", dotAll: true).allMatches(source);
    for (final block in stringBlocks) {
      final sql = block.group(0)!;
      if (!sql.contains('CREATE TABLE')) continue;
      final offsetInBlock = sql.indexOf('--');
      if (offsetInBlock < 0) continue;
      // Map the hit back to a line number in the file.
      final startLine = source.substring(0, block.start).split('\n').length;
      final lineInBlock = sql.substring(0, offsetInBlock).split('\n').length;
      violations.add(
          '${file.path}:${startLine + lineInBlock - 1} (inside CREATE TABLE string)');
    }
    expect(violations, isEmpty,
        reason:
            'a `--` comment inside a CREATE TABLE string would show up as a '
            'schema diff against the migration path:\n'
            '${violations.join('\n')}');
  });

  test('SyncProvider.setServerUrl has exactly its two UI call sites and '
      'both are inside server_config_screen.dart (issue 13, new invariant '
      '58: discovery is never a save path; invariant 37 owns every save). '
      'The forbidden construction this catches is a discovery code path '
      '(scan panel, service, first-run buttons) reaching setServerUrl and '
      'bypassing the "Different server?" + Keep/Delete Files confirmations '
      'that guard the wipe; the only permitted occurrences are the two UI '
      'call sites in server_config_screen.dart and the provider '
      'definition + _initialize pref-load in sync_provider.dart.', () {
    final hits = findToken(dartFilesInLib, 'setServerUrl(');
    final byFile = <String, List<String>>{};
    for (final hit in hits) {
      final file = hit.split(':').first;
      (byFile[file] ??= <String>[]).add(hit);
    }
    expect(
      byFile.keys.toSet(),
      {
        'lib/presentation/screens/server_config_screen.dart',
        'lib/presentation/providers/sync_provider.dart',
      },
      reason: 'setServerUrl( reappeared outside its owners:\n$hits',
    );
    expect(
      byFile['lib/presentation/screens/server_config_screen.dart'],
      hasLength(2),
      reason: 'server_config_screen.dart must hold exactly the two UI '
          'save call sites (_saveUrl, _wipeAndSave):\n'
          '${byFile['lib/presentation/screens/server_config_screen.dart']}',
    );
    expect(
      byFile['lib/presentation/providers/sync_provider.dart'],
      hasLength(2),
      reason: 'sync_provider.dart must hold exactly the definition and '
          'the _initialize pref-load:\n'
          '${byFile['lib/presentation/providers/sync_provider.dart']}',
    );
  });

  test('the old app name "OwnTone Sync" is gone from lib/ (U4 settled '
      'decision 4: the app is "Owntone Player"). The name is release-facing '
      '— the launcher label, store metadata and site already carry the new '
      'name, so a revert in code would desync them. "OwnTone" alone is the '
      'server project\'s name and stays.', () {
    expect(
      findToken(dartFilesInLib, 'OwnTone Sync'),
      isEmpty,
      reason:
          'U4 rename reverted — "OwnTone Sync" reappeared in lib/',
    );
  });

  test('the vendored audio_service carries the reattachHandler fix '
      '(invariant 59: head-unit media keys die after the service is '
      're-created inside a live process; the fix is the vendored '
      'dependency_overrides + upstream ryanheise/audio_service#1177 applied '
      'to 0.18.19 under third_party/). Deleting the override while upstream '
      'is unfixed silently reintroduces GitHub #11.', () {
    // Whole-line matches only: a commented-out call must not satisfy the
    // guard (the negative control on 2026-11-29 proved contains() can).
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(
      RegExp(r'^dependency_overrides:$', multiLine: true).hasMatch(pubspec) &&
          RegExp(r'^\s+path: third_party/audio_service$', multiLine: true)
              .hasMatch(pubspec),
      isTrue,
      reason: 'invariant 59 broken — the audio_service dependency_override '
          'was removed while upstream PR #1177 is still unmerged',
    );
    final service = File(
      'third_party/audio_service/android/src/main/java/com/ryanheise/'
      'audioservice/AudioService.java',
    ).readAsStringSync();
    final onCreate = service.substring(service.indexOf('public void onCreate()'));
    final onCreateBody = onCreate.substring(0, onCreate.indexOf('\n    }') + 5);
    expect(
      RegExp(r'^\s*AudioServicePlugin\.reattachHandler\(\);$', multiLine: true)
          .hasMatch(onCreateBody),
      isTrue,
      reason: 'invariant 59 broken — AudioService.onCreate no longer calls '
          'reattachHandler() (unguarded call inside onCreate(), not in a '
          'comment)',
    );
    expect(
      onCreateBody.indexOf('super.onCreate();') >= 0 &&
          onCreateBody.indexOf('super.onCreate();') <
              onCreateBody.indexOf('AudioServicePlugin.reattachHandler();'),
      isTrue,
      reason: 'invariant 59 broken — reattachHandler() must run after '
          'super.onCreate() (the negative control of 2026-11-30 showed a '
          'relocated call still satisfied the guard otherwise)',
    );
    final plugin = File(
      'third_party/audio_service/android/src/main/java/com/ryanheise/'
      'audioservice/AudioServicePlugin.java',
    ).readAsStringSync();
    expect(
      RegExp(r'^\s*static void reattachHandler\(\) \{$', multiLine: true)
          .hasMatch(plugin),
      isTrue,
      reason: 'invariant 59 broken — AudioServicePlugin.reattachHandler() '
          'is gone',
    );
    // The signature alone is not the fix: a gutted body (or a "tidied" one
    // that drops the null guard) keeps the signature and the call site but
    // silently un-fixes #11 (or crashes cold starts). Negative controls
    // NC-3a/b of 2026-11-30 proved these two tamperings passed a
    // signature-only guard.
    expect(
      RegExp(
            r'^\s*if \(audioHandlerInterface != null\) '
            r'AudioService\.init\(audioHandlerInterface\);$',
            multiLine: true,
          ).hasMatch(plugin),
      isTrue,
      reason: 'invariant 59 broken — reattachHandler() body no longer '
          're-inits AudioService with the retained handler interface under '
          'its null guard',
    );
  });
}
