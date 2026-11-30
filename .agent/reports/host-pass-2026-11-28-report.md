# Host harness pass — Pixel 6 + ESP32 CarHarness

Session ran 2026-11-28 (afternoon EST) → 2026-11-29 (17:45 EST). Phases H-21
(2026-11-28) and H-12/H-13 (2026-11-29) per
`.ai-dlc/night-2026-11-28/host-pass-procedure.md`.

Device: Pixel 6 (`25071FDF600953`), build `dev.educoder.owntone_sync`
0.3.4 (23), debug APK from `develop@a632d3c`, installed 2026-11-28 13:57 EST
(`install -r`, data preserved at start). Harness: ESP32 A2DP sink + AVRCP CT
(`/dev/cu.usbserial-02QAS1KB`, bonded to Pixel `74:74:46:CE:04:FD`), server
`http://192.168.1.13:3689` (GET-only from the harness; service stop/restore
performed by the maintainer on request). Raw evidence (logcat capture,
per-press ESP serial logs, dumpsys captures, uiautomator dumps/screenshots,
pre-wipe snapshot, `dns-sd` browse log) lived under `/tmp/owntone-night/`
for the session and was **discarded at the 2026-11-29 host reboot per
invariant 12** — the verbatim witnesses in this report and in the GitHub
close comments ARE the record (maintainer decision: session working data is
not carried forward). Retained for future #11 work: the ESP32 firmware,
serial bridge and `README-HARNESS.md` at `~/Documents/owntone-car/`.

**E/flutter lines for the whole session: 0** (`grep -c "E/flutter"
flutter_logcat.log` → 0).

---

## PHASE H-21: COMPLETE  (issue #21)

GO/NO-GO CHECK
  What it was: BT sanity witness before any playback row — harness pause/play
    must produce exactly one `[BTKEY]` logcat line each, a matching
    `dumpsys media_session` state transition, and a time-correlated ESP32
    serial line; plus in-app-tap negative control (0 BTKEY).
  Did you run it:        YES
  What you observed: harness PAUSE → one `click(media) playing=true→false`
    BTKEY + `state.playback.state=2 (PAUSED)` + ESP serial line (host/device
    clocks within ~1 s); harness PLAY → BTKEY + `state=3`; in-app tap on a
    track → 0 BTKEY. All four before the first row.

OBSERVED — things you did and saw, on the device, by hand
  - Let Brass tail track "Mummifried" (id 3267, length 230426 ms) play to
    completion → `dumpsys media_session`: `state.playback.state=2
    (PAUSED), position=230435`; ESP32 serial "Suspended"; mini-player showed
    "Play"; no "Queue ended" text in a fresh uiautomator dump.
  - Pressed ESP32 PLAY from that completed tail state → exactly one
    `[BTKEY] click(media) playing=false proc=AudioProcessingState.completed
    idx=33`, playback resumed from the top (`position` 16 → 2811 on successive
    captures), session `state:started`. H1 PASS.
  - Locked screen, let tail complete again → `PAUSED(2)`, screen off. Pressed
    ESP32 PLAY #1 → BTKEY `click(media) playing=false
    proc=AudioProcessingState.ready idx=33` and the session healed back to
    `PAUSED(2) position=230437` WITHOUT playing (the first press was consumed
    by the ready-at-tail heal). Pressed PLAY #2 → BTKEY
    `...proc=AudioProcessingState.completed idx=33` → `PLAYING(3)` advancing
    (position 2894). Pressed PAUSE → `PAUSED(2)@25592`. Each press had its
    rsp_code recorded (9 = ACCEPT; never treated as delivery) and its ESP32
    serial log (`esp_h2_*.log`). H2 PASS, with finding below.
  - Force-stopped and relaunched the app from the tail-paused state →
    restored `PAUSED(2) position=230431`, queue size=34, mini "Play", zero new
    BTKEY lines, E/flutter 0. The v0.3.4+23 "relaunch shows PLAYING" symptom
    **does not reproduce in the post-fix build**.

FINDING (carried out of the H2 row — candidate new defect, NOT yet an issue):
  From a restored session whose queue sits `ready` at the tail (position ==
  length, not yet `completed`), the FIRST external PLAY press is consumed by
  the completion-heal and leaves `PAUSED(2)` (witnessed at `position=230437`);
  the second press starts playback. Per player-ux-spec a play at the tail
  should resume. One wasted press on the lockscreen.

NOT VERIFIED — implemented but not exercised, and why
  - Car/Bluetooth reconnect during playback (not a procedure row).
  - Scheduled (01:38) sync with real audio (not a procedure row).

DEVIATIONS
  - None from the H-21 rows.

BUILD
  flutter analyze: 0 errors, 0 warnings, 1 pre-existing info
    (`queue_sheet.dart:160` deprecated_member_use)
  flutter build apk --debug: PASS 2026-11-28 13:57 EST (that APK is the
    build under test, versionName 0.3.4 (23))

UNKNOWN
  - The ready-at-tail consumed press (Finding above) is explainable by the
    heal path but is not spec-sanctioned; left for maintainer judgement.

---

## PHASE H-12: COMPLETE, with H2(i) BLOCKED (issue #12)

GO/NO-GO CHECK
  What it was: all red-surface traffic GET-only; server stop/restore performed
    ONLY by the maintainer; every tap preceded by a fresh reviewed
    uiautomator dump + focus confirmation.
  Did you run it:        YES
  What you observed: server stop → host `curl` connection-refused; maintainer
    restore → 200. All taps below executed from dumps reviewed immediately
    before each action.

OBSERVED
  Case A (inverted — unrequested must never present)
  - Maintainer stopped the OwnTone service (host curl: Connection refused) →
    launched app (nobody requested a fetch) → logcat `Error: SocketException:
    Connection refused (OS Error: Connection refused, errno = 111), address =
    192.168.1.13, port = 59664 (state: ConnectivityState.unreachable)` while:
    home band y276–460 red-ish px = 0 (screenshot `c_a*`), app-bar badge
    content-desc "Sync" (neutral), drawer dump had no "Server not responding"
    line, sync screen banner rows y276–600 red px 0. Silent. PASS.

  Case A (raise — user request raises all four together)
  - Pull-to-refresh on the sync screen playlist list (swipe 540,1100→540,1900
    800 ms; `sync_screen.dart:439`, `userInitiated: true`) → logcat 14:02:14
    `Failed to fetch playlists: DioException [connection error]: ...
    Connection refused ... (state: ConnectivityState.unreachable)` and, in the
    same fresh dump: red banner text nodes bounds [105,286][891,391] + Retry
    [912,275][1080,401] (no Dismiss anywhere), badge content-desc "Can't reach
    192.168.1.13 - is your server running?", drawer "Server not responding"
    present, sync screen banner rows y535–649 (`Colors.red`/`red.shade100`).
    Band pixel count jumped 0 → 190746 red-ish px. PASS.

  Case A (clear — any fetch that reaches the server)
  - Maintainer restored the service. From a fresh home dump tapped Retry
    (center of [912,275][1080,401]) → logcat 16:21:21 `Fetched 13 playlists
    from server` (same pid 8307 — no restart) → fresh dumps: no banner, no
    Retry, badge desc "Sync"; band red px 0; drawer had no "Server not
    responding"; badge crop (943,139,1070,265) diff vs reachable cloud_done
    baseline `h12_badge_reachable.png` = **0 differing pixels**; prefs read
    back `flutter.server_url=http://192.168.1.13:3689`. PASS.

  Case C — setServerUrl clears immediately; stale failures must not re-arm
  - Set URL to blackhole `http://10.255.255.1:3689` (Advanced → field edited
    with per-step dumps + IME-state checks; "Different server?" dialog shown
    with Cancel/Keep library/Start fresh; tapped Keep library; prefs read back
    blackhole; snackbar "Server address updated. Your library was kept.").
  - Pulled sync screen (userInitiated) → 16:45:43 `Failed to fetch playlists:
    DioException [connection timeout] ... 0:00:10.000000 ... (state:
    ConnectivityState.unreachable)` → gate armed: banner + Retry, badge desc
    "Can't reach 10.255.255.1 - is your server running?" (names the CURRENT
    host), band 190616 red-ish px.
  - From armed state: server screen → appended `0` (port :36890, same host →
    correctly NO dialog) → tapped Save [63,1110][1017,1255] (bounds from the
    dump immediately prior; page scrolled because Save renders under the
    mini-player — see harness notes) → prefs read back `:36890` → home fresh
    dump instantly silent: no banner/Retry, badge "Sync", band 0 px.
  - Waited 16 s past the aborted fetch landing → still silent (no re-arm),
    no new failure re-armed anything.
  - Restored `http://192.168.1.13:3689` (dialog → Keep library → prefs read
    back) → pull → `Fetched 13 playlists` → badge diff vs cloud_done baseline
    0 px, drawer silent, sync banner rows 0 red px.
  - **Strict <10 s in-flight variant not run on the device**: saving inside
    the dio 10 s connect-timeout window requires ~15 s of
    dump-before-every-tap UI path; per maintainer instruction every tap must
    be dump-verified, so the race was not attempted blind. The generation
    fence for discarded in-flight results is pinned by the T-series
    (`test/connectivity_state_test.dart` + night builder tests). Recorded as
    a host-side limitation, not a pass claim. PASS (as worded on the row:
    "clears the gate immediately; no stale red re-arms" — both observed).

  Case B — offline shape
  - `svc wifi disable` (Pixel only; host curl unaffected) → `am force-stop` +
    cold start (new pid 25803) → actual logcat line: `Error: SocketException:
    Connection failed (OS Error: Network is unreachable, errno = 101), address
    = 192.168.1.13, port = 3689 (state: ConnectivityState.offline)` → home
    dump: cached Brass rows present, NO "Can't reach"/Retry (red nowhere;
    gate not persisted across process death — invariant 57), badge desc
    "Sync", band red px 0 → sync screen: banner exact `Colors.orange`
    (255,152,0)/`orange.shade100` (255,224,178) rows y606–720 with dump text
    "Offline - showing cached playlists" (cached list non-empty → rule
    satisfied; empty-list branch is unit-pinned, not exercised post-wipe).
    PASS. (errno 101 `offline` shape differs from the night AVD substitutes —
    per the row, a witness not a failure.)
  - `svc wifi enable` (reconnected, wlan0 192.168.1.148) → sync screen pull →
    `Fetched 13 playlists` → banner 0 px. Recovery observed.

  H2 (cellular shapes)
  - (i) carrier-blackhole: **host-blocked** — this Pixel has no cellular data
    (`dumpsys telephony`: mServiceState CS: OUT_OF_SERVICE DENIED
    (Videotron/PRTNR2), PS: OUT_OF_SERVICE; connectivity: only TRANSPORT_WIFI
    /IWLAN). The night-AVD carrier-blackhole substitutes (D5) and the
    T-series classifier tests stand as the substitute proofs. Not faked.
  - (ii) no-route shape: witnessed by the Case B cold start above — the same
    physical shape (no route to server): `(state: ConnectivityState.offline)`
    + silence + orange rule. PASS.

NOT VERIFIED
  - H2(i) as above (environment lacks the transport).
  - Empty-cache branch of the orange rule (needs a wiped DB — invariant-41
    rule unit-pinned).
  - The strict 10 s in-flight save race (see Case C).

DEVIATIONS
  - Case C's in-flight sub-race decomposed into (arm → clear → post-landing
    silence) instead of an overlapped save, per the dump-discipline
    constraint above. Disclosed here, not silent.

UNKNOWN
  - The app briefly backgrounded once mid-session (an edge-swipe misfire); no
    crash (pid 8307 survived, E/flutter 0) — harness action, not app behaviour.
  - `Fetched`/`Failed` lines appeared for a WorkManager retry at 17:20 without
    an app-visible trigger (scheduled worker) — expected, logged for honesty.

---

## PHASE H-13: COMPLETE (issue #13)

GO/NO-GO CHECK
  What it was: user consent for `pm clear dev.educoder.owntone_sync` after a
    fresh snapshot (maintainer consented in-session 2026-11-29).
  Did you run it:        YES
  What you observed: pre-wipe snapshot captured (shared_prefs + databases +
    files; DB: synced_playlists 1, synced_tracks 34, playlist_cache 13,
    pending_events 0, sync_history 12; prefs server_url `:3689`,
    selected_playlist_ids ["11"]) — the counts above are the durable record;
    the tarball was `/tmp` session data, not carried forward. `pm clear` →
    "Success".

OBSERVED
  - Fresh launch (pid 26678, `FlutterSharedPreferences.xml` absent) → home
    rendered "No music yet" + "Connect your server and sync a playlist to
    start listening." + "Set up sync"; zero red strings, 0 red/orange-ish px.
  - Hamburger → drawer: header "Not set up yet"; tapped "Sync"
    ([0,614][798,761], unconfigured → `SyncScreen` push per
    `app_drawer.dart:185-188`).
  - Unconfigured sync step: "Server Not Configured" + "Configure your OwnTone
    server URL to get started."; **Scan for servers** button
    [317,1402][763,1528] (filled button — sampled bg (240,244,248)) ABOVE
    "Enter address manually (advanced)" [215,1549][865,1675] (text button,
    bg (255,255,255)); zero red (strings + pixels). PASS.
  - Tapped Scan → Server Configuration screen (scan UI lives there;
    `server_config_screen.dart:562` `ElevatedButton.icon`).
  - Tapped "Scan for servers" button [63,847][1017,973] → +0.8 s dump showed
    candidates state: exactly ONE row, content-desc `My Music on hp-server —
    192.168.1.13:3689`, `class=android.widget.Button` and
    `clickable=true` (verified rows are the only tappable kind,
    `server_config_screen.dart:570-575`). No browsing-indicator snapshot was
    caught (scan completed in <0.8 s — browsing state renders a spinner +
    "Scanning the network…" per source, and the row landed within the
    window+2 s criterion).
  - Host comparison: `dns-sd -B _http._tcp` (running across the scan) saw
    **12 instances** (wled-*, red-lamp, powr316, pet-feeder, Kitchen,
    HL-L2405W, doorbell, bathroom_vent, hp-server). The app showed only the
    hp-server row — the ~11 noise instances were filtered (TXT verification).
  - Tapped the row → URL field text became `http://192.168.1.13:3689`,
    verdict "Connected to 192.168.1.13" rendered in green (sampled
    (56,142,60) — the server's 400 counting as connected, invariant 44),
    Advanced auto-expanded; **run-as prefs: `FlutterSharedPreferences.xml`
    did not exist → nothing saved before Save**. PASS.
  - Tapped Save [63,1798][1017,1942] (dump-verified) → screen closed, sync
    advanced to the folder step ("Storage Permission Required" / "Grant
    Permission" — URL→folder order, invariant 44); prefs read back
    `flutter.server_url=http://192.168.1.13:3689`. This was the only save. PASS.
  - Advanced-path witness (AC9): drawer → address row (192.168.1.13) →
    Server screen → expanded "Advanced: enter address manually" → URL field
    (pre-filled) + "Test connection" live beneath it; tapped Test connection
    → "Connected to 192.168.1.13". PASS.
  - Optional ≤API-29 TXT-unobtainable row: no such device available →
    recorded NOT OBSERVED.

NOT VERIFIED
  - Initial folder grant + first full sync (outside the row scope; app left
    unconfigured-for-storage pending the maintainer's restore decision).

DEVIATIONS
  - One mis-tap: tapped the scan section's SUBTITLE text (no-op) before the
    actual ElevatedButton — caught by re-dumping, no state change.

BUILD
  flutter analyze: 0 errors, 0 warnings (1 pre-existing info)
  flutter build apk --debug: PASS (2026-11-28 build under test, unchanged)

UNKNOWN
  - none beyond the harness notes below.

---

## DISCLOSURES (side effects on the maintainer's devices/server)

  - **Google Calendar was opened** on the phone mid-session by a coordinate
    tap issued under a wrong assumption about which screen was foreground
    (before the dump-before-every-tap discipline was tightened). The calendar
    task was force-stopped at teardown. **No events were created** — verified
    read-only via `content query` (all rows are synced holiday entries; no
    new user events at the top of the `_id` range). The exact triggering tap
    is unproven (UNKNOWN).
  - H-21 playbacks generated play-count events which the app reported to the
    OwnTone server on subsequent successful syncs (normal app behaviour; the
    harness itself sent GETs only). `pending_events` was 0 at the pre-wipe
    snapshot (flushed).
  - **App data wiped** via `pm clear` (maintainer consented in-session) for
    H-13; re-configured to `http://192.168.1.13:3689` by the pass itself. The
    pre-pass state (playlist selection "Brass", synced library, schedule) is
    NOT restored — **maintainer decision 2026-11-29: leave the app fresh, it
    is a test device** (storage folder grant therefore outstanding; the
    pre-pass backup tarball was `/tmp` session data and was not carried
    forward — nothing to restore from; re-adding the server URL and
    re-syncing Brass is the path if a configured device is ever needed).
  - Navigation-bar overlay toggled to 3-button mid-session and **restored to
    gesture nav** at teardown (had to `disable` three-button explicitly —
    `cmd overlay enable` left both enabled transiently). Final state verified:
    only `...navbar.gestural` enabled, no nav icons on screen.
  - `pubspec.lock` picked up a transitive-refresh diff (`matcher` 0.12.19 →
    0.12.20 + sha256 quote-format) from `flutter pub get` during the
    2026-11-28 build; **reverted on maintainer instruction 2026-11-29**.

## HARNESS NOTES (for the next session)

  - Sync-screen (and mid-animation server-screen) uiautomator dumps go BLIND
    (~6.6 kB text-less dumps) on the Pixel — Impeller surface (invariant 42).
    Workaround used: screenshot pixel sampling + logcat lines as witnesses;
    home/drawer/server-settled dumps are reliable.
  - Server screen right after IME dismissal intermittently drops the Save
    button from the dump and Save renders under the mini-player when Advanced
    is expanded — scroll (swipe 540,1250→540,850) then re-dump; Save appears
    at [63,1110][1017,1255].
  - The server screen's LAN scan temporarily blinds its dump for ~6 s; wait
    for `ProgressBar` to leave the dump before reading bounds.
  - Under gesture nav, edge-swipe-from-x=0 opens the SYSTEM back gesture /
    launcher, not the drawer — use the hamburger [11,139][137,265].
  - "Sync now" (drawer) routes through the WorkManager worker (~20 s failure
    cycle against a blackhole, Kotlin-side OkHttp): it produces NO Dart
    `(state: …)` line and NEVER raises the four red surfaces. The only raising
    sites are the three Dart `fetchPlaylists(userInitiated: true)` actions
    (banner Retry, Load Playlists [initial-setup only], sync pull-to-refresh).
  - The ESP32 bridge/logcat captures and `dns-sd -B` were all stopped at
    teardown; no serial or background processes left behind.

## CLOSE-OUT (2026-11-29)

Issue dispositions, per procedure §9 — all close comments carry the verbatim
witnesses; evidence paths in them were rewritten to the archive below:

  - **#21 CLOSED** (relaunch symptom "does not reproduce in post-fix build",
    with `dumpsys media_session` lines attached; maintainer approved the
    wording). `needs-host-tools` removed.
  - **#12 CLOSED** — all device-runnable rows passed; H2(i) carrier-blackhole
    recorded **host-blocked** (device has no cellular data) with the
    night-AVD + unit-test substitutes named in the close comment.
    `needs-host-tools` removed.
  - **#13 CLOSED** — all host-runnable rows passed; empty-state /
    `--mdns-no-*` / API≤29 sub-branches named as not-run (unit-pinned).
    `needs-host-tools` removed.
  - **#25 OPENED** — the ready-at-tail consumed-press finding (labels: none;
    repo uses issue *types*, not a `bug` label). Recorded in `blockers.md`
    (2026-11-28 entry).
  - **#11 UNCHANGED (open)** — continuity comment
    `https://github.com/jptrsn/owntone-sync/issues/11#issuecomment-7264412111`
    records every #11-relevant observation from this pass, what has now been
    ruled out (second AVRCP CT + companion app present ⇒ no key loss), the
    untested axes, and the next-session bench plan.

  **Evidence disposition (host reboot imminent, 2026-11-29):** per maintainer
  instruction, session working data (`/tmp/owntone-night/` — screenshots,
  logcat captures, tarballs, night scratch) is **not carried forward**; the
  verbatim witnesses in this report and in the GitHub close comments are the
  durable record. The one artifact retained for future #11 work is the ESP32
  firmware + serial bridge + `README-HARNESS.md` at `~/Documents/owntone-car/`.
  The four 2.5 GB PR-review worktrees are git-reproducible
  (`pr22-r1 9fd6517`, `pr22-r2 b2c153b`, `pr23-r1 0ae2e6c`, `pr24-r1 9d1f586`).

  **Docs touched by this pass:** `invariants.md` (invariant 57 gained the
  "Sync now is not a gate writer" RESOLVED CONCERN); `blockers.md` (#25 entry
  + summary line); this report.
