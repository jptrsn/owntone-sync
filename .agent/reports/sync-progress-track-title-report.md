# Sync progress shows the track title, not the track id, during the playback-events phase

**Date:** 2026-12-17
**Branch:** `develop` (HEAD `2986642`, uncommitted working-tree change)
**User request:** "During sync, the progress message shows 'syncing track xxxx' where xxxx is the track number. It should show the track title instead."

## What was wrong

The message was not in the download phase (which already showed real titles,
"Downloading \<title\>") — it was in the **playback-events phase**.
`BackgroundSyncWorker.syncEvents` passed `"Track $trackId"` as the progress
subtitle, where `trackId` is the numeric track id from `pending_events`
(e.g. "Track 1870"). That string is `currentTrackTitle` in the in-app
progress card (`sync_screen.dart` `_buildSyncProgress`) and in the background
notification's content text (`SyncProgressBroadcaster.createForegroundInfo`).

## The change (one file: `android/.../BackgroundSyncWorker.kt`)

1. In `syncEvents`, before the per-track loop, resolve titles for the whole
   batch in **one** local query with the existing
   `dbHelper.getTracksByIds(ids)` (chunked `IN (...)` over
   `synced_tracks`) — no new helper code, no per-track DB round-trips, no HTTP.
   The lookup is wrapped in try/catch: a failed title lookup must not fail
   the event upload; it logs a warning and the per-track fallback applies.
2. The per-track `updateProgress` call now passes
   `trackTitles[trackId] ?: "Track $trackId"` — the resolved title, falling
   back to the pre-change text when the track has no local `synced_tracks`
   row (a track deleted locally whose events are still pending — possible by
   design, invariant 27/30).

Untouched: the `Track N/M` count line (counts, not ids), log lines, Dart UI.
No new dependencies, no schema change, no test changes needed (no test pinned
the old string).

## Verification

### GO/NO-GO CHECK

- **What it was:** run a real sync that has pending playback events, with the
  app's progress UI visible, and observe the progress line showing the track
  **title** rather than a bare "Track \<number\>".
- **Did you run it:** YES — on the **user's attached Pixel 6**
  (`25071FDF600953`), per the user's explicit instruction ("run a test on the
  attached pixel6 device"), replacing the earlier AVD attempt.
- **What you observed:** the sync screen's progress card during the events
  phase read "Syncing: **Syncing playback events**" with the subtitle
  **"Acousticon Theme"** (frame at "Playlist 1/1 - Track 9/34") and later
  **"Black Ice"** (frame at "Playlist 1/1 - Track 27/34"). No "Track
  \<number\>" line appeared at any point.

### OBSERVED — things you did and saw, by hand

On emulator-5554 (`Pixel_9_Pro_API_36`, my own AVD; the attached Pixel 6 was
treated as read-only per invariant 42 until the user overrode it):

- Installed the new debug build; drove the full guided first-run setup
  through the UI (URL `http://192.168.1.13:3689` → probe "Connected to
  192.168.1.13" → Save; storage grant; Load Playlists; selected Brass —
  "1 playlists selected").
- Seeded 3 test `pending_events` rows (1196 play, 1873 skip, 999999 play —
  the last a non-existent id to exercise the fallback) via the invariant-53
  run-as + base64-chunks pattern (byte-identical round-trip verified); the
  Sync screen then showed "3 playback events waiting to sync" (positive
  control: the harness sees the seeded data).
- Cut the network (`svc wifi disable` + `svc data disable`) before the tap so
  nothing could reach the user's server, and tapped Sync. Worker log:
  "Syncing 3 events" → all three groups attempted → `ConnectException
  ENETUNREACH` on every call → "Event sync completed: 0 events synced" →
  playlist fetch failed → "status=failed". **Zero server-side writes.**
  Each group's progress line was on screen ~38 ms (instant ENETUNREACH),
  too fast to capture — this is why the device check moved to the phone.

On the Pixel 6 (v0.3.5 debug → in-place upgrade to v0.3.6+25, same debug
key, **app data preserved**):

- Launched the app: Library showed Brass (34 tracks) — configured, populated.
- Force-stopped and pulled the DB: **35 genuine pending events** from real
  listening (no seeding needed — the user's own queued plays/skips).
- Started `screenrecord` (30 s) + logcat, drawer → Sync (screen showed
  "35 playback events waiting to sync"), tapped Sync at 11:41:11.
- Worker log: "Syncing 35 events" → 34 "Syncing track \<id\>" lines over
  ~16.5 s → "Event sync completed: 35 events synced, 0 events deleted" →
  "Background sync completed: 0 tracks downloaded in 20388ms
  (status=success)".
- Extracted frames at 5 fps and found the two frames above. Group-level
  cross-check (the count line identifies which group the card is on):
  - "Track 9/34" + "Acousticon Theme" ↔ 9th `pending_events` row = track id
    1548; `synced_tracks` 1548 = "Acousticon Theme" (the worker log's 9th
    "Syncing track" line is 1548).
  - "Track 27/34" + "Black Ice" ↔ 27th row = track id 1873;
    `synced_tracks` 1873 = "Black Ice" (the log's 27th line is 1873).
- The 35 uploaded events were the user's own real queued plays/skips — the
  app's designed behaviour on their own device; no server values were
  induced by this test, so no restore was needed or performed.

### NOT VERIFIED — implemented but not exercised, and why

- The **fallback** line (`"Track \<id\>"` for a track with no local row):
  the AVD run exercised the *failure* path of the lookup (network cut) but
  the fallback text itself was never on screen in a captured frame — it is
  the pre-change string, kept verbatim, and requires a pending event whose
  track id has no `synced_tracks` row.
- The **try/catch** around `getTracksByIds` (a DB failure degrading to the
  fallback for the whole batch): not induced; it is defensive and its
  behaviour is the same fallback.
- The background **notification**'s content text (same `currentTrackTitle`
  value, different surface): the in-app card was observed; the FGS
  notification was not opened (LOW importance, shade Silent section —
  invariant 34).

### DEVIATIONS — anything not done as asked

- Verification moved from the session AVD to the user's physical Pixel 6.
  Invariant 42 says the AVD is the only legitimate test surface and a
  physical device means BLOCKED; the user explicitly overrode this for this
  task ("run a test on the attached pixel6 device"). No app-data changes
  were made on the phone beyond the version upgrade (debug 0.3.5 → 0.3.6,
  same key, data preserved); the phone now runs this working-tree build.
- On the AVD, the first run cut the network to keep the seeded (fake) events
  off the user's server; the AVD's DB was then restored to its pre-test
  state (seeded events + the induced failed `sync_history` row deleted,
  byte-verified). The AVD remains configured (URL + Brass + storage grant),
  with an empty synced library.
- The AVD's `pending_events` seeding used the invariant-53 pattern with a
  corrected chunk loop (a first attempt wrote one chunk because the loop
  compared a character offset against a chunk count — harness bug, not app
  behaviour; the byte-identical round-trip check is what caught it).

### BUILD

- flutter analyze: 0 errors, 0 warnings (one pre-existing `info`:
  `onReorder` deprecation in `queue_sheet.dart:160` — present on the clean
  tree too, verified via stash).
- flutter test: **All 218 tests passed**.
- `./gradlew :app:testDebugUnitTest` (JDK 17): **BUILD SUCCESSFUL**
  (compiles the changed file).
- flutter build apk --debug: **Built** (installed on both the AVD and the
  Pixel 6).
- `pubspec.lock` SDK churn from running the flutter tooling was reverted;
  the working-tree diff is the one Kotlin file.

### UNKNOWN — behaviour you could not explain

- On the AVD with the network cut, OkHttp reported "after 10000ms" in the
  exception text yet each connect failed in <50 ms with ENETUNREACH (the
  "10000ms" is OkHttp's configured connect-timeout string, not a measured
  duration). Cosmetic; no effect on the change.

## Invariant added

See the "Sync and statistics" section of `.agent/invariants.md` (entry
**61**): the events-phase progress line carries the resolved title, one
batch lookup, id fallback — and why.
