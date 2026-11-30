# Issue #11 — vendored audio_service reattachHandler fix (implement + device-verify)

Branch: `fix/issue-11-audio-service-reattach` (off `develop` `9740ef7`).
Per the remediation plan in issue #11's 2026-11-30 comments (1 of 2 / 2 of 2).
Executed by an AI agent (opencode) on the maintainer's bench, 2026-11-29/30:
Pixel 6 `25071FDF600953` + ESP32 CarHarness `/dev/cu.usbserial-02QAS1KB`,
server `192.168.1.13:3689` **GET-only all session — zero PUT/POST**.

## Verdict

Reproduced the #11 null-listener failure on the unpatched build (3/3
Reproduction A + Repro B + second-activity), landed the vendored
`audio_service` 0.18.19 + PR #1177 two-line fix, and verified every row of
the plan's device table — **all re-created-service shapes now deliver real
head-unit keys, in debug and in release**. Guard test enforces the patch
mechanically (negative controls run). **#11 stays OPEN** per the plan until
the maintainer confirms in the car with a patched build.

## GO/NO-GO CHECK

- What it was: Reproduction A must FAIL on the unpatched build (hard gate —
  "If you cannot get the failure on the unpatched build, stop"), and after
  the patch every re-created-service row must deliver real AVRCP keys.
- Did you run it: **YES** — both directions, on-device, real Bluetooth.
- What you observed (pre-patch, debug `develop` build, trial 1 verbatim):

  ```
  recreation: pid=21419 media-session/113 -> /114 (same pid)
  ESP32:  sent FORWARD (0x4b) -> ESP_OK | rsp: key_code 0x4b rsp_code 9 (x2)
  BTKEY:  0 lines
  dumpsys: state=PLAYING(3), active item id=9 (unchanged; music kept playing)
  ```

  Trials 2/3 identical (pids 22105 `/115→/116`, 22416 `/117→/118`);
  `Media button session is dev.educoder.owntone_sync/...` throughout — the
  F2 owner-ambiguity eliminated. Post-patch, same scripts: BTKEY line +
  `active item id` increment on every press (§ post-patch rows).

## OBSERVED — pre-patch (debug, unpatched hosted 0.18.19)

Each row: fresh `logcat -c`, per-press pre/post `dumpsys media_session`,
ESP32 bridge log (`/tmp/owntone_verify/issue11/esp_master.log`, host-
timestamped). A trial counted only with `pidof` unchanged + new
`media-session/N`.

- Reproduction A (force-stop → launcher → `BACK; monkey …LAUNCHER 1` in one
  shell call → mini-player Play tap → ESP32 key) × **3** → ACCEPT (`rsp_code
  9`), **0 BTKEY**, `active item id` frozen (e.g. 9→9), state unchanged;
  FORWARD, PAUSE and PLAY all lost together; music kept streaming (ESP32
  `Audio packet count` kept advancing; AVRCP position notifications still
  flowed — A2DP/target healthy).
- Reproduction B (`am stopservice -n …/AudioService` then `am start -f
  0x10008000 …/.MainActivity`, after play+pause) → same pid 23295,
  `/119→/120` → play → `next` → ACCEPT, 0 BTKEY, item frozen.
- Second `MainActivity` (HOME then `am start -f 0x18000000`, never-played
  shape) → same pid 23829, `/121→/122` → play → `next` → ACCEPT, 0 BTKEY,
  item 11→11.
- Notification buttons in the broken state: shade fully open (notifications
  sit in the Silent bucket — F5 note confirmed), tapped Previous-track and
  the right-hand action at their dumped centres → `updated=` byte-identical
  across dumps, `active item id` pinned → **dead**, matching the diagnosis
  comment's "notification buttons also dead".
- Controls (harness validity, protocol §4): fresh launch + `next` →
  `[BTKEY] click(next) … idx=11` + `active item id` 11→12, position reset
  (new track) → the harness demonstrably detects delivery; Back + 3 s
  reopen (never-played shape, re-created `/124→/125`) → head-unit PLAY
  delivered (BTKEY, `PAUSED(2)→PLAYING(3)`); maintainer's AntennaPod
  sequence (podcast play → pause → our app play → `next`) → delivered
  (BTKEY, 12→13; button session moved to AntennaPod on its play, back to us
  on ours). **AntennaPod not required to break, and did not break, delivery
  when the service was not re-created** — reproduces the diagnosis comment.
- Void-trial rule applied: three attempts were discarded for failing the
  re-creation precondition (started service survives BACK/reopen; intent
  delivered to top instance) — noted so their absence isn't read as a pass.

## OBSERVED — post-patch (debug build with vendored fix)

- Reproduction A × **3** (each with re-creation witness `pidof` same +
  `/N→/N+1`): `[BTKEY] click(next) playing=true proc=AudioProcessingState.ready
  idx=16` (+17, +18 pattern), `active item id` incremented, `position` reset
  per track; a `next/pause/play` triple on one re-creation produced exactly
  one BTKEY per press and matching `PAUSED/PLAYING` transitions.
- Reproduction B (`stopservice`+`am start -f 0x10008000`, pid 26830
  `/133→/134`) → `next` delivered: `[BTKEY] click(next) … idx=18`,
  `active item id` 18→19.
- Second `MainActivity` (HOME + `0x18000000` from never-played, pid 27244
  `/135→/136`) → `next` delivered (20→21).
- Notification buttons post-patch: taps advanced `active item id` (21→22) —
  positive control that also retires the pre-patch dead observation.
- Controls post-patch: fresh launch delivered (21→22); Back+3 s delivered;
  swipe-away-from-Recents → new pid 29504 → delivered (23→24).
- **Record row (head-unit PLAY right after re-creation, app untouched):**
  BACK+3 s shape — new session restored with `state=PAUSED(2)` + metadata +
  `queue size=34`, PLAY press → BTKEY + `PLAYING(3)` → **usable before any
  app touch**. `stopservice` shape — new session genuinely empty
  (`state=NONE(0)`, metadata null, queue 0, `actions=3669711`), head-unit
  PLAY still delivered (BTKEY + `PLAYING(3)`, position advancing) and the
  projection repopulated (`actions=16252927`). The PR #1177 "known gap"
  (empty session can't be woken by the head unit) **did not bite in either
  shape**; report-as-follow-up trigger not met.
- AntennaPod sequence post-patch: delivered (22→23).
- ESP32 side: every press logged `sent KEY (0x..) -> ESP_OK` + `rsp_code 9`;
  never treated as delivery — delivery was proven only by BTKEY (debug) /
  `dumpsys` deltas (release).

## OBSERVED — post-patch (release build, repro A row)

`flutter build apk --release` (keystore present), uninstall + fresh
guided-setup provisioning (URL typed → *Save is gated on a successful Test
connection* — observed; folder grant via SAF "Use this folder"; Load
Playlists → Brass → Sync). Reproduction A with re-creation witness
(pid 1106, `/151→/152`): mini-player Play → PLAYING; ESP32
`next/pause/play` → `active item id` 1→2, final `PLAYING(3)` with position
advancing — **all delivered with zero BTKEY by design** (debug-only probe);
`dumpsys media_session` was the witness. A first release attempt was voided
(dumpsys showed PLAYING but the BACK+reopen had not re-created the session —
/150→/150). Release build left re-provisioned; patched **debug** build then
reinstalled and re-provisioned (the run-as data restore could not carry the
SAF grant across the uninstall — restored queue threw `PlayerException:
Source error` cascade; `pm clear` + fresh provisioning fixed it; device left
patched-debug, provisioned, Brass synced, playable, one final real
head-unit `next` witnessed: `[BTKEY] click(next) … idx=0`, item 0→1).

## DEVIATIONS

- Flutter-driver MCP unusable (no `enableFlutterDriverExtension()` in the
  app) → sanctioned fallback: `uiautomator dump` + `input tap`, fresh dump
  before every tap. `input tap` **works** on this Android 17 build,
  contradicting the 2026-11-27 companion-repo note; keyevents used only for
  BACK/HOME/IME.
- `input text` intermittently injected a stray trailing `y` (observed ×2);
  atomic device-side clear-and-retype per field mitigated it. Not a product
  issue; harness note.
- The soft keyboard swallowed taps until `keyevent 4` (IME-visible dumps
  looked identical otherwise) — harness note.
- Pre-patch notification-button row used the Silent-bucket fully-expanded
  shade (F5 note); row's pre-patch negative is corroborated by the
  post-patch positive on the same harness.
- Static guard's first version was substring-based and passed a commented-out
  patch (caught by its own negative control); rewritten to whole-line
  matches, then NC-verified for all three artifacts. Reported per §4.
- pubspec.lock: local SDK re-resolves matcher/meta/test_api/vector_math on
  any `pub get` even on clean `develop` (verified); those four entries were
  reverted pre-commit so the PR's lockfile diff is exactly the
  `audio_service` hosted→path change. CI's `pub get` rewrites them in-runner
  (workflow does not enforce the lockfile).
- Upstream watch: `gh` token lacks the `notifications` scope, so the
  #1176/#1177 subscriptions could not be created via API (404); removal
  condition + one-line check pinned in invariant 59 instead; maintainer's
  choice of `gh auth refresh -s notifications` or a UI releases-watch
  recorded in the PR body.
- Device end-state: `svc power stayon` restored to false; ESP32 bridge
  stopped (33 commands / 62 ACCEPT events logged this session); board left
  powered, A2DP connected; server untouched (GET-only).

## NOT VERIFIED

- **The car.** The field trigger (what re-creates the service in the
  maintainer's real usage — overnight background, system-initiated stop)
  remains unidentified; no natural system stop was induced on the bench
  (`am make-uid-idle` didn't, battery allowlist). The patch fixes a
  mechanism whose every observed symptom matches #11, not a proven field
  trigger — per the plan, close only after a car drive on a patched build.
- Real car head unit / Android Auto / second-CT + absolute-volume
  differences (issue's untested axes; ESP32 is a spec-clean single CT).
- The upstream-release notification path (blocked on token scope, above).
- The 3 s-reopen row's *pre*-patch "delivered" (1-key) diagnostic cell was
  reproduced on the never-played shape once (it delivered); not repeated.

## BUILD

- `flutter analyze`: 1 issue — **pre-existing** info
  (`queue_sheet.dart:160 deprecated onReorder`, untouched by this change);
  0 errors, 0 warnings.
- `flutter test`: **all passed** (204 incl. the new guard; guard's three
  negative controls each RED, restored GREEN).
- `flutter build apk --debug`: ✓ (patch verified in the dex:
  `reattachHandler` string present in `classes*.dex`).
- `flutter build apk --release`: ✓ (58.9 MB).
- Kotlin JVM suite not run (needs JDK 17 invocation; unaffected — no Kotlin
  changes).

## UNKNOWN

- Why Back + *immediate* reopen re-creates while Back + 3 s reopens often
  do not — ordering inference from the diagnosis comment ("new Activity
  attaches before the queued service destroy runs"), not logged here.
- Mechanism of the post-patch repopulation of the "empty" new session
  (listener re-init replaying handler state?) — behaviour observed, internal
  path not read.
- Whether `input text`'s stray `y` is a Gboard-IME or adb race — unrelated
  to the fix.

## Files changed (this branch)

- `third_party/audio_service/**` (new, vendored 0.18.19 + PR #1177 patch;
  LICENSE retained; `example/` omitted)
- `pubspec.yaml` (`dependency_overrides` + citation comment), `pubspec.lock`
  (audio_service entry only), `analysis_options.yaml` (`third_party/**`
  exclude)
- `test/static_guards_test.dart` (invariant-59 guard, whole-line matches)
- `.agent/invariants.md` (entry 59 + invariant 55 dated note + index)
- `.agent/blockers.md` (top-list entry)
- `.agent/reports/issue-11-reattach-fix-report.md` (this file)

## Review addendum (2026-11-30)

Independent sub-agent review of the PR (A–F tasks, ground-up): A vendored-copy
integrity PASS (diff vs pub.dev 0.18.19 tarball = exactly the two #1177 hunks,
63/63 files); B lockfile hygiene PASS (7-line diff, hosted→path only);
D claim audit PASS (no overclaim; #11-open language matches); E blast radius
PASS (lib/ imports only the byte-identical `audio_service.dart`; manifest
classes present; CI plain `pub get`, no `--enforce-lockfile`); F secrets sweep
PASS. **One MEDIUM, accepted:** NC-3 showed the guard stayed GREEN with the
`reattachHandler()` body gutted, the null guard dropped, or the call relocated
before `super.onCreate()`. Fixed in commits 7143289/b718086: the guard now
also asserts the exact body line (`if (audioHandlerInterface != null)
AudioService.init(audioHandlerInterface);`) and the after-`super.onCreate()`
ordering; the three new tamperings were run RED and restored GREEN in the
scratch copy. Two PR-body corrections applied (record-row heal-press claim
aligned to this report's witness; void-trial count 3→4).

## Closure (2026-11-30)

PR #26 merged to `develop` as `6ab75cb`; #11 closed the same day with the
DISCLOSURE above carried into the closure comment. The "stays OPEN" language
in the Verdict section and in the plan reflects the state at writing; the
maintainer then accepted the bench evidence (mechanism reproduced pre-fix,
every shape witnessed post-fix, guard + review-verified vendored copy) as
sufficient to close despite the unproven natural field trigger. The
reopen trigger and discriminator live in `blockers.md`.
