# Issue #25 — external PLAY from restored ready-at-tail consumed by completion-heal — builder report

PHASE 1 (unit 1, run 2026-11-30): COMPLETE

Plan: `.ai-dlc/night-2026-11-30/plans/25.md` · Frozen spec: `.ai-dlc/night-2026-11-30/issues/25.md`
Branch: `fix/issue-25-ready-at-tail-heal` @ `8ea3b5f` (code+tests+invariants, landed by the
first builder session; audited against plan APPROACH 1–4 on resume — matches as written:
`play()` completed branch verbatim, new `else if ready` branch with `duration != null &&
duration > Duration.zero && position >= duration` → `seek(Duration.zero)`, strict `>=`, heal
funnel (audio_handler.dart:163-178) untouched).

## SUMMARY

`play()` in `lib/presentation/services/audio_handler.dart` now rewinds the ready-at-tail shape
(restored session, `position >= duration`, `completed` not yet raised) before `play()`, so one
external PLAY heals **and** plays (issue Expected; player-ux-spec A6). T6 (fake tail
auto-complete, red pre-fix by mutation) and T7 (mid-track resume control, A8) added to
`test/end_of_queue_projection_test.dart`; `test/fake_just_audio_platform.dart` gained a
test-settable `duration` and an ExoPlayer-faithful ready-at-tail auto-complete in `play()`.
Invariant 56 extended in the same commit. Device-witnessed on the user-authorized Pixel
6: baseline build reproduces the issue's two-press symptom verbatim; the fix plays on press 1
with the witnessing BTKEY line reading `proc=AudioProcessingState.ready`; the completed shape
still plays in one press (inv 56 / #21 intact).

## GO/NO-GO CHECK

  What it was: the #25 acceptance — one external PLAY from a restored ready-at-tail
  starts playback; completed-shape single-press (H1/#21) preserved; heal funnel untouched.
  Did you run it: YES
  What you observed: D1 (unfixed): press 1 `proc=ready` → PAUSED pinned (wasted), press 2
  `proc=completed` → PLAYING advancing — the issue verbatim. D2 (fixed): ONE press with BTKEY
  `proc=ready idx=33` → PLAYING(3) advancing 179 → 2585. D3 (fixed): natural completion healed
  to PAUSED pinned; press from live `proc=completed` → PLAYING advancing 6 → 2950 in one press.

## GATES (verbatim tails, final clean tree @ 8ea3b5f)

`flutter analyze`:

```
   info • 'onReorder' is deprecated and shouldn't be used. ... • lib/presentation/widgets/queue_sheet.dart:160:27 • deprecated_member_use

1 issue found. (ran in 3.5s)
```

(sole entry = accepted pre-existing baseline info; 0 errors, 0 warnings)

`flutter test`:

```
00:12 +206: All tests passed!
```

`flutter build apk --debug`:

```
Running Gradle task 'assembleDebug'...                           2,031ms
✓ Built build/app/outputs/flutter-apk/app-debug.apk
```

Kotlin gate: N/A — `android/` untouched (`git diff develop...HEAD --stat` =
`audio_handler.dart`, `end_of_queue_projection_test.dart`, `fake_just_audio_platform.dart`,
`invariants.md` only).

### Mutation control (protocol rule 5 — revert from backup copy, never `git checkout --`)

Reverted the `play()` ready-branch only (backup: `/tmp/owntone-night/25/audio_handler.dart.fixed`;
`git diff --stat` during mutation = `1 file changed, 15 deletions(-)`). Pre-fix run:

```
00:00 +5 -1: T6 click(media) from restored ready-at-tail seeks then plays (AC1, issue #25, A6, inv 56) [E]
  Expected: ['seek', 'play']
    Actual: ['play', 'pause']
     Which: at location [0] is 'play' instead of 'seek'
  the press must rewind and play in one click; the pre-fix path ends [play, pause] (the heal consuming it)
...
00:00 +6 -1: Some tests failed.
Failing tests:
  /Users/oblivious/Documents/owntone_sync/test/end_of_queue_projection_test.dart: T6 click(media) from restored ready-at-tail seeks then plays (AC1, issue #25, A6, inv 56)
```

T7 passed pre-fix (`+6` includes it — the control must not fail pre-fix); T1–T5 stayed green
(heal untouched). T6's own shape-control line shows the pre-press state `[BTKEY] click(media)
playing=false proc=AudioProcessingState.ready idx=0`. Restored from backup →

```
00:00 +7: All tests passed!
```

(full-suite re-run on the restored tree: `00:12 +206: All tests passed!` above).

## VERIFY-LIVE (pinned just_audio 0.10.6, plan RISKS)

Read from `~/.pub-cache/hosted/pub.dev/just_audio-0.10.6/lib/just_audio.dart`:

- (a) play-at-tail completes with `playing=true`: `play()` emits `PlayerEvent(playing: true)`
  before the platform request (just_audio.dart:1082-1090); doc (1071-1075): "causes [playing]
  to become true, and it will remain true until [pause] or [stop]"; the platform `completed`
  event merges into the current playerEvent via `playerEvent.copyWith(playbackEvent: ...)`
  (1591-1593) — the playing flag survives. Corroborated by docs-mcp (just_audio README state
  model): "When playback reaches the end ... the player remains in the `playing` state with
  the seek bar positioned at the end ... No sound will be audible until the app seeks to an
  earlier point" (the documented remedy is `seek(Duration.zero)` — exactly the new branch).
- (b) `seek()` from ready-at-tail: early-returns only when `processingState == loading`
  (1308-1313); a ready-state seek re-emits the position and forwards the `SeekRequest` —
  player returns to ready at 0 and `play()` runs.
- (c) `duration` non-null in the restored shape: `Duration? get duration =>
  playbackEvent.duration` (477); populated by `LoadResponse(duration:)`; on-device restore
  showed the length known (`buffered position=230426`/`230427`). The paused-position getter
  returns `updatePosition` verbatim (671-679), so the restored requested position (230437)
  satisfies `>= duration` (plan's noted possible echo — observed as-is on device).
The fake's tail auto-complete (fake_just_audio_platform.dart:110-130) mirrors (a): `play()`
emits `PlayerDataMessage(playing: true)` first, then `completed` + position at the end — the
#21 ordering; inert unless a test sets `duration` (T1–T5: `duration=null`, full suite green).

## OBSERVED — action → result (Pixel 6 `25071FDF600953`, user-authorized this run; `adb -s` always explicit)

Setup witnesses: app at launcher / force-stopped at start; 0 media sessions; permissions
pre-empted via `pm grant` (READ_MEDIA_AUDIO, POST_NOTIFICATIONS); no permission dialog ever
appeared. Ready-at-tail forced deterministically via app-local DB
(`UPDATE playback_state SET position_ms=230437 ...` — host-side sqlite3 on a pulled copy,
pushed back under `run-as`; original pulled to `/tmp/owntone-night/25/owntone_sync.db.orig`,
restored after — see end state). Every press preceded by a fresh `dumpsys media_session`
shape check (harness control, protocol §4). All `[BTKEY]` lines are verbatim from
`adb logcat -s flutter`.

D1 — baseline repro (unfixed build = branch pre-change: built with the ready-branch removed,
identical mutation proven red pre-fix for T6; installed `adb install -r -d`, data kept):

- launch + restore (screen locked, `mWakefulness=Dozing`) → session
  `state=PAUSED(2), position=230437 ... active item id=33`, metadata `Mummifried` — the
  issue's pre-press shape.
- `cmd media_session dispatch play` (press 1; wiring witness — bypasses BT stack, labelled) →
  `[BTKEY] click(media) playing=false proc=AudioProcessingState.ready idx=33` then
  `state=PAUSED(2), position=230436` pinned (two samples 2 s apart, identical
  `updated=483267224`) — one wasted press, nothing audible.
- dispatch again (press 2) →
  `[BTKEY] click(media) playing=false proc=AudioProcessingState.completed idx=33` →
  `PLAYING(3)`, position `7` → `2963` advancing (two samples ≥1 s). Issue's two-press
  symptom reproduced verbatim (matches its `[BTKEY]` lines and position≈2894 second press).
- force-stop immediately (silence; 0 sessions).
- (harness note: one first attempt `cmd media_session dispatch dev.educoder.owntone_sync play`
  was rejected by the shell usage — no key delivered, state verified unchanged — corrected to
  `cmd media_session dispatch play`.)

D2 — fix check (branch build, installed `adb install -r -d` @ 10:17:17):

- re-forced the same DB shape, launch + restore → `state=PAUSED(2), position=230437 ...
  active item id=33`, screen `Dozing`.
- ONE `cmd media_session dispatch play` →
  `[BTKEY] click(media) playing=false proc=AudioProcessingState.ready idx=33`
  (11-30 10:20:48.175 — the required `proc=ready` shape; no re-force attempts needed) →
  `state=PLAYING(3), position=179` → `position=2585` advancing across two samples ≥1 s apart.
  Single press heals AND plays.
- force-stop immediately after sampling (silence; 0 sessions).
- harness note: the witness line landed in `d1-logcat.txt` (the earlier capture process was
  still alive and the d2 capture died before the press — see UNKNOWN); line kept verbatim.

D3 — regression, completed shape (branch build):

- Attempt 1 (short mid-queue track 1546 at 97178): dispatch →
  `[BTKEY] ... proc=AudioProcessingState.ready idx=6` → player AUTO-ADVANCED to item id 7
  `PLAYING(3) position=28` — queue not exhausted mid-list so no completion-heal; not a tail
  row → force-stopped, recorded as attempt.
- Attempt 2 (tail 3267 at 228926, genuine-resume position): dispatch →
  `[BTKEY] ... proc=AudioProcessingState.ready idx=33` → plays ~1.5 s → natural completion →
  **heal**: `state=PAUSED(2), position=230427` pinned (two samples, identical
  `updated=483861533`). Force-stop + relaunch → restore `PAUSED(2) position=230427 idx 33` →
  ONE dispatch → `[BTKEY] ... proc=AudioProcessingState.ready idx=33` → `PLAYING(3)` `374` →
  `2659` (plays in one press — fix path; the restored shape came `ready` again this cycle —
  shape-variance attempt recorded, no `completed` press).
- Attempt 3 (same forced shape, completed press taken live right after the heal — the plan's
  sanctioned "pause right after completion heal" variant): dispatch #1 → heal-pinned
  `PAUSED(2), position=230426`; dispatch #2 →
  **`[BTKEY] click(media) playing=false proc=AudioProcessingState.completed idx=33`**
  (11-30 10:28:42.581) → **ONE press** → `PLAYING(3)` position `6` → `2950` advancing from
  the top. H1/#21 completed path intact on the branch build.
- force-stop after sampling (silence; 0 sessions).

H1 — real AVRCP/ESP32 press: **BLOCKED-PENDING-HOST-VERIFICATION** — harness not connected,
no authorization (run.md). Substitute proofs: the BTKEY-witnessed `cmd media_session
dispatch play` rows above (labelled wiring witnesses) + T6.

End state (verified): app force-stopped (`dumpsys media_session` playback states: 0), branch
debug build installed (`versionName=0.3.4`, `lastUpdateTime=2026-11-30 10:17:17` = fixed
APK), app DB restored **bit-identical** to the original pull (`cmp owntone_sync.db.orig
d-restored.db` → `DB-RESTORE-EXACT-MATCH`; `playback_state` row back to `1|3267|0`),
`pending_events` 35 → 35 (zero new events recorded by the device rows — see UNKNOWN),
no AVD created or running (`adb devices`: Pixel 6 only), ESP32 serial untouched.
Server `192.168.1.13`: **zero calls** this run (device rows used already-synced local files;
no sync triggered).

## NOT VERIFIED

- Real Bluetooth/AVRCP key delivery (ESP32/head-unit) — harness absent; substituted per plan
  (see H1 row). The dispatch path is a labelled wiring witness, not the BT stack.
- Audibility of the played audio was not heard; playback advancing is evidenced by
  `dumpsys media_session` state/position samples and BTKEY witnesses only.
- A `completed` shape on a **relaunch-restored** tail: both relaunch cycles this session
  produced `ready` (issue says the shape varies); the `completed` witness is live post-heal
  (plan-sanctioned equivalent).

## DEVIATIONS

- D1 baseline built from branch HEAD with the `play()` ready-branch removed (the mutation,
  proven red pre-fix) instead of a develop checkout — plan explicitly sanctions "first build
  the branch pre-change". Byte-identical to develop except 8ea3b5f's files.
- D3 completed-shape witness taken from the live post-heal press rather than a relaunched
  completed restore (restores came `ready`; plan names the post-heal pause as an allowed
  equivalent).
- D2's BTKEY witness landed in the still-live d1 capture file (harness artifact; witness
  verbatim).
- Resume note: code/tests/invariants commit `8ea3b5f` predates this session (landed by the
  cancelled first builder run); audited against the plan and kept per the resume instruction.

## UNKNOWN

- Why the d2 logcat capture process died before the press while the earlier, identically
  backgrounded d1 capture survived — parent-shell lifecycle, not measured.
- `pending_events` stayed at 35 despite ~9 s of audible playback across the rows; the
  recorder's user-initiated-transition gating was not measured. Observation only — no
  new flush material was created by this run.

## RESOLVED FINDINGS

(empty — until review rounds)

## ASSUMPTIONS

- "Branch pre-change" mutation build is a valid unfixed baseline (plan-sanctioned; equal to
  develop@206a1ba except the four files of 8ea3b5f; different APK sha256 from the fixed build
  proves it compiled the mutation).
- Forced `position_ms=230437` mirrors the issue's dumpsys echo (requested seek position);
  `position >= duration` holds under either the echoed or clamped read (just_audio.dart:671-679)
  — and the witnessing BTKEY line confirmed `proc=ready` on the press for every row.
- The 35 `pending_events` pre-existed this run (user data); restored DB keeps them
  unflushed; this run added none (verified 35→35), so no future stats flush is created by it.
- Track lengths: DB `length_ms` vs actual file duration differ slightly (230400 vs 230426);
  strict `>=` branch unaffected — device witnesses used the live (actual) values.

## BUILD

  flutter analyze: `1 issue found. (ran in 3.5s)` — sole entry accepted baseline info (queue_sheet.dart:160), 0 errors / 0 warnings
  flutter test: `00:12 +206: All tests passed!`
  flutter build apk --debug: `✓ Built build/app/outputs/flutter-apk/app-debug.apk`
  Kotlin gate: N/A (android/ untouched)
