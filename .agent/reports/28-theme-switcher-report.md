# Issue #28 — Light/Dark/System theme switcher — builder + device report

PHASE 1 (issue #28 unit, run 2026-12-02): COMPLETE

Branch: `fix/issue-28-theme-switcher` off `develop`. Implementation delegated to a
builder subagent (audited line-by-line by the orchestrator); gates re-run by the
orchestrator; device verification performed by the orchestrator on the **user-authorized
Pixel 6** (`25071FDF600953`) — user instruction 2026-12-02 supersedes invariant 42's
AVD-only default for this run.

## SUMMARY

`ThemePreference` (new `ChangeNotifier`, `lib/presentation/providers/theme_preference.dart`)
persists the choice under prefs key `theme_mode` with an **untyped** `prefs.get` read —
`getString` THROWS on a wrongly-typed stored value, so the untyped read + `switch` default
is what makes "corrupt → System, never a crash" true. `main()` awaits `ThemePreference.load()`
before `runApp` (stored scheme on the first frame, no light-then-dark flash). The
`MaterialApp` moved from `MyApp._buildApp` into a new `OwntonePlayerApp` shell whose `home`
is injectable **for widget tests, not decoration** (verification-protocol §4: the theme
contract is asserted against the real `MaterialApp`, not a replica), with `themeMode` fed by
`Consumer<ThemePreference>`. Both seed-derived schemes (`0xFF37474F`, shipped overrides)
byte-for-byte unchanged. Settings gains an M3 `SegmentedButton<ThemeMode>`
(`ValueKey('theme-mode-picker')`, Light/Dark/System) between Schedule and About. All 11
`Colors.grey[300..600]` sites on the issue's paths are scheme-derived
(text/captions → `onSurfaceVariant`, handle/slider track → `outlineVariant`, artwork
placeholder fill → `surfaceContainerHighest`). Spec: **B8 — Theme preference (P2)** under
Epic B. Tests: `test/theme_mode_test.dart`, 12 B8-cited cases, no network, no DB.

## GO/NO-GO CHECK

  What it was: the issue's acceptance list, on-device — three modes render the correct
  brightness; default System; survives kill/relaunch; System follows a live platform
  flip; corrupt value degrades to System without a crash.
  Did you run it: YES
  What you observed: every item, on the Pixel 6, by hand — see OBSERVED.

## OBSERVED — things I did and saw, on the Pixel 6, by hand

Evidence channels: `adb exec-out screencap` + PIL luma/ink statistics (no image input on
this model — quantitative channel), `uiautomator dump` content-desc/selected/bounds,
`run-as` prefs inspection, `flutter run` console (attached until first force-stop) +
`logcat` (including `-b crash`) after. Harness pre-check passed before any negative
result: uiautomator listed live content-descs on the home screen (Library, tabs, Brass,
mini-player Play/Next).

- Boot after `flutter run` install (v0.3.4+23 → 0.3.5+24 debug upgrade, data preserved),
  platform light (`ui_night_mode=1`) → Library renders **light** (mean luma 250.6,
  light% 98.2), no runtime errors.
- Drawer → **Settings** → Theme section renders between Schedule and About: content-descs
  `Light`, `Dark`, `System`, all clickable, **`selected="true"` on System only** — the
  default with no stored value.
- Tap **Dark** → **same live tree** re-skinns without restart: mean luma **250.6 → 23.5**
  (dark% 96.9); picker `selected` moves to Dark.
- `am force-stop` + `am start` (kill/relaunch) → still **dark** (mean 20.7, dark% 98.6);
  `run-as` shows `flutter.theme_mode=dark` in
  `/data/data/dev.educoder.owntone_sync/shared_prefs/FlutterSharedPreferences.xml`.
- Settings → tap **System** → light again (mean 249.6, platform is light); picker System
  selected. `cmd uimode night yes` (app foregrounded, **no restart**) → app follows
  **live**: mean 22.5 (dark% 97.7). `cmd uimode night no` → live light 249.6. Picker
  still shows System selected (platform flip did not clobber the choice).
- Corrupt pref: `run-as sed` set `flutter.theme_mode=neon!!` → cold boot: process alive
  (pid 25455), renders System-on-light (mean 251.2), Settings shows **System** selected,
  crash buffer empty, `E/flutter` count 0 in both channels.
- Dark legibility of every swept path I could reach (region ink = glyph pixels deviating
  from local background; dark surface ≈ luma 18):
  - Settings Theme caption / About row: glyph range max **224**.
  - Library artwork placeholder (`AlbumArtTile` fill + icon): range [18, **224**], ink 7.8%.
  - Now Playing sheet (opened from the restored paused mini player — **no playback action
    taken**): origin line "Playing from Brass" range max **198**; title/artist/album block
    (album line swept) range max **224**; slider **inactive track renders as a solid
    luma-70 band against surface 18** full-width, thumb 187 (pre-change `grey[300]`≈
    near-invisible on dark).
  - Sync screen (server offline): "35 playback events waiting to sync" line + queue icon
    range max **198**, ink 7.3%.
- Teardown: test pref key removed (`grep -c theme_mode` = 0), `ui_night_mode` restored to
  1 (no), no `E/flutter` entries at session end.

## NOT VERIFIED — implemented but not exercised, and why

- `sync_screen.dart` offline-italic playlist title/subtitle (cached-list `live == false`
  state): could not be induced while the DB still lists playlists; the substitutions are
  the identical token (`onSurfaceVariant`) as the adjacent lines that ARE device-verified.
- Light-mode appearance diff of the placeholder fill (`surfaceContainerHighest`) and the
  two `outlineVariant` sites vs the old greys: judged by token semantics + code review
  (M3 placeholder/track tokens sit at light grey in light schemes); no before/after pixel
  comparison of the pre-change build.
- Live System-follow while a route transition is mid-flight (follows settled state only).
- `setMode` persist-failure rollback (added in the review round): the in-memory
  mock store cannot make `setString` throw, so no test or device run exercises it;
  correctness is by inspection only.
- Kotlin gates: N/A — `android/` untouched (`git diff develop...HEAD --stat` has no
  android/ paths).

## DEVIATIONS — from the issue text and the standing rules, recorded

- **Physical-device verification on the user's Pixel 6**, superseding
  invariant 42's "never install on it, never drive it" rule and its
  say-BLOCKED instruction: the user explicitly instructed, in the session
  request of 2026-12-02, "test it on the pixel 6 attached to this device",
  and the plan (including this residual) was confirmed with them at scope
  check before any device contact. Consequence recorded here: a **debug
  build of this branch (0.3.5+24) is left installed** on the phone as the
  tested artifact (data-preserving upgrade of their existing 0.3.4+23
  debug build); test prefs added during the run were removed at teardown
  (`theme_mode` key count 0, `ui_night_mode` restored to 1).
- `dart format` (SDK 3.13 tall-style) rewrites ~150 unrelated lines per file; NOT run
  across the tree. New/changed lines hand-formatted in the surrounding style, new files
  format-clean at the repo's effective width 100.
- `test/widget_test_helpers.dart` `pumpScreen` gained the `ThemePreference` provider
  (additive only): SettingsScreen now watches it, so every `pumpScreen` consumer would
  otherwise throw. Existing test bodies/assertions untouched; `static_guards_test.dart`
  untouched and green.
- Artwork placeholder fill uses `surfaceContainerHighest` (a background fill site —
  `onSurfaceVariant` as a fill would darken light mode); the brief's "e.g." allowed
  judgment per site.
- "Schemes unchanged" test pins the **shipped overrides** (`0xFF37474F` / `0xFF121212` /
  `0xFFE0E0E0`) rather than the sibling's `fromSeed` equality — this repo's schemes carry
  explicit overrides, so a fromSeed comparison could never hold here.
- `pubspec.lock` drifts (matcher/meta) on every `flutter pub get` in this environment —
  reverted, not part of this change.

## BUILD (re-run by the orchestrator on the final tree)

`flutter analyze`:

```
   info • 'onReorder' is deprecated ... • lib/presentation/widgets/queue_sheet.dart:160:27 • deprecated_member_use

1 issue found. (ran in 3.3s)
```

(sole entry = pre-existing baseline info, identical on pristine develop; **0 errors, 0 warnings**)

`flutter test`:

```
00:12 +218: All tests passed!
```

(baseline 206 → **+12**, all B8-cited in `test/theme_mode_test.dart`)

`flutter build apk --debug`:

```
✓ Built build/app/outputs/flutter-apk/app-debug.apk
```

(builder run; additionally the device install went through Gradle `assembleDebug` on this
exact tree via `flutter run`).

## REVIEW ROUND (2026-12-02)

Two independent subagent reviewers (correctness+tests / design+conventions) on
`fdc1838`: both **approve-with-nits**, 0 blockers, 0 majors, gates reproduced
identically (analyze baseline-only, 218 green, debug APK ✓). All minors/nits
implemented:

- Invariant 60 corrected ×3 (per the file's own stop-and-say-so rule): the
  platform-brightness-dispatch claim was FALSE on the current SDK (flutter_test
  `TestPlatformDispatcher` does dispatch; the explicit call is now recorded as
  version-portable belt-and-braces), `ClassCastException` → `TypeError` (Dart
  has no Java exception types), and the §4 over-claim ("forbids a replica
  MaterialApp") reworded to §4's actual wording, noting why `pumpScreen`'s
  replica stays valid.
- Two false convention claims in comments dropped: `setMode` "mirrors
  SyncProvider" (SyncProvider setters persist-then-notify — the optimistic
  order here is now stated as a deliberate deviation, with the same rationale),
  and the slider/handle comments now say they DEVIATE from Flutter's own M3
  defaults (`surfaceContainerHighest` / `onSurfaceVariant@0.4`) rather than
  claiming to be them.
- `main()`'s "can never block startup" softened to what is actually true
  (corrupt VALUE can't abort; the channel read is a fast await, unlike the
  A8 restore).
- `setMode` now ROLLS BACK the optimistic flip if `setString` throws
  (previously a failed write left UI and storage desynced, error swallowed by
  the call site's `unawaited`). This rollback path is untestable with the
  in-memory mock store (`setValue` never fails) → **NOT VERIFIED** beyond
  review; added on reviewer evidence (fact: notify-before-write + swallowed
  rejection).
- `SegmentedButton` wrapped in `Consumer<ThemePreference>` to match the two
  `Consumer<SyncProvider>` rows above it.
- Provider-list triplication fixed: new `appProviders()` helper in
  `widget_test_helpers.dart` is the single list; `pumpScreen` and
  `theme_mode_test.dart`'s shell pump both build from it.
- Stale harness comment repointed (`MyApp._buildApp` no longer exists →
  `OwntonePlayerApp`); broken doc refs (`[SyncProvider]`, `[LibraryScreen]`,
  `[MyApp]`) de-bracketed; two awkward `Theme.of(\n context,\n)` wraps
  collapsed to house width.
- B8 spec token bullet extended (fills → `surfaceContainerHighest`, don't
  "conform" a fill to a text token); residual greys off the issue's paths
  (history_screen, library empty state, star_rating) recorded in
  `.agent/backlog.md` rather than fixed (issue scoped them out).
- This report: PHASE status line added (protocol §6 template); the
  physical-Pixel-6 authorization moved to the FRONT of DEVIATIONS (protocol §5).

## VERIFICATION ROUND (2026-12-02, d2ab6f5)

The review round's Flutter claims were independently verified (user
instruction): via **docs-mcp** (`flutter_api`) where indexed — MaterialApp
wraps `AnimatedTheme` (`themeAnimationDuration = kThemeAnimationDuration`),
`themeMode` defaults to `ThemeMode.system` ✓ — and via the **local Flutter
3.47.9 SDK source** where the index has no page (TestPlatformDispatcher,
SliderThemeData: `read_page` → not in store; the SDK tree the gates compile
against is the stronger instrument anyway):

- `flutter_test/src/window.dart:371-374` — the `platformBrightnessTestValue`
  setter fires `onPlatformBrightnessChanged?.call()`: invariant 60's
  corrected belt-and-braces framing is TRUE.
- `material/slider.dart:2204` — `_SliderDefaultsM3.inactiveTrackColor =>
  _colors.surfaceContainerHighest` (+ doc at :452): the slider comment's
  deviation claim is TRUE.
- `material/bottom_sheet.dart:1505` — the handle default resolves to PLAIN
  `onSurfaceVariant`; the '@0.4' alpha exists only in Flutter's own doc
  text (:136) — our comment was corrected to match the code, not the doc.
- Re-review nit 1 fixed: `pumpScreen`'s doc block restored to its true
  owner (appProviders had absorbed its `[ready]`/`[syncProvider]` refs).
- Re-review nit 2 (double `setString` failure rollback corner) left as
  recorded: needs two interleaved failing channel writes; mock cannot
  trigger; single failure always ends consistent.

Gates after the round: analyze = baseline info only; `flutter test` 218/218.

## UNKNOWN — behaviour I could not explain

- none outstanding. (First screencap was 100% black — explained and verified:
  `mWakefulness=Dozing`; wake+dismiss before capture. prefs live under `shared_prefs/`,
  not `shared_preferences/` — my wrong path was the harness, caught before any negative
  claim; and a sed anchored on `>dark<` silently matched nothing after the System tap had
  already persisted `system` — value confirmed before re-anchoring.)

## Residual state / notes

- The Pixel 6 now runs the **branch debug build** (0.3.5+24, debug keystore, upgrade of
  the user's 0.3.4+23 debug install; app data — server config, playlists, mini-player
  session — intact). Left installed as the tested artifact.
- Server at 192.168.1.13 was **unreachable for the whole session** (Dio connection
  timeouts in the app log); zero playback or mutation actions taken by me or the builder.
