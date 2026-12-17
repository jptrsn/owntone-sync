# Invariants

**Load-bearing facts. Read before every phase. Do not undo anything here
without explicit approval.**

Each entry records something that was established the hard way, usually after a
defect. They look like details worth tidying up. They are not — each one is
holding something together, and the WHY explains what.

If you believe an invariant is wrong, write it up in `.agent/blockers.md` and
stop. Do not silently change it.

**RESOLVED CONCERN** fields exist because a later session independently
re-derived a worry that was already settled. If your concern matches one, it is
answered — proceed.

Numbers are assigned in discovery order and never reused, so they run out of
sequence within a section. Tests and commit messages cite them by number — **do
not renumber**.

---

## Index

**Playback** — 1 extrapolated `updatePosition` · 2 `play()` not awaited ·
3 the player owns the queue · 4 `setAudioSources` not `ConcatenatingAudioSource` ·
5 `playMediaItem` is a no-op · 6 tree-scoped content URIs · 7 `positionData` is
broadcast · 19 **one index space** (`sequence` is base order) · 23 restoring a
shuffle order · 24 A9 has two outcomes · 25 `playback_state` persistence ·
46 **the position never resets on a sequence re-emission; a restore anchors it** ·
56 **end-of-queue `completed` heals at the event funnel** (pause one microtask
deferred; resume from completed needs `seek(0)`; `queueExhausted` stays
error-only)

**Sync and statistics** — 8 event upload is not gated · 9 completion is a play,
never a skip · 13 the user-intent signal · 14 the position stream is the clock ·
15 play/skip thresholds · 26 UPDATE-first upsert · 27 server library is in flux ·
30 rating reconciliation scope · 39 **classify by type + errno only, never
message text** · 43 **the manual-sync guard blocks only a probed `offline`** ·
52 **the launch probe reports `pending`; a queued sync still gets a
subscriber** · 61 **the events-phase progress line carries the resolved
track title**

**UI** — 16 `PlayerScaffold` docks by layout, never overlay · 17 where the A9
notice is hosted · 20 `ScaffoldMessenger` is a hub · 21 album identity ·
22 row indicators stream, never mirror · 28 queue sheet swipe hazard ·
31 detail screens reload on sheet close · 37 server-URL changes compared
normalised, host change defaults to keep · 38 **`Expanded` only inside a
`Flex`** (`AppBar.title` is not one) · 40 **`reachable` is earned**; saving
drops to unverified · 41 offline renders nothing; unreachable is the only red
· 44 **first run is guided setup; any HTTP answer is a live probe; the
notification prompt waits for the first successful sync** · 45 **the app is
"Owntone Player"; the drawer is Sync / History / Settings + status header;
the version comes from the package** · 47 **detail headers: one layout owner
per visible scroll state** (`FlexibleSpaceBar` layers are independent) ·
50 **DateFormat literals are quoted**; a bare `a` is the AM/PM marker ·
51 **the launch load is `reloadAll()`**; an empty default tab must not
hide populated categories ·
 54 **playlist rows are lead-free**; the 32 px leading column exists only
 when supplied or current ·
 57 **red 'unreachable' requires a user request**; unrequested probes
 classify, never present ·
 58 **discovery is never a save path**; invariant 37 owns every save ·
 60 **the theme preference is untyped-read and the app shell's `home` is a test seam**

**Environment and tooling** — 10 server address · 11 `pending_events` is not
shell-readable · 12 scratch files location · 18 uiautomator quoting ·
29 **attach `flutter run` for rendering bugs** · 32 emulator paint wedge ·
33 triggering a sync · 34 cancelling a sync · 35 artwork cache and the 204 ·
42 the shared emulator: identity, disk, screencap lies · 53 **seeding
on-device data: run-as + base64 chunks, and the prefs list trap** ·
 55 **the `[BTKEY]` witness means a genuine key event; notification buttons
bypass `click()`** ·
 59 **`audio_service` is a patched local copy; the patch is the #11 fix**

**Tests** — 36 the suite and its CI gate · 48 the widget-test environment:
FakeAsync I/O and the shared FFI DB file · 49 the geometry guards are a
contract, not a snapshot

If you are touching playback order or the queue, read **19** twice: a session
once had that model exactly inverted and it cost a day. If you are debugging
anything visual, read **29** first. If you are touching connectivity or any
error surface, read **39–41** in order. If you are touching the
`playback_state` writes or the cold-start restore, read **25 and 46**
together: they were broken independently and the fix only holds as a pair.

---

## Playback

### 1. `updatePosition` emits the extrapolated player position

`audio_handler.dart`, in the `playbackEventStream` listener:
`updatePosition: _audioPlayer.position` — **not** `event.updatePosition`.

**WHY:** `audio_service` sends `(updatePosition, updateTime, speed)` to the
media session. Both the Android notification and `PlaybackState.position`
project the playhead forward from that triple, and `copyWith` stamps a fresh
`updateTime` on every emission.

**BREAKS IF UNDONE:** `event.updatePosition` is a sparse platform sample,
often frozen at the track-start value. Pairing a stale position with a current
timestamp resets the projection baseline, and the playhead snaps backwards.
(Found and fixed during Phase 1 verification.)

**RESOLVED CONCERN:** platform `PlaybackEvent`s arrive only every ~26–44s for
`content://` sources. This does **not** make position stall.
`PlaybackState.position` is a computed getter that extrapolates between events,
and `AudioService.position` emits on its own ticker. Verified on device: the
notification playhead advanced smoothly for ~60s with events that sparse. If a
seek bar stalls, the bug is in the handler's emission or in the `PositionData`
wiring — not in `AudioService.position`, and not a reason to find a different
position source.

**RESOLVED CONCERN (Phase 3):** while verifying stats on device,
`AudioService.position` was observed advancing smoothly in ~16–200ms steps
(e.g. 2:43→2:58→4:11→4:19→5:51 over the observed window) with `content://`
sources, while paused it held its last value exactly (4:11 frozen across three
dumps; 0:01 frozen on a paused track). Confirms the Phase 1 resolved concern:
the ticker-driven stream is a usable listening-time clock for the stats
recorder (see invariant 14). No stall was seen in ~80 minutes of playback.

**RESOLVED CONCERN (Phase 2):** the PlayerScreen "Bad state: Stream has already
been listened to" was in the `PositionData` wiring, not in position itself.
Root cause: `PlaybackController.positionData` exposed the raw `Rx.combineLatest3`
result — a single-subscription stream that cannot be re-listened after a
listener cancels. Reopening PlayerScreen re-subscribed and threw. Fixed by
having the controller own the one subscription and re-expose a `BehaviorSubject`
(see invariant 10). Seek-bar position advanced smoothly in real time in the
same session (4:01→4:17 over ~16s), confirming `AudioService.position` works.

### 2. `playCollection` does not await `play()`

`audio_handler.dart`: `_audioPlayer.play();` with no `await`.

**WHY:** `AudioPlayer.play()`'s future completes when playback **stops**, not
when it starts.

**BREAKS IF UNDONE:** awaiting it hangs `playCollection` for the entire
duration of playback.

### 3. The player owns the queue. There is no Dart-side queue list.

`queue` and `mediaItem` are derived from `sequenceStateStream`. `playbackState`
is piped from `playbackEventStream`.

**WHY:** this is the entire point of the refactor. §1.1 of the refactor plan
documents the original failure: a Dart list in `PlayerProvider` alongside a
player that had been handed a single-item source, so the player had no concept
of "next".

**BREAKS IF UNDONE:** auto-advance, notification next/previous, Bluetooth
controls, "add to queue", shuffle and repeat all silently stop working — the
exact bug set this project exists to fix. A parallel list has been
reintroduced once already, during a Phase 1 attempt, under the name
`_backingQueue`. Watch for it under any name.

### 4. `setAudioSources`, not `ConcatenatingAudioSource`

**WHY:** `ConcatenatingAudioSource` is deprecated in `just_audio` 0.10.x.

**BREAKS IF UNDONE:** an earlier attempt nested a `ConcatenatingAudioSource`
inside `setAudioSources([...])`, mixing two incompatible APIs, so
`currentIndex` no longer indexed what the code assumed. There is no later phase
scheduled to migrate this — it is already done.

### 5. `BaseAudioHandler.playMediaItem` is an empty default

**WHY:** `audio_service` provides a no-op implementation.

**BREAKS IF UNDONE:** routing playback through it produces silence with no
error at all — nothing throws, nothing logs, the track simply never starts.
The pre-refactor `PlayerProvider` did exactly this, which is why list-row taps
were dead before Phase 2. That class is long gone, but the trap is a property of
`audio_service` rather than of any code here: `playMediaItem` remains an
inviting-looking method that does nothing. Start playback through
`playCollection`.

### 6. Fast-path content URIs must be tree-scoped, built via `buildDocumentUriUsingTree`

`MainActivity.buildContentUriFast` builds
`content://<authority>/tree/<treeDocId>/document/<treeDocId>/<relativePath>`
with `DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId)`, where
`documentId = DocumentsContract.getTreeDocumentId(treeUri) + "/" + relativePath`.

**WHY:** the persisted grant from `ACTION_OPEN_DOCUMENT_TREE` only authorises
URIs that carry the tree (the `/tree/<treeDocId>/` prefix). A bare
`content://<authority>/document/<id>` URI is what `ACTION_OPEN_DOCUMENT`
produces, and reading one under a tree grant is denied with
`SecurityException: requires that you obtain access using ACTION_OPEN_DOCUMENT
or related APIs`. Verified on emulator-5554 for one file: the bare URI failed
`openFileDescriptor` with exactly that exception while the walk's
tree-scoped URI for the same file opened fine. Tree listing and writes keep
working because they go through `DocumentFile` objects derived from the tree
URI, which are well formed.

**WHY getTreeDocumentId, not lastPathSegment:** `treeUri.lastPathSegment` only
equals the tree document id when the stored tree URI is a bare tree URI. A
tree URI that already carries a `/document/` suffix would return the document
id instead, corrupting the built URI.

**BREAKS IF UNDONE:** every fast-path read is denied (SecurityException), all
tracks fall back to the O(directory-size) `findFile` walk, and any bare URIs
cached from a buggy build poison the DB. The `?: buildContentUriWalk(localPath)`
fallback must stay for tracks the fast path cannot resolve (no tree grant,
malformed stored URI).

**RESOLVED CONCERN:** `buildDocumentUriUsingTree` was previously declared
broken (an earlier version of this invariant claimed its `appendPath` produced
an unresolvable multi-segment document id). That was wrong — the original
failure came from passing the *relative path* as the `documentId` argument
instead of `treeDocId + "/" + relativePath`, misdiagnosed as a builder defect.
The builder emits exactly the correct tree-scoped form, with the document id
encoded as a single segment (verified byte-for-byte against the walk's
`DocumentFile.findFile(...).uri` on emulator-5554). Do NOT hand-roll the URI
around it again. Related safeguards: the DB v5 migration purges cached URIs
lacking a `/tree/` segment, and `TrackUriResolver` rejects any cached URI that
is not a `content://` URI containing `/tree/`.

### 7. `PlaybackController.positionData` is controller-subscribed, widget-shared

The rxdart combineLatest stream is listened to exactly once, by the controller,
and re-exposed through a `BehaviorSubject<PositionData>` (broadcast).

**WHY:** rxdart 0.28 `Rx.combineLatestN` returns a single-subscription stream
that **cannot be listened to again after a listener cancels** (verified on
device: open PlayerScreen → back → reopen → "Bad state: Stream has already been
listened to" rendered over the seek control). Any widget that `StreamBuilder`s
`positionData` directly on the raw combined stream will break on its second
mount. The mini player (Phase 4) will listen to the same stream too, so the
broadcast requirement is load-bearing.

**BREAKS IF UNDONE:** the PlayerScreen seek area renders an error widget every
time it is reopened; any second consumer of `positionData` throws.

---

### 19. There is exactly one index space: `sequence` (base order). `shuffleIndices` is the map to play order

just_audio 0.10.6's `currentIndex` is an index into `sequence` (base order) —
never a "play position". `seek(index:)` and the mutation APIs
(`insertAudioSource` :935, `removeAudioSourceAt` :947, `moveAudioSource` :954)
all take BASE indices. `shuffleIndices` is a list of BASE indices in play
order; `effectiveSequence` is that list re-indexed. `seekToNext()` /
`seekToPrevious()` (:1339-1350) are shuffle-aware at the Dart level:
`nextIndex` / `previousIndex` (:599-617) resolve the play-order neighbour and
`seek()` its base index.

Authoritative source, `~/.pub-cache/hosted/pub.dev/just_audio-0.10.6/lib/just_audio.dart`:
- :558 — `currentIndex` doc: "index of the current IndexedAudioSource in [sequence]"
- :2181 — `currentSource => sequence[currentIndex!]`
- :2184 — `effectiveSequence => shuffleModeEnabled ? shuffleIndices.map((i) => sequence[i]).toList() : sequence`

The two translations any play-order UI (the queue sheet) needs:
- highlight: `shuffleModeEnabled ? shuffleIndices.indexOf(currentIndex) : currentIndex`
- jump from row `i`: base index `shuffleModeEnabled ? shuffleIndices[i] : i` → `skipToQueueItem` / `seek(index:)`

Pitfall: `dumpsys media_session`'s "active item id" is ExoPlayer's play
position, not `currentIndex` — the two diverge under shuffle (observed 14 vs
21 in one session). Use the app's own log for ground truth.

**WHY:** the first Phase 5 draft inverted this model (treating `currentIndex`
as a play position), which poisoned the queue-sheet translations and three
fix-list verdicts (#1b, #2, #5). Proven on device 2026-09-24: five
consecutive shuffle auto-advances all matched
`next = shuffleIndices[(indexOf(cur) + 1) % n]`, and the system
notification's title matched `sequence[currentIndex]` — see
`.agent/phase5-handoff.md` §DEVICE SNAPSHOT.

**BREAKS IF UNDONE:** the queue sheet highlights the wrong row, jumps land on
the wrong track, and play/skip stats under shuffle attribute the wrong track.

**RESOLVED CONCERN:** "does the app-facing ExoPlayer timeline expose the
shuffled windows, making `currentIndex` a play position?" — no. On-device
proof above.

**RESOLVED CONCERN (Phase 6):** "can `enqueueCollection` batch its appends
via `setAudioSources`?" — no, not while preserving shuffle. just_audio 0.10.6
re-seeds the shuffle order to identity on every load (`just_audio.dart`
`ConcatenatingAudioSource._playlist` ctor:
`shuffleOrder ?? DefaultShuffleOrder() ..insert(0, children.length)`, then
`_shuffle(initialIndex:)` re-shuffles when shuffle is enabled), so a
rebuild-and-reload would silently replace the active play order. Keep
`enqueueCollection`'s item-by-item `addQueueItem` path. Measured 2026-09-28:
62 appends (Soul) finished in <2s on emulator-5554 (snackbar observed), no
visible stall — batching is not a performance need at this library size.

**RESOLVED CONCERN (Phase 5):** "call `shuffle()` and the platform re-orders"
— on just_audio 0.10.6 (Android/media3) it does **not**. Its
`setShuffleOrder` method-channel handler resolves the source by id from a
cache the top-level playlist (empty id) is never stored in, and silently
returns; the platform keeps the load-time order while Dart/UI state shows the
new one, until the next queue mutation. Fix (keep,
`OwnToneAudioHandler.setShuffleMode`): after `shuffle()`, push the order the
way every working mutation does — a concatenating call carrying the full
indices — via `routeInsertAtPlayPosition(currentPlayPos)` +
`moveAudioSource(current, current)` (same-index base move = no-op on the base
list, no-op on the play order). Device-verified: with shuffle ON the real
play order follows the Dart-side `shuffleIndices`.

**RESOLVED CONCERN (Phase 7):** "does `setShuffleModeEnabled(true)`
re-randomise the order?" — no: `just_audio.dart` :1239 never calls
`_shuffle()`. But the mirror fact matters: every `_load` (any
`setAudioSources`) **does** call `source._shuffle(initialIndex:)`, so the
order instance is re-seeded on every load. Harmless while shuffle is off;
fatal to persistence if ignored — a saved permutation must be re-seeded after
any rebuild (see invariant 23).

### 23. Restoring a persisted shuffle order: seed, enable, route, move

`audio_handler.dart` `restoreCollection` (Phase 7 item 1): load the saved
queue **shuffle-off** → `setLoopMode(saved)` → `seek(position)` →
`ShuffleOrder.seedIndices(savedPerm)` → `setShuffleModeEnabled(true)` →
`routeInsertAtPlayPosition(perm.indexOf(startBase))` +
`moveAudioSource(startBase, startBase)` → manual
`playbackState.add(copyWith(shuffleMode, repeatMode))` (the platform
`PlaybackState` event lags the mode change).

**WHY:** the platform (media3) learns `shuffleOrder.indices` only from
concatenating mutations that carry indices (`_toMessage`); `setShuffleOrder`
is a silent no-op for the top-level playlist (invariant 19, Phase 5). The
route+move pair is the same push every working mutation uses, and it also
pins the *current* play position so the restored index is both base-correct
and play-correct. The final manual `playbackState.add` keeps the UI's
shuffle/repeat icons consistent without a UI-driven mode toggle.

**BREAKS IF UNDONE:** a restored session re-randomises its play order (every
load re-seeds, entry 19's Phase 7 concern), or the platform keeps a stale
order so auto-advance diverges from the queue sheet. Device-verified
2026-09-28: force-stop mid-shuffle, relaunch, and the full 33-row queue order
matched `[queue_ids[i] for i in saved shuffle_indices]` element-for-element,
with position, shuffle and repeat restored.

### 24. A9 error handling has exactly two outcomes: advance or stop

`audio_handler.dart` PlayerException listener: out-of-range/stale index →
ignore; otherwise record `failedIndex` in `_failedIndices` and
`terminal = allFailed || loopMode == LoopMode.one || nextIndex == null`.
Terminal → `queueExhaustedStream` emits `allFailed` (every base index has
failed at least once) or `endOfQueue` (end of play order, repeat off), then
`stop()`. Non-terminal → `seekToNext()`. `_failedIndices` clears the moment
any track reaches `ProcessingState.ready && playing`.

**WHY:** `nextIndex` is null **only** at the end of the play order with
repeat off; repeat-one reports the current (already-failed) track, so
`LoopMode.one` needs its own clause or a dead track would retry forever;
repeat-all wraps, so only `allFailed` is terminal there. Advancing
`seekToNext()` (not `skipToNext()`) keeps the error path out of the
user-intent signal (invariant 13).

**BREAKS IF UNDONE:** one deleted file parks the player in an error state
forever (the pre-Phase 7 defect), or an unplayable tail loops.
Device-verified 2026-09-28: two consecutive mid-queue failures skipped
through and the next healthy track played; last-track failure with repeat off
stopped cleanly with a "Queue ended" notice; a single-track queue whose only
file was deleted stopped with the actionable "sync again" notice and a
working Sync action.

### 25. `playback_state` persistence: when it writes, and what restore may drop

`PlaybackController` (process-lifetime, `start()` from `main` before
`runApp`; restore is `unawaited(...)` — **never awaited** before `runApp`):
persists on (a) sequence-snapshot change — a non-empty queue becoming empty
*clears* the row, an empty snapshot with no prior queue must not wipe it
(cold-start seed vs `restorePlaybackState` read ordering); (b)
shuffle/repeat change; (c) position ticks ≥5000ms from the last persisted
value; (d) lifecycle `paused`/`hidden`. The row holds base-order `queue_ids`,
the `shuffle_indices` permutation, `current_track_id`, `position_ms`, modes,
and origin (kind/id/name for the "Playing from X" line).

`restorePlaybackState` never throws: tracks missing from the DB are dropped
from the queue, the permutation is remapped through the survivors (relative
order preserved), and the start index follows the surviving current track.

**WHY:** (a)'s empty-snapshot guard exists because `start()` subscribes
before `restorePlaybackState` runs — the first snapshot is the empty
cold-start seed, and reacting to it would erase the row restore is about to
read. (c) bounds write volume (the position stream ticks ~every 16–200ms,
invariant 14).

**BREAKS IF UNDONE:** restart loses the queue (pre-Phase 7), or the
cold-start seed wipes the saved state on every launch, or restore throws on
a partially-synced library and kills startup.

### 46. The persisted position never comes from a sequence re-emission: `PlaybackPositionTracker` resets only on a real current-track change, and a restore anchors it

`PlaybackController` tracks the live position in a `PlaybackPositionTracker`,
not a bare field: `onSnapshot` updates `currentTrackId` and resets the
position **only when the current track id actually changes** (the
controller's empty-snapshot branch sets it to `null` first, so replaying the
same track after a clear counts as a change); `onTick` applies the
invariant-25(c) rule against the last *persisted* value and stays suppressed
until the first persist has landed; `_persist(positionMs)` writes the value
it is given and only then calls `markPersisted(positionMs)`.
`restorePlaybackState` calls `anchor(record.positionMs)` and persists it
**after** `restoreCollection` returns.

**WHY:** just_audio 0.10.6 re-broadcasts the sequence state on every
playback event (`_currentIndexSubscription`, just_audio.dart:325) — the
sparse platform events (every ~26–44 s, invariant 1) *and* the whole
load/seek/setLoopMode burst of a restore, because the platform settles the
current index after the seek and events can still arrive after
`restoreCollection` has returned. The pre-fix code reset the tracked
position to zero on *every* emission and persisted that, so a restore's own
writes ended at 0, and a 30-s platform event zeroed the row under a playing
track — while paused no ticks flow to heal it (QA-11: row 0 after 61 s of
playback+pause and after both relaunches, while the live session held
10298 ms; the instrumented run showed ~10 zero-writes in the restore burst,
the last 1.2 s after `restoreCollection` returned). A re-emission with an
unchanged current track is not a track change, so it may not zero the
position.

**BREAKS IF UNDONE:** killing and relaunching the app loses the saved
position (QA-11), or a sparse platform event zeroes the row mid-playback and
the user loses their spot for the whole paused interval.

---

### 56. End-of-queue `completed` is healed at the event funnel; do not tidy it

just_audio leaves `playing` true through completion (its `play()` contract
leaves stopping on completion to the caller — just_audio.dart:1074-1078 —
and the platform event carries `playing` through), and audio_service maps
`completed` + `playing` to `STATE_PLAYING` (AudioService.java:606-607). So
the handler's `playbackEventStream` listener — the single funnel where
`completed` enters the app — must publish `playing: false` and pause the
platform (issue #21: the queue tail left `dumpsys media_session` at
PLAYING(3) with AudioTrack stopped, and a media-key PLAY toggled toward
pause). The `_audioPlayer.pause()` there is **deferred one microtask on
purpose**: just_audio dispatches events synchronously, so an inline pause
re-enters the firing subject (`Bad state: Cannot fire new event`,
witnessed by mutating T1). The `play()` override's `seek(Duration.zero)`
when `processingState == completed` is load-bearing too: without it the
`click()` → `play()` resume leaves the session PLAYING with a pinned
position and nothing audible, and the next key pauses (pre-fix device
witness in the #21 report). Issue #25 extended that rewind's coverage: it
must fire for `ready` at the tail as well — `processingState == ready &&
duration != null && duration > 0 && position >= duration` →
`seek(Duration.zero)` before `play()` (the restored tail: ExoPlayer raises
`completed` only once playback resumes and reaches the end, so a
force-stop/relaunch at the end can sit `ready` with position == length;
strict `>=` — a paused position strictly below length is a genuine resume
(A8) and must not rewind). Without the second branch the first external
PLAY from the restored tail is consumed by the heal (play-at-end completes
immediately → heal publishes `playing:false` + pauses) and only the second
press plays; T6 (red pre-fix by mutation) and T7 (mid-track resume control)
guard it. And `queueExhausted` stays A9-error-only
(24's two outcomes): natural completion must not emit it.

**WHY:** every one of those four details looks like something a future
session would "tidy" — the heal as belt-and-braces over `stop()`, the
microtask as pointless, the seek as redundant with `play()`, the
completion/stop heals as one helper. Each removal was run and has a
witness.

**BREAKS IF UNDONE:** remove the heal → stale PLAYING projection (the
#21 symptom) and a PLAY that pauses; inline the pause → `Bad state` throw
at the queue tail; drop the seek → resume-from-completed silently plays
nothing; drop the `ready`-at-tail rewind branch → the #25 wasted first press
returns (the first external PLAY from a restored ready-at-tail is consumed
by the heal, only the second plays — device witness in
`reports/25-ready-at-tail-heal-report.md`); route the completion heal
through `stop()` or emit `queueExhausted` on completion → 24's two outcomes
collapse and the "Queue ended" notice fires on ordinary playback.

**RESOLVED CONCERN:** "isn't this a duplicate of the `stop()` heal (A9)?"
No — the funnels are distinct (error path heals at `stop()`, completion at
the event listener) and verified independently: D1 (completion →
PAUSED(2), no notice) vs D4b (corrupt tail → PlayerException → NONE(0) +
"Queue ended" notice). Tests T1–T5 (`test/end_of_queue_projection_test.dart`,
fake platform double) guard all of it; mutation matrix in
`reports/21-end-of-queue-stale-projection-report.md`.

---

## Sync and statistics

### 8. Event upload is not gated

`BackgroundSyncWorker.kt` calls `syncEvents()` unconditionally.

**WHY:** it used to read `flutter.event_tracking_enabled` from
SharedPreferences. Phase 0 removed the toggle and all its Dart plumbing, so
nothing writes that key any more.

**BREAKS IF UNDONE:** the stored value freezes permanently and queued play/skip
events never upload again. Re-defaulting the pref to `true` does **not** fix
it — `getBoolean` returns the stored value whenever the key exists, and the old
Dart code persisted it, so any user who toggled it off is stuck. Deleting the
gate is the fix. `syncEvents()` already early-returns cheaply when
`pending_events` is empty.

**Side effect:** history rows now record `0` rather than `NULL` for
`plays_synced` / `skips_synced` when a sync uploads nothing. Render that as
"no events", not a bare "0 plays".

**RESOLVED (Phase 7, 2026-09-28):** the fresh-install `sync_history` column
defect (see `.agent/blockers.md`, 2026-09-24) is fixed. The v5→v6 migration
adds `plays_synced`/`skips_synced` only when absent (guard: v3-migrated DBs
already have them), deletes the orphaned `sync_history_playlists` children
written with `sync_id = -1` while the parent INSERT was failing, and creates
`playback_state`. Verified on device in all three shapes (v5 fixture → v6;
v5 + pre-existing columns → v6, no double-add; fresh install → v6) and a real
sync afterwards wrote a history row with non-null counts.

### 9. Natural completion is a play, never a skip

**WHY:** the original implementation called `skipToNext()` on completion, which
recorded a skip. Finishing a track you love told OwnTone you skipped it.

**BREAKS IF UNDONE:** wrong data is written to the user's server and corrupts
their smart playlists — the failure this whole feature exists to correct.

**NOTE FOR PHASE 3:** the handler exposes no signal for *why* a track changed.
A natural end and a pressed Next both surface as a sequence change. The stats
recorder must not guess; an explicit user-intent signal is required.

**RESOLVED CONCERN (Phase 3):** the signal now exists — see invariant 13
(`consumeUserInitiatedTransition`). Verified on device: eight natural
completions produced plays and zero skips; two explicit user moves (start new
collection, press Next) each produced exactly one skip.

### 13. User-intent signal for track changes

`audio_handler.dart` carries a sticky `_userInitiatedPending` flag exposed as
`consumeUserInitiatedTransition()`. Set by: `skipToNext()`; `skipToPrevious()`
(only the index-changing branch — the >3s "restart current" branch must NOT
set it); `skipToQueueItem()` (only when the index actually changes);
`playCollection()` (only when the new start track differs from the current
one). Cleared by: the A9 error-skip path and `stop()`. The stats recorder
consumes it once per mediaItem change: `true` = user moved on (skip candidate),
`false` = auto-advance / loop wrap / error skip / fresh start (never a skip).

**WHY:** the player exposes no reason for a sequence change (invariant 9). The
sticky-consume pattern survives the ordering where the flag is set before the
mediaItem emission lands, and the error-path clear stops A9 auto-advance from
being attributed to the user.

**BREAKS IF UNDONE:** the §1.2 bug returns — natural completion, A9 skips, and
loop wraps become indistinguishable from user skips, corrupting skip counts.

### 14. The position stream is the clock for listening time

`AudioService.position` (= `createPositionStream(steps: 800)`) emits every
16–200ms **while playing** and not at all while paused/stalled (audio_service
0.18.19; `PlaybackState.position` is a computed extrapolation, so ticks are
smooth). `PlaybackStatsRecorder` accumulates forward deltas ≤1000ms while
`playing`; larger forward jumps are treated as seeks and never count as
listened time; a backward jump >1000ms defers a reset until the next forward
tick of the same track.

**WHY:** without the ≤1000ms guard a forward seek is counted as listened time
and can trigger a false play; without the backward-jump deferral the first
tick of a new track would wipe the outgoing track's accumulator before its
skip/play is evaluated.

**BREAKS IF UNDONE:** stats are wrong for anyone who seeks or skips quickly —
the original defect class this feature exists to fix.

### 15. Play/skip thresholds and event flow

Play: written when listened time ≥ `min(0.9 × duration, 4 min)`, at most once
per pass (a repeat-one restart is a new pass). Skip: written only on a
user-initiated track change with `2s ≤ listened < threshold`. Pause, stop,
seek, and app backgrounding write nothing. Events are `PendingEvent` rows
(Unix **seconds**) in `pending_events`, written synchronously by
`PlaybackStatsRecorder` via `LocalDatabaseRepository.insertEvent`; the only
uploader is `BackgroundSyncWorker.syncEvents`, which runs on every sync
(invariant 8) and deletes rows after successful upload.

**WHY:** these are the spec'd semantics (player-ux-spec D1/D2) verified against
the server on device. The 2s floor stops pause-immediately noise; the 4-min cap
stops long tracks from requiring near-full listening for a play.

**RESOLVED CONCERN (Phase 3):** "did the app lose events on death?" — the
recorder writes to the DB synchronously at the moment of the threshold crossing
or the user move, before any UI work; rows survive process death by
construction (sqflite commit). Verified indirectly: events recorded over
~80 minutes of playback were all present in `pending_events` when the manual
sync ran (worker logged each of the 11 events).

### 26. Track upsert is UPDATE-first, and a re-download must invalidate the cached URI

`DatabaseHelper.kt` `insertOrUpdateTrack`: an existing `synced_tracks` row is
UPDATEd (never deleted-and-reinserted); `invalidateTrackContentUri(trackId)`
nulls the cached `content_uri`; `BackgroundSyncWorker` calls it after every
download.

**WHY:** re-downloading a track creates a **new MediaStore document id**; the
old cached URI points at the deleted document and is unplayable. Without the
invalidation the resolver keeps serving a dead URI (or falls back to the
O(directory-size) walk forever for that track). Device-verified 2026-09-28:
deleted a file, let a sync re-download it, and a URI diff of all 95 cached
URIs showed exactly one change — the re-downloaded track's. Resolver log:
"33 cached, 0 walked (33 tracks)".

**BREAKS IF UNDONE:** re-downloaded tracks are unplayable until the next
manual walk, or playback silently degrades to a full directory walk per queue.

### 27. Tracks removed server-side stay local; the server library is in external flux

A track that disappears from all selected server playlists is dropped from
`playlist_tracks` but **kept** in `synced_tracks` (and its file stays on
disk) unless `prefs "flutter.delete_orphaned_files"` is true (default false —
an explicit Sync Options toggle). The server is curated by other users: during
Phase 7 the Soul playlist shrank 62→59→55 across syncs, and four Brass/Soul
tracks vanished server-side mid-verification.

**WHY:** this looked twice like a sync defect ("0 downloads despite deleted
files" — the deleted tracks were no longer download candidates; "Soul lost
tracks" — they were never deleted locally). It is not: the app's job is to
track membership, and local files are the user's. The v6 migration's orphan
cleanup is about `sync_history_playlists` children (see entry 8), **not**
about `synced_tracks` — do not conflate the two when reading old notes.

**BREAKS IF UNDONE:** "fixing" this by deleting local rows/files on
membership loss would destroy the user's library whenever another user edits
a shared playlist.

---

### 30. Rating reconciliation only reaches tracks in selected playlists, or with pending edits

`BackgroundSyncWorker` adjusts ratings in two passes: (a) the playlist loop,
which sees every track of the currently selected playlists, and (b) the
coverage sweep, which iterates **only `pending_track_edits` rows** (one
`getTrack` per remaining edit) and pushes the ones whose `base_value` still
matches the server. A track with no pending edit that is in no selected
playlist is never touched: its local `rating` silently diverges from the
server until it (or an edit on it) re-enters scope. Phase 8 verification saw
exactly this: 874/876, dropped out of the selected playlists, kept stale
local ratings through several syncs with no log line.

**WHY:** this reads like a sync defect ("server 55, local 80, and it just
sits there") but it is the designed scope: local library = selected playlists
+ local edits. Do not "fix" it by sweeping the whole `synced_tracks` table
each sync — that would add one HTTP request per track per sync.

**BREAKS IF UNDONE:** widening the sweep to all local tracks, or deleting
`pending_track_edits` rows outside the push-success path, would either hammer
the server or strand user edits (the row is the retry record — see the
worker's comment: a failed push must keep the row for the next sync).

---

### 39. `classifySyncFailure` classifies on exception TYPE and `OSError.errorCode` — never message text

The whole of U1's state model rides on one pure function
(`lib/utils/connectivity_state.dart`), with every platform-specific detail
confined inside it:

- `SocketException` with `osError.errorCode` 101 (ENETUNREACH) or 113
  (EHOSTUNREACH) → `offline`
- `osError.errorCode` 111 (ECONNREFUSED) or 110 (ETIMEDOUT), a dio timeout
  type (`DioExceptionType.connectionTimeout`/`sendTimeout`/`receiveTimeout`),
  or a bare `TimeoutException` → `unreachable`
- `DioException` with `response != null` (the server answered) → `reachable`
- everything else → `offline`

In this SDK (Dart 3.11.5) `SocketException.osError` is an `OSError?` with
fields `message` and `errorCode` — **`errorCode` is the errno** (there is no
field named `errno`, and the class is not `OsError`). The pinned dio
(5.9.0, `pubspec.lock`) wraps a refused or reset connection as
`DioExceptionType.connectionError` carrying the `SocketException` in
`DioException.error`, and leaves `response` null when the server never
answered. Its timeout types are built with `error` null (io_adapter's
connectTimeout `onTimeout`, response_stream_handler's receive timer), so the
classifier reads `DioException.type` for them — unwrapping `error` would
lose the signal.

**WHY:** the message text lies. With `:3689` configured, the live device
logged `port = 44430` and `port = 48998` inside exceptions whose errno was
correctly 111. Substring matching on "refused"/"unreachable" would pass in
the test and flip the state when the OS rewords a message (ux-refactor §3
G1). The `unknown → offline` mapping carries over the U0 rule: what cannot be
proven is not asserted — unclassified is not the same as failed.

**BREAKS IF UNDONE:** parsing message text re-arms the false-fault report;
mapping unknown to `unreachable` turns every novel failure mode (DNS, VPN,
proxy) into a red badge — exactly the state the user complained about.

**RESOLVED CONCERN:** "why not a connectivity package?" — the pure function
is the designated single swap point if errno proves unreliable; adding a
dependency was excluded from U1 by user decision.

### 43. The manual-sync guard blocks only a probed `offline`: the unverified window and a stale `reachable` both let the attempt through

The Phase U2 offline guard is a pure function,
`shouldBlockManualSync(state, lastProbeResult)` in
`lib/utils/connectivity_state.dart` — `true` only when `state` is `offline`
**and** `lastProbeResult` is `offline`. `SyncProvider._lastProbeResult` is
written only by a `fetchPlaylists` that **completed** (success → `reachable`;
classified failure → the classification) and is nulled by `setServerUrl` —
the save drops the probe result exactly as it drops the state (invariant 40).

- `startSync()` checks `manualSyncBlocked` first and returns
  `offlineSyncRefusal` before any channel call: no WorkManager run is
  enqueued, so **no `sync_history` row is written**. The disabled control
  (Sync button + drawer "Sync now", each carrying the helper sentence) is the
  primary surface; the `startSync` refusal is the belt-and-braces guarantee
  for a tap that slips past the disabled state.
- The guard does **not** block two situations, and this entry encodes why:
  - **unverified `offline`** (`lastProbeResult == null`) — right after a save
    and before the cold-start fetch resolves. No probe has established
    absence, so blocking would assert a fault that cannot be proven
    (invariant 39's unknown rule) and would disable the one control the
    retry→save recovery flow (invariant 40) needs to work: save the
    corrected URL, then tap Sync.
  - **a stale `reachable`** — a worker completion for a run started against
    the previous server (blockers.md 2026-10-10). It can only be produced by
    a run that reached a server, so a route existed; at worst the attempt
    fails for a real reason, and that row is the same class of record the
    sanctioned `unreachable` retry writes.
- The guard covers the **manual** start only. Scheduled (WorkManager) runs do
  not pass through `startSync()` and still write a failed row while offline
  (phase-u2 report; a candidate for a later phase, deliberately not widened
  here).

**WHY:** the user's complaint behind the phase: a manual sync away from the
LAN was logged as a fault. The normal away condition must not write a History
row, while a real fault (dead server, wrong address) must keep its working
retry and its record.

**BREAKS IF UNDONE:** keying the guard on `state == offline` alone (the
literal spec wording) blocks the retry→save recovery flow and flash-disables
the control on every online cold start; dropping the `setServerUrl`
invalidation lets a save inherit the previous address's classification — a
stale `offline` would disable Sync against a new, never-probed host; letting
`startSync` enqueue past the refusal re-arms the failed-row logging this
phase exists to stop.

---

### 52. The launch probe reports `pending` (ENQUEUED/BLOCKED) work, and a pending sync still gets a subscriber

`MainActivity`'s `getSyncWorkState` (the platform side of
`SyncProvider.checkIfSyncRunning`) returns the `sync-task` work's state, not
a bool: `running` (RUNNING), `pending` (ENQUEUED **or BLOCKED** — scheduled
work always carries a network constraint, so once its delay has elapsed but
the network has not, it sits in BLOCKED), or `none`. `checkIfSyncRunning`
subscribes to the progress EventChannel for `running` **and** `pending`, but
flips `_isSyncing` only for `running`: the first *progress* event, which
arrives when the worker starts, is what turns the in-app progress/cancel UI
on (`sync_screen.dart` gates on `isSyncing && syncProgress != null`), so a
queued-idle sync never masquerades as a running one.

**WHY:** a scheduled sync is ENQUEUED for most of the window before it
fires. The old probe (a bool, RUNNING-only) made that window invisible at
cold launch: no subscription → when the work fired and completed,
`broadcastSyncComplete` posted to a null `eventSink` and was dropped →
`_onSyncCompleted` never ran → the in-memory playlist list kept its pre-sync
counts while every live-DB surface (playlist detail, History) showed the
post-sync truth, and the drawer's "Last synced" line and the connectivity
state (invariant 40) stayed stale too. Reproduced on device 2026-10-22
(list 8 / detail 2; blockers.md 2026-10-22) and the fix verified on the same
rig (`stale-playlist-count-fix-report.md`): launch while ENQUEUED → `pending`
probe → subscription → worker completes → Dart logs "Sync completed with
status: success" → the Playlists tab auto-refreshes with no tab switch. The
completion refresh's other half of the same defect class: `_onSyncCompleted`
reloads via `reloadAll()` — a sync rewrites every selected playlist's
membership, so the other three tabs' counts are just as stale as the
visible one. This supersedes invariant 51's WHY tail, which described
`loadData()` there as deliberate.

**BREAKS IF UNDONE:** narrowing the probe back to RUNNING (or to a bool)
re-arms the dropped-completion defect for every launch that lands in the
ENQUEUED window — for a scheduled sync that window is the norm, not the
exception. Not subscribing for `pending` "to save" an idle channel is the
same hole: the subscription is what carries the completion. Flipping
`_isSyncing` on for `pending` to "make the UI show something" is a UX
regression (progress/cancel for a sync that hasn't started) — and "fixing"
that by narrowing the probe instead re-arms the hole. The launch-time
`registerBackgroundSync()` re-enqueue (REPLACE) runs in native `onCreate`,
before the Dart probe — that ordering is what makes the ENQUEUED-at-launch
case see the work. Guard: the pending-probe test in
`test/sync_provider_connectivity_test.dart` (cites this entry).

**KNOWN RESIDUAL** (deliberately unfixed, see blockers.md 2026-10-22): work
*enqueued after launch* (a schedule saved while the app is open) gets no
re-probe, so its completion is dropped until the next cold launch's
`reloadAll()` self-heals it. Rare and self-limiting; a resume-time refresh
(option b in the blockers entry) would close it but needs a silent-reload
variant of `loadData`/`reloadAll`, a UX decision, not a one-liner.

---

### 61. The events-phase progress line carries the resolved track title, not the bare id

`BackgroundSyncWorker.syncEvents` resolves titles for the whole event batch
in **one** `dbHelper.getTracksByIds(...)` call before the per-track loop,
and each `updateProgress` passes `trackTitles[trackId] ?: "Track $trackId"`.

**WHY:** the progress line was `"Track $trackId"` — a bare numeric id — and
the user asked for the title (2026-12-17; report
`sync-progress-track-title-report.md`). The lookup is one chunked local
query, not one `getTrack` per group: invariant 30's no-per-track-extra-work
rule is about HTTP (this adds none), but the same shape applies to local
I/O — one batched call, not N. It is wrapped in try/catch because a
title-lookup failure must not fail the event upload — the per-track
`?: "Track $trackId"` fallback also covers tracks whose local row is gone
but whose events are still pending (invariant 27/30).

**BREAKS IF UNDONE:** "tidying" the `getTracksByIds` call away (it looks
like redundant I/O for a cosmetic string) re-arms the bare-id line for every
sync with queued events; dropping the try/catch lets a DB hiccup during the
events phase take the whole batch down to ids (or worse, surface as an
upload failure); deleting the fallback strands orphaned events with a null
subtitle. Device-verified 2026-12-17 on the user's Pixel 6: a real sync of
35 queued events showed the title line per group — "Acousticon Theme" at
group 9/34 and "Black Ice" at 27/34, each matching that group's own
`synced_tracks` row (frame + log cross-check in the report).

---

## UI

### 16. `PlayerScaffold` docks the mini player as a layout child (Column), never an overlay

`player_scaffold.dart`: `Scaffold` whose body is
`Column[Expanded(screen body), SafeArea(top: false, MiniPlayer())]`.

**WHY:** `Scaffold.bottomSheet` and `Positioned` both *overlay* the body
without insetting it — the list's last rows render under the mini player and
the final row is not fully tappable (the B4 requirement). A `Column` child
reserves real layout space. `MiniPlayer` returns zero height when no
`mediaItem`, so at idle the list uses the full height.

**BREAKS IF UNDONE:** bottom list rows hidden behind / under the player
strip; "last row of every list fully tappable" fails. Verified on device in
Phase 4 (Brass detail + 233-row Tracks tab).

**ADDENDUM (Phase U2):** all six drawer destinations (Sync, Schedule, Server,
Storage, History, About) are now `PlayerScaffold`s — that wrap is why the
mini player survives navigating to them; the docking rules above are what
make the wrap safe (real layout inset while playing, zero height at idle).

**ADDENDUM (Phase U4):** the U4 drawer regroup moved the four configuration
screens (Server, Storage, Schedule, About) under a single Settings screen
(`settings_screen.dart`), which is itself a `PlayerScaffold` — the wrap on
each screen is unchanged, and the mini player was observed docked on
Settings while a track played (invariant 45).

### 17. The A9 skipped-track notice: home route when the sheet is closed, in-sheet when it is open

Both `LibraryScreen`'s `State` (home route, mounted for the app's lifetime)
and `NowPlayingSheet`'s `State` subscribe to `PlaybackController.skippedTrack`
— a broadcast stream the handler feeds from the error listener by resolving
`PlayerException.index` against the sequence (the item tag, unambiguous even
though the player has already auto-advanced). Each shows the one-line text
`Skipped "<title>" - could not be played` (3s, non-modal) with its own 5s
same-track-id dedup. Exactly one shows: the library early-returns while
`nowPlayingSheetOpen`; the sheet's subscription only exists while the sheet
is mounted. The sheet shows via its **own** `ScaffoldMessenger` (GlobalKey;
see invariant 20) — not `ScaffoldMessenger.of(context)`, which resolves to
the app-level ancestor messenger whose snackbar renders behind the modal
sheet.

**WHY:** hosting it on a per-screen widget would kill the notice the moment
the user is on any other screen; the home route always stays mounted, and the
app-level ScaffoldMessenger renders the snackbar over the **topmost**
route's scaffold (verified: shown while a detail route was on top). The
in-sheet host (Phase 5) is required because a sheet over Library is the
*normal* state while music plays — home-route-only would drop the notice on
the floor exactly when an unplayable track fires (plan §Phase 5, "inherited
from Phase 4").

**RESOLVED CONCERN (Phase 4):** "a snackbar shown from a lower route never
renders while another route is on top" — FALSE. That conclusion was a
detection artifact: uiautomator dumps attributes whose values contain `"`
with *single-quoted* delimiters (`content-desc='...'`), so double-quoted
attribute regexes miss the snackbar node (see invariant 18). With raw
substring detection the snackbar was visible on the topmost route every time.

**RESOLVED CONCERN (Phase 4):** a snackbar shown while a pushed route is on
top does **not** re-appear on the lower route after that route is popped
(checked mid-display window; no route-disposal logic found in the 3.41.7
scaffold source — mechanism unknown). Accepted: A9 is a 3s transient notice
and the spec does not require it to survive route changes. Do **not**
re-engineer a custom toast layer for this.

**RESOLVED CONCERN (Phase 4):** custom overlay approaches were tried and
rejected on Flutter 3.41.7: (a) entries inserted into the *navigator's*
overlay are dropped when the navigator rebuilds its entries on route
push/pop; (b) entries in a *separate* app-level overlay above the navigator
survive, but the new "theater" architecture re-stamps z-order of route
content on route changes and paints it *above* the static entry (entry stays
mounted, goes invisible). The standard snackbar is the right tool.

**RESOLVED CONCERN (Phase 4), framework quirk:** on Flutter 3.41.7 a
`Scaffold` that has a `floatingActionButton` suppresses ScaffoldMessenger
snackbars (A/B verified with quote-free snackbar text: FAB present → no
snackbar; removed → snackbar renders; no exception). If a later phase adds a
FAB to a scaffold that also shows snackbars, expect this.

**RESOLVED CONCERN (Phase 5):** the in-sheet notice was invisible —
`_onSkippedTrack` fired and `showSnackBar` was called without throwing, but
no snackbar appeared. Root cause: `ScaffoldMessenger.of(context)` from the
sheet's State context uses `findAncestorStateOfType` (ancestors only), but
the sheet's own `ScaffoldMessenger` (created in `build()`) is a
**descendant** of that context, so the call reached the app-level ancestor
messenger whose snackbar renders behind the modal sheet. Fix:
`GlobalKey<ScaffoldMessengerState>` on the sheet's own messenger, then
`currentState?.showSnackBar` (invariant 20). Verified on device: pixel band
at the sheet bottom with the enter animation across two captures; library
path (sheet closed) re-verified the same way. Harness note:
`uiautomator dump` missed the 3s snackbar (the dump waits for window idle;
the sheet's position ticker delays it, so the snapshot lands after the
notice dismissed) — a fast `screencap` row-mean dark-band check is the
reliable presence check here.

### 20. `ScaffoldMessenger` is a hub; the snackbar is rendered by a registered descendant `Scaffold`

Flutter 3.41.7 (`material/scaffold.dart`): `ScaffoldMessengerState` holds the
snackbar queue; `_updateScaffolds()` forwards it to the **Scaffold states
registered with it**, and the Scaffold renders it in its own snackbar slot
(`ScaffoldState._updateSnackBar`). `showSnackBar` asserts if no descendant
Scaffold is registered. `ScaffoldMessenger.of(context)` is
`findAncestorStateOfType` — **ancestors only**. A modal sheet that shows
snackbars must own a `ScaffoldMessenger` wrapping its own Scaffold and hold
a `GlobalKey<ScaffoldMessengerState>` to it; from the sheet's State context,
`.of(context)` cannot reach the sheet's own messenger (a descendant) and
hits the app-level one instead — whose snackbar renders behind the modal
barrier and is invisible.

**WHY:** the A9 in-sheet notice was invisible for exactly this reason
(invariant 17, Phase 5).

**BREAKS IF UNDONE:** a snackbar call from a sheet's State via
`.of(context)` silently targets the wrong messenger — no exception, no
log; the notice just never appears.

### 21. Album identity is (album, album_artist, year); artist membership is `artist = X OR album_artist = X`

The synced library contains same-named albums by different artists (nine
distinct albums named "Brass" among 95 tracks). `getTracksByAlbum(album,
{albumArtist, year})` narrows to one displayed album row; `AlbumDetailScreen`
carries `albumArtist`/`year`; `MediaItem.extras` carries `albumArtist`/`year`
so the sheet's "Go to artist"/"Go to album" can disambiguate (the MediaItem is
the only identity source available there). `getAllArtists` counts with the same
`artist = X OR album_artist = X` rule as `getTracksByArtist` (feature credits
like "Too Many Zooz feat. Joshua Gawel" have `album_artist = "Too Many Zooz"`),
so a row's "N tracks" matches its detail screen.

**ADDENDUM (2026-10-12, QA-2):** the **search screen's artist rows** use the
same rule too (`searchLibrary`'s artist query counts each matched artist
string with the `getAllArtists` correlated subqueries, not a plain
`GROUP BY artist` count). A plain group-by count undercounts an artist with
feature credits — observed on the user's Pixel 6: search "Thundersmack"
showed 4 tracks while the browse Artists tab and the artist detail showed 5
(the row opens `ArtistDetailScreen` and its menu Play/Shuffle/queue all use
`getTracksByArtist`, so an undercounting row advertises fewer tracks than it
queues — the exact defect this entry's original rewrite fixed for browse).
Guarded by `test/database/database_migration_test.dart`
(`searchArtistCountLifecycle`).

**WHY:** name-only matching is a pre-existing defect Phase 6's surfaces made
visible (a row advertising "1 track" queued 13 tracks). The artist row count
originally used plain `GROUP BY artist` and disagreed with the detail screen
(12 vs 13).

**BREAKS IF UNDONE:** album rows whose detail/queue contents don't match the
row's count; "Go to album" from the sheet opening an empty or wrong album.

### 22. Row now-playing indicators stream from `controller.mediaItem`; never mirror the current track id into a notifier

Each `TrackRow` (`library_rows.dart`) runs its own
`StreamBuilder<MediaItem?>` over the handler's `mediaItem` subject and compares
`mediaItem.id == track.id.toString()`. No screen or list keeps a copy of
"which track is playing" (spec §5 Phase 6 requirement).

**WHY:** `mediaItem` is a `BehaviorSubject` (broadcast) and already feeds the
mini player and the NowPlayingSheet, so many concurrent subscriptions are the
expected shape. A ChangeNotifier mirror of the current id would desync per
list (the §1.1 failure class), and a single-subscription stream per row would
crash the second mount (invariant 7's failure mode).

**BREAKS IF UNDONE:** stale or absent indicators on lists mounted after
playback started; or "Stream has already been listened to" when a row re-mounts.

### 28. The queue sheet list is a `ReorderableListView` — fast swipes reorder the queue

The queue sheet rows are `Dismissible` children of a `ReorderableListView`.
A fast, long swipe (observed: ≥1200px in ≤400ms) is interpreted as a reorder
drag, not a scroll, and **silently rewrites the live shuffle permutation**
(which then persists via invariant 25). Also: the sheet auto-scrolls to the
current row on open — scroll to the absolute top before reading the order.

**WHY:** during Phase 7 verification the "restored queue order" appeared
corrupted three times before the reorders were identified as the cause; the
expected-order computation was right, the device order had legitimately
changed. For UI automation: scroll the queue with short swipes (~400px,
≥300ms), or read the order from the DB (`playback_state.queue_ids` +
`shuffle_indices`) instead of the sheet.

**BREAKS IF UNDONE:** verification reports chase a phantom ordering bug; or a
casual UI test silently scrambles the user's queue.

---

### 31. Detail/search screens reload their list when the Now Playing sheet closes

The Now Playing sheet commits a rating via `PlaybackController`, which only
notifies the `BrowseProvider` (library/search *index* data). The
**detail screens keep their own `_tracks` list** (`playlist_detail_screen`,
`album_detail_screen`, `artist_detail_screen`) and the search screen keeps
`_result`; none of them watch the rating. Each of the four now holds
`late final PlaybackController _controller`, adds a listener on
`nowPlayingSheetOpen` in `initState`, and re-runs its own `_loadTracks()` /
`_search(_query)` when the flag goes false (listener removed in `dispose`).

**WHY:** Phase 8 verification found that rating a track on the sheet and
closing it left the row behind the sheet showing the **stale** "Rated x of 5"
(or no rating) until a manual refresh — the sheet updated, the screen under
it did not. The fix is the sheet-close reload above.

**BREAKS IF UNDONE:** removing the listener (or the `nowPlayingSheetOpen`
flag flips in `player_screen.dart`) re-opens the stale-rating gap: the user
rates a song, the star on the row doesn't change, and it looks broken. Any
new screen that keeps its own track list and sits under the sheet needs the
same wiring.

---

### 37. A server-URL change is compared after normalisation; only a host change may wipe, and keeping is the default

`server_config_screen.dart` decides what a save does by comparing the
normalised old and new values (`parseServerUrlIdentity` in
`lib/utils/server_url.dart`: trim, lowercase scheme and host, strip trailing
`/`, absent port → scheme default 80/443). Three outcomes: normalised-equal →
save silently; same **host** (port/scheme/path changed) → save, no wipe;
different host → a "Different server?" dialog in which **Keep library is the
primary (Elevated) action** — a home server getting a new DHCP address is at
least as likely as a genuinely different server. "Start fresh" leads to the
existing Keep Files / Delete Files dialog. Every save path calls
`SyncProvider.clearError()`, and the wipe path additionally runs
`BrowseProvider.reloadAll()` (all four categories) before closing the screen.
The LAN scan (issue 13) adds no save path: tapping a discovered candidate
only fills the URL field and runs the existing probe — see invariant 58.

**WHY:** the pre-U0 defect (ux-refactor §3 G6): any text change — including
re-entering the already-configured URL with a trailing slash or stray space,
or *restoring* the correct URL after a mis-edit — raised the destructive
dialog that wipes all synced playlists, tracks, and history. The wipe is
justified only for a different server: OwnTone track IDs are server-assigned,
so metadata from another server is meaningless; a same-host change is the same
machine, and a cosmetic change is no change at all. `reloadAll` (not
`loadData`) is required after the reset because `loadData` reloads only the
*current* tab while `hasContent` spans all four lists — a current-tab-only
reload leaves the other tabs showing stale rows and keeps the tabbed UI up on
an emptied DB (the desync the UX review observed after a wipe).

**BREAKS IF UNDONE:** comparing raw strings (or dropping the default-port /
trailing-slash rules) re-arms the wipe on a typo fix or a router DHCP change
and destroys the user's library; demoting Keep library below the destructive
option puts the wipe under the finger rest; a current-tab-only reload after a
reset re-opens the stale-rows desync.

**RESOLVED CONCERN:** "why can't whitespace be device-tested?" — the form
validator runs on the raw field text and rejects leading whitespace
(`startsWith('http://')`) and trailing whitespace (`Uri.parse`), so whitespace
never reaches the save path through the UI; the rule is covered by
`test/server_url_test.dart` instead. The pre-filled example URL
(`http://192.168.1.100:3689`) is still saveable text — U3 (first run) turns it
into a hint; do not fold that into server-config work.

---

### 38. `Expanded` / `Flexible` only inside a `Flex`. `AppBar.title` is not one.

`Expanded` and `Flexible` are `ParentDataWidget`s: they do nothing themselves,
they write flex parent data **onto their parent's** layout. Placed anywhere but
as a direct child of a `Row`, `Column` or `Flex` they throw at layout:

```
Incorrect use of ParentDataWidget.
Expanded widgets must be placed directly inside Flex widgets.
```

Slots that take a single child and are **not** flex containers therefore reject
them — `AppBar.title`, `AppBar.leading`, `Scaffold.body`, `Padding.child`,
`Center.child`, `SizedBox.child`, any `ListTile` slot. A widget that should fill
its slot needs no wrapper: these slots already hand their child the available
width. To tune an app-bar title's horizontal extent, use `titleSpacing`.

**WHY:** `search_screen.dart` shipped `title: Expanded(child: TextField(...))`,
so the search field never rendered — a red error widget in debug, an inert grey
box in release. Search was completely unusable on the user's install: no field,
so no query could be typed. Nothing downstream was wrong (navigation, the 300 ms
debounce, and `searchLibrary`'s escaped `LIKE` were all verified correct against
the live device DB).

**BREAKS IF UNDONE:** re-wrapping a single-child slot in `Expanded` silently
deletes that part of the UI in a release build. There is no compile-time or
`flutter analyze` signal — this is a runtime parent-data contract.

**RESOLVED CONCERN:** "why did three verification passes miss it?" — the failure
is console-only. `flutter analyze` cannot see it. `uiautomator` dumps report a
node tree that looks plausible even when the subtree is an error widget, and
screencaps cannot distinguish a rendered field from an error box. This is the
third defect in this project with that signature; see entry 29 — **a rendering
or layout claim requires an attached `flutter run` and a clean `E/flutter`
console**, not a screenshot. Corollary for any UI sweep: exercise the screen's
primary input, don't just measure that boxes exist.

---

### 40. The four-state model: `reachable` is earned, saving drops to unverified, non-proving runs keep state

`SyncProvider.connectivityState` (the enum lives in
`lib/utils/connectivity_state.dart`) is the only thing the UI reads about the
network. The raw error string is kept in memory (`SyncProvider.lastError`)
for logs and future surfaces — no current reader — never to a widget.

- `reachable` is set by a playlist fetch that reached the server (an HTTP
  success or an error status — the connection worked), or by a sync run
  completing with `success`/`partial`.
- Reachability is not freshness: whether the displayed list is what the
  server just sent is `SyncProvider.lastFetchSucceeded` — set by a
  successful fetch, cleared by a failed one and by saving a URL. The Sync
  screen's row styling reads it, not the state.
- A sync run that does not complete with `success`/`partial` (failed,
  cancelled, skipped, interrupted) **keeps** the previous state — including
  a fresh `reachable`; its message goes to logs only.
- `setServerUrl` is the only save-transition owner: it drops the state to
  the unverified rendering (`offline` when configured, `unconfigured` when
  not) and invalidates list freshness. Saving an address does not prove it
  works; the fetch has to prove it.
- A save beats an in-flight fetch: `fetchPlaylists` fences its state writes
  with a fetch generation that `setServerUrl` bumps, so a result (success or
  failure) for the address being replaced is dropped. Without the fence the
  documented retry→save recovery flow (the banner's Retry still timing out
  when the corrected URL is saved) re-arms `unreachable` — or asserts
  `reachable` with the old server's list — for the new host.
- The classification boundary is the network call: a local cache-write
  failure after the server answered is logged and keeps `reachable` + list
  freshness; the next fetch retries the write. The generation fence covers
  everything after the check, including the cache write; the cache
  additionally carries no server identity - it is server-agnostic by design
  and is rewritten by the next successful fetch, so no per-server cache
  fence exists or is needed. A 200 body that fails to parse is **still
  classified**: it throws inside `getPlaylists` (dio's transformer or the
  generated `fromJson`) and the response object does not reach the
  classifier on that path (dio discards it on the transformer failure; the
  throw discards it on the parse failure), so the classifier cannot prove
  the server answered and falls to `offline` per invariant 39's unknown
  rule.

**WHY:** pre-U1 the whole model was one `String? _lastError` plus one bool,
and every failure mode rendered as a fault. Unreachable is the *normal* state
for a music app away from the LAN; the UI must tell apart "cannot reach that
server" (a fault), "no network" (normal), and "not checked yet" (nothing).

**BREAKS IF UNDONE:** letting a non-proving sync run set the state
re-introduces flapping (the worker's failure and the fetch's failure are the
same condition); conflating reachability with list freshness shows a stale
cache as live after an HTTP-error fetch; rendering the raw string anywhere
re-arms G1; letting a fetch that started against the previous address apply
its result after a save re-arms a false banner naming the new host (and can
show the old server's list as live under the new one); classifying a local
cache-write failure demotes a working connection to `offline` — a live risk
on the near-full partition (invariant 42).

---

### 41. Per-state presentation: offline renders nothing, unreachable is the only red, and the offline banner makes a claim, so it must be true

- `offline`: no home banner, no badge, no error text, anywhere; the neutral
  icon is not an error. The Sync screen's orange "Offline – showing cached
  playlists" banner renders **only while `availablePlaylists` is
  non-empty** — its wording is a claim about the list shown, and right after
  saving a URL (unverified, nothing cached) it would be a lie. The
  `unreachable` banner has no such condition: it is only ever set by a
  classified fetch failure, so it is always true.
- `unreachable`: the only home banner (persistent, human, names the host via
  `describeUnreachable` → U0's `parseServerUrlIdentity`; Retry →
  `fetchPlaylists(userInitiated: true)`; no dismiss) and the only justified
  red app-bar badge — **and red requires the user-request gate**: the home
  banner, the badge, the drawer's "Server not responding" line and the Sync
  screen's red banner all render only when
  `SyncProvider.unreachableWarningVisible` is on (invariant 57).
  **Unrequested probes never present** — a launch/background
  `fetchPlaylists()` classifies the state and renders nothing.
- `unconfigured`: the neutral setup icon (tooltip "Set up sync"); the empty
  state is setup, not failure; there is no "Server URL not configured" error
  surface (G8).
- `reachable`: the quiet icon (tooltip "Sync"), nothing else.
- The drawer's "Last synced Xm ago" line reads the newest `sync_history` row;
  it refreshes on init and on every sync completion. It is the app's positive
  status signal — freshness, not fault.

**WHY:** the phase's acceptance test: `offline` and `unreachable` must be
visibly different without reading an errno, and offline must be silence, not
a lesser alarm.

**BREAKS IF UNDONE:** adding any red, badge, banner or error string to the
offline state re-arms the user's actual complaint; dropping the non-empty
condition re-arms the first-run false claim; making the unreachable banner
dismissible re-arms G2.

---

### 44. First run is guided setup: URL (probe) → folder → playlists, and the notification prompt waits for the first successful sync

`SyncScreen.build` is the guided-flow container, active only while
`unconfigured`: the not-configured (URL) step renders **before** the
storage-permission step. Once a URL is saved the guided entry never appears
again, and configured users see exactly the pre-U3 sequence — the reorder
only changes the not-yet-configured case, which used to ask for the folder
grant before the user had a server to sync from (spec C1 SHOULD, ux-refactor
P5: server → folder → playlists → first sync).

- The Server screen's example URL is a **hint** (`hintText`), never
  pre-filled text: pre-filled text is saveable, and an unattended Save would
  configure a dead server (ux-refactor §3, State 4).
- Test-connection is one `GET /api/now-playing`
  (`OwnToneApiRepository.probeConnection`) — **not** a playlist fetch. The
  verdict (`isProbeSuccess` in `connectivity_state.dart`) counts **any**
  HTTP answer — including 4xx/5xx — as "connected": what is being tested is
  that a server is listening at the address, not what the endpoint answers.
  Only a connection-level failure (classified by `classifySyncFailure`,
  invariant 39) reports "wrong", and an unclassifiable failure reports
  "wrong", never a false "right". The user's OwnTone version answers the
  probe endpoint with a **400** (it is not in the current JSON API docs —
  the equivalent is `/api/queue?id=now_playing`); a probe that required a
  2xx would mark every real server wrong. The result is invalidated when
  the URL text changes — a stale "Connected" would be a claim about an
  address the user no longer has (invariant 41's honesty rule).
- The notification permission is **not** requested at cold start. It is
  requested when the first *successful* sync completes
  (`SyncProvider._requestNotificationPermissionIfNeeded`, on
  `success`/`partial`) — the moment "we'll tell you when sync finishes"
  has been demonstrated once. The check-before-request makes it once: a
  granted or permanently-denied permission short-circuits every later
  successful sync.

**WHY:** the first-run acceptance test: no red anywhere in the first screen
→ one continuous flow to a populated library; the test reports right/wrong
before save; the prompt at first successful sync, not at launch. Pre-U3 the
system notification prompt was the app's first word (G8), the example URL
was saveable text, and the flow asked for the storage grant before the user
had a server to sync from.

**BREAKS IF UNDONE:** requiring a 2xx from the probe marks every real
OwnTone server (400) as wrong; moving the prompt back to cold start re-arms
G8 (the prompt precedes the explanation of what the app is); pre-filling
the example re-arms the dead-server save; reordering the folder step ahead
of the URL step re-arms the five unconnected screens of State 4; letting
the guided flow appear after a URL is saved turns setup into a permanent
gate over the already-configured deep paths.

**RESOLVED CONCERN (review round 1, 2026-10-11):** "does the `onChanged`
reset alone invalidate a probe result?" — no: a probe still in flight lands
its result *after* the edit, re-sets the phase over the current field text,
and renders a verdict (e.g. "Can't reach …") for an address that was never
probed. `_runProbe` therefore compares `_urlController.text.trim()` against
the captured `url` after the await and discards a mismatched result; the
`mounted` check alone does not cover the screen still being open with
edited text. The comparison is what makes the invalidation above true for
the in-flight window — removing it re-arms the false verdict. (Review
finding 1, PR #5; device-verified: edited a blackholed URL to the live one
mid-probe, the timed-out result was discarded, a fresh probe of the live
URL still reported "Connected".)

---

### 45. The app is "Owntone Player"; the drawer is Sync / History / Settings + status header; the version comes from the package

- The user-facing name is **"Owntone Player"** — launcher label
  (`AndroidManifest.xml`), `MaterialApp.title`, drawer header, About
  heading, pubspec description, `metadata/en-US/`, `site/`, README,
  `release.sh`'s release title, and both feature-graphic SVGs. The project
  publishes **GitHub releases only** (`release.sh`); it does not publish on
  F-Droid — the former `metadata/dev.educoder.owntone_sync.yml` was removed
  2026-10-11 and must not be re-added. The **package id**
  `dev.educoder.owntone_sync`
  and the **repo name** do not change: a package-id change breaks upgrades
  for every existing install (settled decision 4, 2026-10-08). In strings,
  "OwnTone" (capital T) is the *server project's* name, not the app's. The
  rename guard in `test/static_guards_test.dart` keeps the old name
  "OwnTone Sync" out of lib/.
- The drawer is a **status header** (app name; the server address — host,
  plus the port only when typed — as a tap target that opens the Server
  screen, or "Not set up yet" when unconfigured; a "Server not responding"
  line only in `unreachable`; "Last synced …" from the newest
  `sync_history` row), then **Sync / History / Settings**, a divider, and
  **Sync now**. Server, Storage, Schedule and About are reached only
  through the Settings screen (`settings_screen.dart`), which is a
  navigation hub: each destination keeps its own screen and behaviour.
- About reads the version **from the package**: the `getAppVersion` method
  on the existing `dev.educoder.owntone_sync/sync` channel returns the
  package `versionName`, which the Flutter Gradle plugin sets from the
  pubspec `version`. No version literal in the UI, and no new dependency
  (settled decision 1).

**WHY:** settled decisions 2 and 4, and ux-refactor G4/G9. The old name
framed the app as a sync tool (G4) while sync is a background capability;
the hard-coded "Version 0.1.8" had no link to the build, so it went stale
silently while the app was 0.2.0+18 (G9). The name is release-facing: the
GitHub release (title/banners from `release.sh`), the site and the binary
ship together, so the code's name must agree with them.

**BREAKS IF UNDONE:** reverting the name desyncs the binary from the
GitHub release and the site on the next release; restoring the six
configuration screens to the drawer re-arms the "settings index" framing
(G4) and orphans the Settings hub; re-hard-coding the version re-arms G9 —
the next release silently shows the wrong version again.

---

### 47. Detail headers: `FlexibleSpaceBar` `title` and `background` are independent layers; each visible scroll state has exactly one layout owner

`collection_detail_header.dart` (the three collection detail screens'
shared header). `FlexibleSpaceBar` lays out `title` and `background` as
independent layers of one Stack that reserve no space against each other.
With `pinned: true` the bar's `toolbarOpacity` is always 1.0
(`app_bar.dart:1375`), so the framework title is fully visible in **every**
scroll state, while the background fades to opacity 0 at full collapse
(`flexible_space_bar.dart:244-275`). The header therefore carries **two
renderings of the same name** and splits ownership by fade:

- **expanded / collapsing** — the background layer owns everything visible:
  one row (the media, pinned square via `SizedBox.square`, left-aligned at
  24 px, top-pinned via an `Align(topCenter)` so it never centres in slack —
  see the compact-geometry contract below — and to its right the name,
  `titleLarge`, one line, ellipsis, above the meta line, which sits in a
  `Flexible`: at an enlarged system text scale the column's height is capped
  at the media's, so the tight content box never overflows (at Android's
  largest scale the meta's box shrinks and its glyphs may spill a few px
  into the 8 dp bottom margin)). `_HeaderFade` fades the whole row out over
  collapse fractions 0.35–0.5 (fixed hand-off);
- **collapsed** — the framework `title` slot owns the name, rendered at the
  framework's collapsed position (bottom-left, start 72 / bottom 16 — *beside*
  the back button, the standard Material position). `_CollapsingTitle`
  keeps it at opacity 0 while expanded and fades it in over collapse
  fractions 0.5–0.7, i.e. after the background has gone. At full collapse
  the bar shows back button + title only.

**Compact-geometry contract (2026-10-19, second revision).** The
`FlexibleSpaceBar` background spans the **full sliver extent** — status
inset `P` plus `expandedHeight` — and arrives with a **tight** height
(`Padding.deflate` of a tight constraint is tight), so any slack in the
content area becomes a dead band. The contract therefore sizes the bar to
its content:

- `expandedHeight = kToolbarHeight + mediaSize` on every call site
  (64/120/72 → 120/176/128), pinned by an assert in `_HeaderFade.build`
  (`maxExtent` must equal `P + kToolbarHeight + mediaSize`);
- the media's top inset is **P-aware**: `P + kToolbarHeight - 16 + 8` —
  the 24 dp arrow glyph is centred in the 56 dp toolbar (bottom at
  `P + 40`), so the media sits exactly **8 dp under the arrow glyph on
  every device**; `P` is read from the MediaQuery inside the header;
- bottom margin 8 dp: the bar ends 8 dp below the media, and the
  Play/Shuffle row (next sliver, 8 dp top padding) follows **16 dp below
  the media bottom** — the "no dead band" requirement;
- the fade is a **fixed hand-off at t = 0.5**, not a derived crossing: in
  this compact geometry the collapsed title's sweep band overlaps the
  expanded name for the entire range in which the header is visible
  (t ≤ 0.5) at every call site (they coincide at the hand-off, which is
  what makes the morph read), so "one rendering at a time" is the only
  clean contract — header 1→0 over [0.35, 0.5], title 0→1 over [0.5,
  0.7], never both visible;
- the background **also** receives the framework's own parallax fade
  (`FlexibleSpaceBar` defaults to `CollapseMode.parallax`,
  `flexible_space_bar.dart:245-252`): it starts at
  `1 - kToolbarHeight/mediaSize` (0.125/0.222/0.533 for the 64/72/120 call
  sites), so the *painted* header opacity is that fade times the [0.35,
  0.5] window — below 1.0 from early in the collapse on the two smaller
  media sizes, and exactly 0 by t = 0.5 either way. The "never both
  visible" contract is unaffected (both fades monotone, header exactly 0
  where the title starts).

Geometry facts pinned by the 2026-10-19 device passes (Pixel 6,
`P` = 49 dp there): bar extent 168.8 dp = `P + 120`; arrow glyph
[16, 64.8] × [40, 88.8]; playlist media [24, 96.8] × [88, 160.8] (8.0 dp
under the glyph; unchanged from the first revision); name (104, 100.8),
meta (104, 132.8); media bottom → bar bottom 8.0 dp; media bottom → Play
top 15.8 dp (was **61 dp** on the first revision — the dead band the user
reported); album artwork [24, 96.8] × [144, 216.8] under a 224.8 dp bar.
Fade measured at t = 0.375 / 0.5 / 0.6: header 0.833 / 0.000 / 0.000,
title 0.000 / 0.000 / 0.500 — the fixed hand-off holds on device (header
values are the `_HeaderFade` widget layer; the painted value is that times
the framework parallax fade above). The name's
line height is whatever the theme says (M3 `titleLarge` is 22 × 1.27 = 28,
**not** 1.17) — any hand computation must use the SDK table.

**WHY:** 2026-10-15 anchored the row top-left to escape the title's
bottom-left zone; on device 2026-10-19 that painted the 64 px playlist
icon over the back arrow (~28 × 28 dp) with a dead band between row and
title — the guard tests passed because their harness never compared the
row against a back button. The user then specified the shape above (first
revision, device-passed). That revision left a **61 dp dead band** between
the media and the Play/Shuffle row: the render tree showed the background
arriving as a tight 113 dp content box (213 dp extent minus the 72/28
padding) whose centred Row pushed the media down 24.5 dp, plus the 28 dp
bottom margin, plus the row's 8 dp padding. The top inset had also
accidentally absorbed half the device's 49 dp status band via the
centring, so the "under the arrow" clearance was device-specific. The
second revision (this contract) removes all three: P-aware 8 dp arrow
clearance, top-pinned row, bar sized to content. The pre-2026-10-15 shape
anchored the row bottom-left too, so both layers claimed the same region:
the name painted over the icon and track count when expanded (blockers
2026-10-13, measured) and, on older SDKs, the unbounded title ran under
the back button when collapsed (blockers 2026-10-08). Note:
`collapsedTitle` / `collapsedTitlePadding` **do not exist** in Flutter
3.41.7 (the 2026-10-15 widget-test program's task doc named them; a grep
of the SDK found none) — verify against the SDK source before designing
around them.

**BREAKS IF UNDONE:**
- re-anchoring the row top-left (or anywhere whose media top lands above
  the arrow glyph's bottom) re-opens the 2026-10-19 icon-over-arrow
  collision; the arrow glyph is 24 dp centred in the 56 dp toolbar —
  anchor to the glyph (bottom at `P + 40`), not the 48 dp touch target;
- dropping the `Align(topCenter)` (letting the bare Row fill the tight
  content box) re-centres the media in whatever slack the call site's
  `expandedHeight` leaves — the dead band returns, and its size becomes
  device-dependent (the centring slack is `P`-dependent);
- reading the top inset from a constant instead of
  `MediaQuery.paddingOf(context).top + kToolbarHeight - 16 + 8` makes the
  arrow clearance device-specific (it was 32 dp on a 0-inset harness and
  7.5 dp on the 49 dp Pixel under the old constant);
- changing a call site's `expandedHeight` off `kToolbarHeight + mediaSize`
  trips the `_HeaderFade.build` assert in debug — and in release, a
  taller bar re-opens the dead band while a shorter one clips the media;
- replacing the fixed hand-off with a crossing-derived window: in this
  geometry the title's sweep band overlaps the expanded name for the
  entire range in which the header is visible (t ≤ 0.5) at every call
  site (the crossing is at negative `t`), so a derived window is
  meaningless; the only clean contract is the contiguous 0.35–0.5 /
  0.5–0.7 pair (at t = 0.5 both opacities are exactly 0 — verified on
  device);
- unwrapping the meta's `Flexible` (letting the name/meta column set the
  row's height) re-arms the tight content box's overflow at enlarged
  system text scales: at Android's largest scale (1.3) the playlist row's
  column is ~72 px in a 64 px box — a 7 px RenderFlex overflow measured
  in the 2026-10-20 review probe (guarded by the text-scale test);
- removing `_CollapsingTitle`'s opacity (always-visible framework title)
  paints the name twice while expanded;
- dropping the `SizedBox.square` pin lets a stretching media (an
  `Expanded` child, a loose image) distort the row;
- dropping `maxLines: 1` + ellipsis lets a long name wrap (breaking the
  single-row shape) and overflow the 56 px collapsed bar (2026-10-08).

The guards live in `test/detail_header_geometry_test.dart` (invariant 49):
media 8 dp under the arrow glyph, name right of the media and above the
meta, one line, media bottom 8 dp above the bar bottom, Play button 16 dp
below the media bottom, the t = 0.5 hand-off instant (both opacities 0)
and the title-alone state just past it, collapsed title visible +
clearing the back button + fitting the bar, and the enlarged-text-scale
guard (at scale 1.3 the meta's `Flexible` cap keeps the tight content box
overflow-free and the 8/8/16 contract intact).

---

### 50. DateFormat patterns: literal words must be quoted — a bare `a` is the AM/PM marker

`history_screen.dart`'s History-row formatter (the pure top-level
`formatSyncTimestamp`, extracted so the branches are test-pinned) builds
its "this week" and "older" strings with **quoted** literals:
`DateFormat("EEEE 'at' h:mm a")` and `DateFormat("MMM d, yyyy 'at' h:mm a")`.
In a DateFormat pattern a bare `a` is the AM/PM marker, so an unquoted
`at` parses as `a` + literal `t` and renders as "PMt"/"AMt" (blockers.md
2026-10-17 — the History screen's headline text read "Oct 9, 26 PMt 3:12
PM"); `y` is the 2-digit year, `yyyy` the 4-digit. The "today" and
"yesterday" branches put "at" in plain / interpolated Dart strings, where
it is already a literal — the quoting rule applies only inside patterns.

**WHY:** found on device 2026-10-17 (screenshot pass), fixed 2026-10-18.
`flutter analyze` cannot see it: the unquoted pattern is legal and
compiles; only the rendered string is wrong — the same "visible only in
the rendered output" class as invariants 18/29.

**BREAKS IF UNDONE:** "tidying" the quotes back out (e.g. rewriting
`"EEEE 'at' h:mm a"` as `'EEEE at h:mm a'` for style) re-arms the "PMt"
rendering for every History row older than yesterday; swapping `yyyy` for
`y` re-arms the 2-digit year. The guard is
`test/history_timestamp_test.dart` (pins all four branches and asserts no
"PMt"/"AMt" in any output, citing the 2026-10-17 entry).

---

### 51. The Library launch load is `reloadAll()`, not `loadData()`

`library_screen.dart`'s `initState` defers the launch load to a post-frame
callback and calls `BrowseProvider.reloadAll()` (all four categories).
`hasContent` (browse_provider.dart) is an OR over all four in-memory
lists while `loadData()` fills only the *current* one: a current-
category-only launch load leaves `hasContent` false whenever the default
tab (Playlists) is empty and the others have not yet been loaded — even
with rows in Artists/Albums/Tracks — and the Library then swaps the whole
tabbed body for the "No music yet" empty state, which has **no TabBar**,
so no in-app control can trigger `setCategory` → `loadData()` for
another category. Dead end; only a relaunch or a sync recovers.

**WHY:** found on device 2026-10-17 (screenshot pass) and fixed +
re-verified 2026-10-19 on emulator-5554 with the gold-seed DB (genuine
10-16 pull: `synced_playlists` 0 rows, 33 `synced_tracks`): RED reproduced
with the pre-fix build (empty state, no TabBar, no data); GREEN with
`reloadAll()` — the TabBar with all four tabs rendered on first launch,
no relaunch, no sync, and the populated tabs showing the seeded data
(blockers.md 2026-10-17 launch dead end; the 2026-09-27 entry was the
*after-sync* sibling of this *launch* case and its refresh never fires
when no sync completes). **Superseded in part (2026-10-22, invariant 52):**
the post-sync refresh (`_onSyncCompleted`) now calls `reloadAll()`, not
`loadData()` — the original "only the current category needs a fresh read"
assumption was wrong for a sync, which rewrites *every* selected playlist's
membership, so the other three tabs' counts were just as stale. Tab
switches (`setCategory`) still use `loadData()`.

**BREAKS IF UNDONE:** "tidying" the launch load back to `loadData()` (it
looks like wasted startup I/O — four queries instead of one) re-arms the
dead end for any state where the default tab's table is empty and another
category is not — all playlists deselected/removed while tracks remain, a
partial or interrupted sync, or an externally edited DB. The guard is
`test/browse_provider_launch_test.dart` (launch-path + provider seam,
citing this entry; the true dead-end state — playlists empty, tracks
populated — cannot be expressed against the shared FFI DB file because
constraint 2 forbids deleting the fixture playlists, so the device
go/no-go covers it).

---

### 54. Playlist track rows are lead-free; the 32 px leading column exists only when something fills it

`playlist_detail_screen.dart` passes **no** `leading` to `TrackRow`: a
playlist row is title + artist • album + stars/duration/⋮ at full width.
`library_rows.dart`'s `TrackRow` reserves its 32 px leading column only
when the caller supplies a `leading` (album detail still passes the track
number, where it is meaningful) **or** the row is the current track — the
`graphic_eq` now-playing icon occupies the slot then (invariant 22). With
neither, `leading` is null and the title starts at the row's left edge.

**WHY:** a playlist's meaningful position is its own order, not
`track_number`, which for playlist content is usually 0 (rendered as a
music-note filler column) or a repeated album number — the column was
noise, and it stole 40 px from every row. User request 2026-10-26; before/
after observed on the device (OwnTone_U2_API_36): synced 33-track playlist
"Brass", 18 numbered rows before → 0 after, all 33 titles still rendering
(`.agent/reports/playlist-rows-no-leading.md`). Slot width later shrink-wrapped from 40 px to 32 px (same day, user request): the number is a narrow element and 40 px read as a fat column; 32 px fits three bodyMedium digits (~24 px) with acceptable padding and still seats the 20 px `graphic_eq` icon. Both wrappers must stay equal or the current track's row misaligns.

**BREAKS IF UNDONE:** "tidying" `TrackRow`'s leading slot back to an
unconditional `SizedBox(width: 40, child: leading ?? SizedBox.shrink())`
silently re-adds a blank 32 px column to every playlist, search,
artist-detail and all-tracks row — a rendered-output-only regression
(the invariant 18/29 class; `flutter analyze` cannot see it). Re-adding
the track number as `leading` on the playlist screen re-steals the width
by request. The `isCurrent` branch keeps its own 32 px wrapper — do not
"flatten" it into the caller-supplied path.

---

### 57. Red 'server unreachable' requires a user request: unrequested probes classify, never present

The four red unreachable surfaces (home banner, app-bar red badge, drawer
"Server not responding" line, Sync screen red banner) render only when
`SyncProvider.unreachableWarningVisible` is on **and** the state is
`unreachable` (amended invariant 41). The gate is a derived boolean written
at exactly three sites: `fetchPlaylists`' fenced failure path
(`userInitiated && classified == unreachable` — an assignment, so every
completed fetch re-derives it from its own provenance), its fenced success
path (`false`), and `setServerUrl` (`false`). `fetchPlaylists` takes
`userInitiated` (default `false`): the launch `_initialize` probe keeps the
default; the three action sites — banner Retry, Sync "Load Playlists", Sync
pull-to-refresh — pass `true`. Never persisted (no prefs key), so every
process start begins silent. "Reached the server" includes an HTTP error
status (the classifier reads that as `reachable`, invariant 39, and the
failure-path assignment then also turns the gate off).

**WHY:** issue #12 (maintainer Case A, device-verified 2026-11-25): away
from the home LAN a refused or carrier-blackholed connection classifies
`unreachable` (invariant 39's errno contract — only a no-route answer
classifies `offline`), and a cold start nobody asked about rendered the red
banner, badge and drawer line ("Requested by nobody"). No code path fetches
*because* audio is playing, so playback-time red could only come from an
earlier unrequested probe; killing that trigger subsumes the complaint. The
presentation gate fixes every network shape — the classifier is not the
right knob (invariants 39/40 stay as they are).

**RESOLVED CONCERN (host pass 2026-11-29):** drawer "Sync now" is NOT one of
the raising sites. It routes through the WorkManager worker (Kotlin OkHttp;
~20 s failure cycle against a blackhole host), which produces no Dart
`(state: …)` classification line and never writes the gate — witnessed on the
Pixel with the server URL pointed at a blackhole. Only the three Dart
`fetchPlaylists(userInitiated: true)` action sites raise the four surfaces.
Do not add worker-completion events as gate writers.

**BREAKS IF UNDONE:** rendering any red surface while the gate is off
re-arms the original complaint — the contract is *silent until asked*;
reverting the failure path to a sticky OR (or defaulting `userInitiated` to
true) lets an unrequested probe present again; clearing the gate on events
the spec never names (a worker completion, a UI dismissal) or persisting it
invents appear/disappear semantics beyond the agreed shape; and gating
`connectivityState` itself instead of only the presentation would weaken
the manual-sync guard — `shouldBlockManualSync` must keep reading the
UNGATED state (invariant 43).

---

### 58. Discovery is never a save path; invariant 37 owns every save

The LAN scan (issue 13: Kotlin `dev.educoder.owntone_sync/discovery`
EventChannel browsing `_http._tcp` + `_daap._tcp`, pure-Dart filter/dedupe/
URL helper `lib/data/services/server_discovery_service.dart`, scan panel on
`ServerConfigScreen`) **fills and probes, never saves**. Tapping a
probe-verified candidate sets `_urlController.text` to
`http://<resolved IPv4>:<port>`, resets the probe phase, expands the
Advanced tile and runs the existing `_runProbe` — no provider write, no
prefs write. Saving remains exclusively `Save → _handleServerChange →
invariant 37`: `SyncProvider.setServerUrl` keeps exactly its two UI call
sites (`server_config_screen.dart`, in `_saveUrl` and `_wipeAndSave`) plus
the provider-internal `_initialize` pref-load, and no discovery code path
can reach it. Candidates render as rows even when exactly one is found —
the pick is always a deliberate tap. A candidate must carry `mtd-version=`
in its decoded TXT **and** answer the probe under any-HTTP-answer-counts
semantics (invariant 44) before its row becomes tappable; unverified rows
have no `onTap`. The scan surface renders no red (invariants 41/57).

**WHY:** a scan result is an unattended network event — anyone on the LAN
can announce an mDNS service, and the TXT is attacker-chosen. If a scan
auto-saved (even with exactly one candidate) or gained its own
`setServerUrl` call, a hostile or merely stale announcement would route the
user into — or away from — the destructive wipe without either explicit
confirmation (invariant 37's "Different server?" dialog **and** the
Keep/Delete Files dialog) that currently guards it, and around
`_validateServerUrl`'s local-address rule. "One save path" is the contract
the maintainer comment pinned for this feature.

**BREAKS IF UNDONE:** an auto-save on scan (single candidate or otherwise)
or any new `setServerUrl` call site outside `server_config_screen.dart`
bypasses both wipe confirmations — the exact regression invariant 37's
double-confirm exists to prevent; making an unverified row selectable lets
a device that answered DNS-SD but not the probe be configured on a
half-truth. Pinned behaviourally by `test/server_discovery_widget_test.dart`
W4 (tap fills + probe runs + `server_url` never written) and W5 (different
host routes into the 37 dialog; a tap alone never reaches the wipe) and
statically by `test/static_guards_test.dart` G1 (the `setServerUrl(` token
appears only at its two UI call sites and its provider definition/load).

---

### 60. The theme preference is untyped-read; the app shell's `home` is a test seam

B8 (issue 28): `ThemePreference`
(`lib/presentation/providers/theme_preference.dart`) persists the Light · Dark ·
System choice under prefs key `theme_mode` and **must read it untyped**
(`prefs.get` + `switch`, `default:` → `ThemeMode.system`). The `MaterialApp`
lives in `OwntonePlayerApp` (below `MyApp`'s providers) with `themeMode` from
`Consumer<ThemePreference>`, both seed-derived schemes (`0xFF37474F` + shipped
overrides) untouched, and `home` injectable. Settings' picker is a
`SegmentedButton<ThemeMode>` with `ValueKey('theme-mode-picker')`.

**WHY:** `getString` THROWS (a `TypeError` on its `as String?` cast) on a
value stored under the key with the wrong type — the untyped read is the
*only* thing that makes the B8 acceptance "corrupt persisted value degrades
to System, never a crash" true, and it reads non-obvious enough that a
tidier will "fix" it into `getString` and reintroduce the crash path. The
injectable `home` is load-bearing for the same reason the sibling app's is:
`test/theme_mode_test.dart` asserts `Theme.of(context).brightness` against
the REAL `MaterialApp` — verification-protocol §4 ("a test that bypasses the
code under test proves nothing") makes a replica shell off-limits for the
theme contract (harness `pumpScreen`'s replica MaterialApp stays valid
because those screens are the subject there, not the theme wiring), so
deleting or "simplifying away" the `home` parameter silently makes the theme
contract untestable. `main()` awaits `ThemePreference.load()`
before `runApp` so a stored scheme lands on the first frame (no light-then-dark
flash); do not move the load into a post-frame path.

**BREAKS IF UNDONE:** switching to `getString` (or any typed read) crashes on a
corrupt/wrongly-typed pref instead of degrading; removing `home` forces theme
tests to pump `LibraryScreen` (full provider + DB stack) and they will be
deleted rather than rewritten. Widget-test harness facts discovered here and
in the sibling (owntone_remote #51) and required by `theme_mode_test.dart`:
`MaterialApp` wraps the theme in an **`AnimatedTheme` (200 ms)** — every
`Theme.of` read must follow a `pumpAndSettle`, a single `pump` reads mid-lerp;
`binding.handlePlatformBrightnessChanged()` is called explicitly after
`platformBrightnessTestValue` — the CURRENT flutter_test dispatcher setter
does fire the callback itself (verified against flutter_test `window.dart`),
but the SDK the sibling ran on did not, so the explicit call is kept as
version-portable belt-and-braces (a duplicate dispatch is a harmless no-op);
the picker `home`/probe must be **non-const** across re-pumps (const canonicalisation
pins the subtree to the first pump's preference). On-device prefs for
`run-as` live at `shared_prefs/FlutterSharedPreferences.xml` with keys
prefixed `flutter.`; a screencap of a Dozing screen is 100% black — check
`mWakefulness` before believing a black capture (extends invariant 42's
screencap lies to the physical device).

---

## Environment

### 10. The OwnTone server is at `192.168.1.13`

It is on the LAN, **not** on the host machine. `10.0.2.2` (the emulator's host
alias) is wrong here and will not reach it.

Ports: `:3689` is the JSON API (no authentication — curl from the host works),
`:3000` is the server web UI (login page) which proxies the same data. Track
stats live on the server as `play_count` / `skip_count` / `time_played` /
`time_skipped` on `GET /api/library/tracks/{id}` — that is exactly what the web
UI's stats display shows, so it is the source of truth for stats verification
(invariant 11). The app's configured URL is `http://192.168.1.13:3689`
(readable on the app's Server Configuration screen).

### 11. `pending_events` cannot be read from the shell

It lives in app-private storage and the emulator image ships **no `sqlite3`
binary** (`/system/bin/sqlite3` does not exist on API 36).

**Verify play/skip counts against the OwnTone web UI instead** — note a track's
counts before, sync, then re-check. Do not burn time on `adb`/`run-as`
plumbing. If a check needs in-app visibility that does not exist yet, say so —
some of those views are story D3 and are meant to be built.

**Driving the UI (Phase 3 practice, keep doing this):** the screend
subagent cannot see the emulator in this setup — drive it with
`adb -s emulator-5554 shell uiautomator dump` + `input tap`, parsing
`content-desc` (Flutter exposes semantics labels). Three traps found the hard
way: (1) the PlayerScreen controls row shifts down ~96px when the track title
wraps to two lines — always dump the button bounds *after* the track is known
before tapping Next/Pause; (2) since Phase 4 the mini player exists on the
library AND all detail screens (PlayerScaffold docks it under the body);
confirm which screen a dump shows before tapping mini-player coordinates;
(3) see invariant 18 — attribute-value quoting silently defeats
regex-based detection.

### 12. Put session logs and scratch files in `/tmp/owntone_verify/`

The opencode temp dir (`/var/folders/.../T/opencode/`) is wiped by an external
cleanup process during long sessions (observed twice in Phase 2, once while a
`flutter run` log file was the active evidence file — the log was lost to the
unlinked inode). `/tmp/owntone_verify/` was believed stable — **corrected
2026-10-22: the whole of `/tmp` was wiped by a host-level event mid-session
(both AVDs died with it; ~3 h gap; cause unknown), taking the active session's
evidence files with it.** Treat `/tmp/owntone_verify/` as disposable:
transcribe the evidence that matters (log excerpts, UI states, DB counts)
into the `.agent/reports/` entry *while it still exists*, not at the end of
the session. The AVD's own userdata (installed app, DB, prefs) survives such
a reset — only the host-side scratch does not. When driving the UI,
`adb shell cat /sdcard/...` redirects into the temp dir also fail silently in
some shells — prefer `adb pull` to a file.

### 18. uiautomator XML: attribute quoting defeats regex detection

When an attribute value contains `"`, `uiautomator dump` emits that attribute
with **single-quoted** delimiters (`content-desc='Skipped "Black Ice" - ...'`)
instead of double-quoted ones. Regexes like `text="([^"]*)"` /
`content-desc="([^"]*)"` silently miss those nodes, which reads as "widget
not rendered" when it is visible.

**WHY:** cost one full Phase 4 debugging cycle: a working snackbar was
misdiagnosed as a cross-route rendering defect, and an entire (rejected)
toast-layer re-architecture was built on top of it.

**USE:** for presence checks, do a raw substring search of the whole XML file
for a distinctive fragment of the expected text (a fragment that contains no
quote character). Only parse attributes for *bounds* (which never contain
quotes).

---

### 29. For a rendering bug, attach `flutter run`. Screencaps cannot see exceptions.

If a screen renders blank, wrong, or not at all, **the first action is to run
`flutter run -d emulator-5554` attached in a terminal and reproduce with the
console in front of you.** Framework errors print there in full — the assertion,
the failing widget, and the widget-tree path to it — usually identifying the
cause in one line.

Do **not** start by bisecting with screencaps and pixel counts. A pixel count
can tell you *that* nothing rendered; it can never tell you *why*, and it looks
identical for a layout assert, a thrown build, an empty stream and a
zero-size box.

**Two traps that make the console look clean when it is not:**

- **Framework errors log under the tag `E/flutter`.** A logcat filter matching
  `" flutter "` (with spaces), or any tag pattern that does not match `E/flutter`,
  returns a "clean" capture while the exception is right there. Phase 8 lost most
  of a session to exactly this.
- **`uiautomator dump` returns an empty window while the Now Playing sheet is
  open** — its position ticker keeps the window perpetually "busy" (see invariant
  17). So the two instruments most likely to be reached for both fail silently on
  the same screen.

**WHY:** Phase 8's blank sheet was a one-line `BoxConstraints` assertion —
`Stack(fit: StackFit.expand)` placed directly in the sheet's vertical `ListView`,
which gives unbounded height, so `performLayout` asserted and blanked the entire
body. The attached console named it immediately. Hours of A/B builds, stash
cycles and pixel analysis had not.

**BREAKS IF UNDONE:** the fix is the `SizedBox(width: w, height: w)` wrapping
that `Stack` in `_AlbumArtWithRating` (`player_screen.dart`). It looks like
redundant nesting and is not — remove it and the Now Playing sheet renders
completely blank again, with no visible error. Any `StackFit.expand`,
`Positioned.fill`, or unconstrained `AspectRatio` added to a widget that lives
in that `ListView` needs the same bounding.

**See also** protocol §4: a negative result from your own harness is a claim
about two things — the feature and the harness.

---

### 32. The emulator can wedge Flutter list painting mid-session (UNKNOWN cause)

Observed once, in Phase 8 verification, after an airplane-mode on/off cycle
plus force-stop relaunches: `ListView`/`ListView.builder` rendered **only the
first item** (library playlists: 1 of 2 rows; search results: the section
header but 0 rows) while a plain-`Scaffold` screen (the Sync screen) rendered
all of its rows fine. Established at the time:

- No framework error, no cast/overflow, in an attached `flutter run` console.
- Layout constraints were **correct** (`LayoutBuilder` inside the list printed
  `h=706`/`h=772` with the right item count) — this was a **paint**, not a
  layout, problem.
- Reproduced under **both** the Impeller/OpenGLES backend and
  `--enable-software-rendering`; survived an `adb reboot` of the emulator.
- A **fresh element** recovered it: switching tabs (new `ListView` instance)
  painted all rows immediately on that instance.
- `uiautomator dump` returned **zero labels** for this app during the wedge
  (while the system Settings app still dumped fine), so it also ate the
  semantics tree.

**WHY:** unknown — no code changed between the last good render and the first
blank one; the trigger was an OS-level network toggle + process cycle, not an
app edit. Do not attribute it to app code on the strength of correlation.

**EVIDENCE SINCE (2026-10-02, hardware pass):** never reproduced on a physical
phone, across extended scrolling of every list surface in a release build. That
is an independent data point supporting the emulator-only attribution, so the
risk of this being a shipping bug is now low. It is still not *explained*, so
the recovery steps below stay. If it ever appears on real hardware, this entry
is wrong and it is a genuine defect — say so loudly.

**IF YOU SEE IT AGAIN:** (1) confirm with a `LayoutBuilder` print that
constraints are sane before suspecting the widget; (2) try a fresh element
(tab bounce) to un-stick painting and keep verifying; (3) as a last resort
`adb reboot` the emulator; (4) record it as UNKNOWN in the phase report with
the constraint evidence, per protocol §2 — do not invent a cause.

---

### 33. Trigger the background sync from the Sync screen, not the shell

The `BackgroundSyncWorker` is a WorkManager unique work (`sync-task`,
`androidx.work.workdb` under `no_backup/`). `adb shell cmd jobscheduler run -f
<package> <jobId>` reports **"Could not find job N"** even though `dumpsys
jobscheduler` shows the job registered — the CLI does not resolve
WorkManager's composite job ids on this image. Do not burn time on it.

**Drive a sync from the app instead:** drawer → Sync → the Sync button
(top-right of the "N playlists selected" row). Watch `logcat -s
BackgroundSyncWorker` for `Pushed N track rating(s)` / `Background sync
completed`, and read the authoritative result from the API + DB, not the UI.
Caveat: while a sync is running that same top-right slot holds a red
**Cancel** button — a stray tap there cancels the run (and the rating push is
skipped on cancel).

### 34. Cancelling a running sync: the notification card and the in-app button are not interchangeable

The FGS card ("Syncing Music", channel `sync_channel`, code
`IMPORTANCE_LOW`) is posted and presented, but at LOW importance it sits in
the shade's **Silent** section on the Pixel 8 (API 36), which does not
surface in `uiautomator` dumps and whose "Silent" header text opens
notification *settings* when tapped — the Cancel action is unreachable that
way (established 2026-10-04). Setting the channel's importance to
**Default** (Settings → app → Notifications → Music Sync) puts the card in
the main shade list where its "Cancel" action is tappable. That is the
verified route to a user-cancel (→ `STOP_REASON_CANCELLED_BY_APP` →
"Sync cancelled by user" → `status=cancelled` + re-arm); restore the
importance afterwards.

The in-app Cancel button (Sync screen) does **not** appear for a scheduled
run that starts while the app is already alive: `SyncProvider` subscribes to
the progress EventChannel only in `_initialize`/`checkIfSyncRunning`
(construction time). **Corrected (2026-10-22, invariant 52):** the
construction-time probe now also subscribes to *pending* (ENQUEUED/BLOCKED)
work, so for the normal case — the work enqueued at launch — the
subscription exists before the run starts and the Cancel button **does**
appear once the worker's first progress event lands; the "does not appear"
statement now holds only for work enqueued *after* the app is already
alive (no re-probe; see invariant 52's KNOWN RESIDUAL). Do not force-stop +
relaunch mid-run to "refresh" it:
`MainActivity.registerBackgroundSync()` runs on every launch and enqueues a
`REPLACE` for the `sync-task` unique work, which can clobber the work
WorkManager recovered from the process death — the run may simply not
restart.

Two timing facts: a cancel delivered while the worker is inside a 10s
network hang only takes effect at the next `isStopped` check
(`BackgroundSyncWorker.kt:413`, loop top) — the "Sync cancelled by user"
log can lag the tap by ~10s; and that check sets `syncCancelled` without a
`cancellationReason`, so the cancelled history row's `error_message` is
NULL (the UI still shows "Sync Cancelled" from `status` — pre-existing,
do not chase it).

### 35. Album artwork: content-addressed app-private cache, resolved on sync, and 204 means "no art"

**Cache:** `<app-private>/artwork/<sha256-of-image-bytes>.<ext>` (Kotlin
`context.filesDir` — the same directory Dart's
`getApplicationDocumentsDirectory()` returns), with
`synced_tracks.artwork_path` holding the **absolute** path. Identical covers
collapse to one file automatically (measured 2026-10-04: 177 resolved tracks
→ 50 files); compilations with genuinely different per-track art stay correct;
no album-identity logic is needed (album identity is ambiguous — invariant 21).
App-private on purpose: artwork is derived data, not the user's media — no SAF
grant, no content://, and `Uri.file()` works on the stored path.

**Resolution happens on sync, in Kotlin** (`BackgroundSyncWorker.resolveArtwork`)
— never on display. The app exists for offline playback; the server is on the
home LAN and unreachable on the commute. Per-track precedence: (1) embedded
picture in the audio file — `MediaMetadataRetriever` on the cached content://
URI, released per track or it leaks across a library-sized loop; (2) the
server's artwork endpoint — `baseUrl + artwork_url`, where `artwork_url` is a
**relative** path (`/artwork/item/874`), never absolute; (3) nothing. A
failed resolution leaves the track NULL (retried next sync) and must never
fail the track download or the sync.

**204 semantics:** the server answers **HTTP 204 No Content with a
zero-length body** when a track has no art — NOT 404. 204 or an empty body is
a positive "no art" answer (`artwork_source='none'`), never a file write:
treating 204 as success and writing the body creates a zero-byte file, which
reproduces the "artwork never displays" symptom exactly. A transport/HTTP
failure is NOT evidence of absence — it stays NULL. And `artwork_url` is
populated for 100% of tracks, so its presence says nothing about whether art
exists; never use it as a signal.

**Negative cache:** `synced_tracks.artwork_source` (DB v8): NULL =
unresolved, `'embedded'`, `'server'`, `'none'` = checked and absent. The
resolution pass iterates exactly the `artwork_source IS NULL` rows — one pass
covers freshly downloaded and long-resident tracks (no separate backfill
concept). Without it every sync re-extracts from every artless file —
tolerable at 95 tracks, painful at 5,000. `'none'` is written only when the
embedded side was actually read; a read failure or a missing content_uri keeps
the row NULL (the file may still carry embedded art we could not see).
`artwork_path` is written through the narrow `updateTrackArtwork` UPDATE and
survives the download-path upsert (invariant 26: omitted columns preserved).

**WHY:** artwork had never displayed — four independent breakages (relative
`artwork_url` fetched as-is, dead `downloadArtwork()` helper, no writer for
`artwork_path`, UI that only handles `file:` URIs). Measured split on the live
library (2026-10-04, 194 tracks): **172 embedded / 5 server / 17 none** —
embedded is the dominant path in THIS library; the server fallback matters
most for tracks whose files lack embedded art.

**BREAKS IF UNDONE:** writing 204 bodies to disk (zero-byte files); any
display-time fetch (works at the desk, blank on the commute); grouping album
rows by `artwork_path` (a mixed-source album — Rebel Era/GRiZ, 3 embedded + 1
server, occurred on 2026-10-04 — splits into duplicate rows; the album
queries use `MAX(artwork_path)`); marking `'none'` on a read error; or
re-adding a Dart artwork writer (Dart never runs during a background sync).

---

### 42. The shared emulator: identity, launch, disk, and two screencap lies

- Other sessions run other AVDs on this machine. When two emulators are up, a
  bare `adb shell` can act on the wrong machine: the 2026-10-09 U1 session had
  a `RemoteDev_API_36` take `emulator-5554` while the working
  `Pixel_9_Pro_API_36` moved to `emulator-5556`. **Always pass `-s <serial>`**,
  and confirm which serial is yours with `adb devices` plus
  `lsof -p <qemu-pid> | grep avd`. Serials are also not stable across your own
  restarts: when the other session's AVD is down, `Pixel_9_Pro_API_36` comes
  back as `emulator-5554` (observed 2026-10-22, previously `emulator-5556`) —
  re-run the identity check after every relaunch, never reuse a remembered
  serial.
- A **physical** device can also be attached (2026-10-22: `25071FDF600953`) —
  it is the user's phone, with their data. Never install on it, never drive
  it, never touch it; the session's own AVD is the only legitimate test
  surface. If a physical device is the only one attached, say BLOCKED
  (verification needs the AVD) rather than using the phone.
- The emulator binary is not on PATH:
  `/Users/oblivious/Library/Android/sdk/emulator/emulator -avd
  Pixel_9_Pro_API_36 -no-window -no-audio -gpu swiftshader_indirect`.
  `flutter devices` fails a license check on this machine;
  `flutter run -d <serial>` works.
- The 6 GB data partition is mostly the stock Google Play image. By user
  decision (2026-10-09) the synced collection is **Brass only (33 tracks)**
  to keep the disk manageable — do not re-sync Soul unless asked. A failed
  streamed install on a full partition can leave the package half-uninstalled;
  check `pm path <pkg>` after any install failure. Observed 2026-10-22: with
  /data at 92% (≈495 MB free) even the 153 MB debug APK fails with
  `INSTALL_FAILED_INSUFFICIENT_STORAGE`, and `pm trim-caches` does not free
  enough — the reliable fix is deleting the SAF media test artifacts
  (`/storage/emulated/0/Music/{tracks,playlists}`, ≈280 MB for a full Brass
  sync), which the worker re-downloads on the next sync anyway.
- Screencap lie one: a stable diagonal band of red pixels in the top-right
  corner is a GPU artefact (present in every screenshot, including pre-U1
  baselines), not a UI element. A badge is a dense solid cluster plus a
  semantics tooltip.
- Screencap lie two: uiautomator dumps intermittently return zero text
  (Impeller GLES backend), and a cold boot raises a GMS "Sign in with ease"
  dialog that owns the top window. A dump with no content-descs is not
  evidence of an empty screen — cross-check with a second instrument (entry
  29's rule applies to dumps too).

### 53. Seeding on-device app data (DB, prefs) for verification: run-as + base64 chunks, and the prefs list trap

There is no sqlite3 on the device and no shell write path into
`/data/data/`. The working pattern for seeding or restoring
`databases/owntone_sync.db` or `shared_prefs/FlutterSharedPreferences.xml`
(both verified 2026-10-22): extract with `run-as <pkg> cat`, edit with the
host's sqlite3/python, write back by echoing base64 in ≤8 kB chunks
(`run-as ... sh -c 'echo -n <chunk> >> f.b64'`, then
`base64 -d f.b64 > dest`). **`adb exec-out run-as ... sh -c 'cat > dest' <
local` hangs** — stdin is not forwarded through run-as — and truncates the
target while it hangs (2026-10-22: it zeroed the app DB mid-restore; recovered
from the host copy). Do not use it.

The SharedPreferences list trap: `flutter.selected_playlist_ids` is stored as
`base64("This is the prefix for a list.") + "!" + raw JSON` — that exact
hybrid shape, as the app writes it. The plugin's ListEncoder only recognises
the prefix, and anything else falls through to the legacy
Java-serialisation decoder, which crashes `_initialize` at the prefs read
with `StreamCorruptedException` — the app renders, but the launch load, the
connectivity fetch and the sync probe never run, which looks like an
unexplained missing-subscription defect. (Encoding the whole payload as one
base64 blob is the mistake that triggers it; observed 2026-10-22.)

Edit prefs/DB only while the app is **force-stopped**: a running app caches
the XML in memory and writes it back over your edit. Writing prefs directly
bypasses the UI's save-time validation — fine for seeding (the worker and
`registerBackgroundSync` read the same on-disk values), say so under
DEVIATIONS if it was the path under test.

---

### 55. `[BTKEY]` means a genuine media-key event; notification buttons bypass `click()`

`OwnToneAudioHandler.click()` (the #14 probe, `kDebugMode`-gated
`debugPrint`, witness for #11) fires **only** on events arriving as media
key events: `onMediaButtonEvent` → `onClick` → `click()` (AVRCP from a
head unit/headset, `cmd media_session dispatch`). Verified on the Pixel 6
+ ESP32 harness 2026-11-26: 4/4 dispatch keys and 4/4 real-AVRCP keys
printed; in-app transport taps printed nothing (they call the handler
directly, `playback_controller.dart`).

**The media notification's transport buttons print NOTHING either** — the
#14 issue text's claim that they share the key-event funnel is wrong: the
notification is `MediaStyle` with the `android.media.session` Token extra,
and SystemUI binds those buttons to the session's transport controls
directly (`onSkipToNext` etc.), never through `click()`. (Verified: a
notification Next tap advanced the active item id with zero BTKEY lines,
while the same session printed BTKEY for dispatch/AVRCP.)

**WHY:** #11's broken-state diagnosis reads BTKEY as "the key reached our
app". If a future session re-adds a probe to `skipToNext()`/`play()`
(they fire for notification taps too) or trusts `rsp_code 9 = ACCEPT`, the
capture silently loses its meaning. Also `dumpsys media_session`'s
"Media button session is …" owner line stays mandatory — BTKEY cannot tell
*which* session received the key.

**BREAKS IF UNDONE:** re-probing the transport overrides (they no longer
mean "external key"), or citing the original #14 "notification buttons
also print BTKEY" assumption in a capture report.

Witness recipe: `adb logcat -s flutter | grep BTKEY` — never
`logcat -s OwnToneAudioHandler:*` (see 29's tag trap). Full pass:
`reports/issue-14-btkey-probe-report.md`.

**Dated note (2026-11-29, #11 diagnosis):** a missing `[BTKEY]` proves the
key did not reach the **Dart handler**, not that it did not reach the app.
In unpatched builds the plugin's Java-side `MediaSessionCallback` drops every
event at `if (listener == null) return` **before** Dart once the service has
been re-created inside a live process (invariant 59). At a broken-state
capture, read the `Media button session is …` owner line too: if it names
**our** package and BTKEY is silent, suspect the null-listener bug, not
session routing (the F2 template in `bt-avrcp-issue-11-host-pass-report.md`
is ambiguous without it).

---

### 59. `audio_service` is a patched local copy; the patch is the #11 fix

`pubspec.yaml` pins `audio_service` with a `dependency_overrides` path entry
to `third_party/audio_service/` — the published **0.18.19** package
(byte-for-byte, `example/` omitted) plus the two-line fix from upstream
PR [ryanheise/audio_service#1177](https://github.com/ryanheise/audio_service/pull/1177):
`AudioServicePlugin.reattachHandler()`
(`if (audioHandlerInterface != null) AudioService.init(audioHandlerInterface);`)
and its call in `AudioService.onCreate()`.

**WHY:** unpatched, when the Android `AudioService` is destroyed and
re-created while the Flutter process stays alive (BACK + immediate launcher
reopen; `am stopservice` + `am start`; second `MainActivity` via
`am start -f 0x18000000` — all three reproduce on the Pixel 6 + ESP32
CarHarness, 2026-11-29), `AudioService.onDestroy` nulls the static
`listener` unconditionally, and both `AudioService.init` call sites
(`onAttachedToEngine`, `configure`) are gated on `audioHandlerInterface ==
null`, so they never re-run. Every `MediaSessionCompat.Callback` then
early-returns at `if (listener == null) return`: real Bluetooth/AVRCP
passthrough keys (`onMediaButtonEvent` → `onClick` → `click()`) **and** the
media-notification transport buttons go silently dead, while in-app controls
(direct Dart handler calls) and A2DP audio keep working. That is GitHub #11's
exact symptom set. Upstream issue
[#1176](https://github.com/ryanheise/audio_service/issues/1176) is open and
PR #1177 unmerged as of 2026-11-30; 0.18.19 is still the latest release, so
"just upgrade" is not available.

**BREAKS IF UNDONE:** deleting the override or the two-line patch while
upstream #1177 is unmerged silently reintroduces #11 — head-unit and
notification controls die after any service re-creation inside a live
process, intermittently, invisible to every existing test. The static guard
in `test/static_guards_test.dart` (cites this entry) fails `flutter test`
mechanically; its negative controls were run 2026-11-29 (each tampered
artifact turned it RED).

**REMOVAL CONDITION:** when the latest `audio_service` release contains
PR #1177 — identifiable by the upstream CHANGELOG line "Fix media session
commands being ignored after AudioService is recreated on Android". Check:
`gh api repos/ryanheise/audio_service/releases/latest --jq .tag_name` (a tag
newer than `audio_service-v0.18.19`) — then delete the override,
`third_party/audio_service/`, and the guard, and upgrade normally. The
No upstream subscription is needed — the release-tag check above is the
self-detecting mechanism (maintainer's call, 2026-11-30).

**RESOLVED CONCERN (2026-11-29):** why vendoring over a `git:` override —
PR #1177 targets upstream's `minor` branch (carries other unreleased
changes) and a contributor branch can move or vanish; vendoring pins exactly
0.18.19 + the one known patch. Why not reflection on the plugin's private
statics from `MainActivity` — rejected in the issue's remediation plan; the
patched call site is the upstream-sanctioned fix.

**RESOLVED CONCERN (2026-11-29):** "the release build hides it" — the
`[BTKEY]` probe is debug-only; release-build verification used
`dumpsys media_session` (active item id + state transitions) as the witness,
and the patch is Java-side so debug/release behaviour is identical.

---

## Test infrastructure

### 36. The automated test suite and its CI gate are load-bearing

`test/` (Dart) + `android/app/src/test/` (Kotlin JVM) +
`.github/workflows/flutter-test.yaml` (runs `flutter analyze` + `flutter test`
on every PR). Every test cites the invariant it guards; the static guards
(`test/static_guards_test.dart`) are what mechanically enforce invariants 3, 4,
17 and backlog check C.

**WHY:** this is the first automated safety net the project has had. The two
extractions made to make code testable are themselves load-bearing:
`lib/presentation/services/queue_indices.dart` (`queueCurrentRow` /
`queueBaseIndexForRow`, invariant 19) and top-level `detectImageExtension` in
`FileOperations.kt` (invariant 35).

**BREAKS IF UNDONE:** deleting or "tidying" the tests/CI, or inlining the
extracted functions back into their widgets, silently removes the guard without
any other signal. A PR that turns `flutter test` red or reintroduces a guarded
token is failing for a reason — do not adjust the test to match a regression.

**Environment gotchas (cost a session to re-derive):**
- The Dart 3.11 SDK has **no in-place `List.reverse()`** — it was removed from
  the core `List` interface. To reverse, swap explicitly
  (`[l[1], l[0]]`) or build a new list. `..sort()` still exists.
- Gradle must run under **JDK 17** on this machine. The default JVM is too new
  for the Kotlin compiler embedded in `build.gradle.kts` (fails with
  `IllegalArgumentException: <major version>` in `JavaVersion.parse`). Run
  `./gradlew :app:testDebugUnitTest` with
  `-Dorg.gradle.java.home=/Library/Java/JavaVirtualMachines/zulu-17.jdk/Contents/Home`.
  Kotlin tests are deliberately NOT in CI (they need the Android SDK).
- The synced music library lives in the **SAF tree** (`Music/`), which persists
  across app uninstall; only the app DB is wiped. A fresh install re-syncs but
  the 194 files are already on disk (the worker logs
  "Found N existing files in tracks directory").

---

### 48. Widget-test environment: two constraints the harness is built around

Both are documented in the header of `test/widget_test_helpers.dart` and cost
a session to discover (the 2026-10-13 widget-test program):

1. **FakeAsync I/O.** `testWidgets()` bodies run under a fake event loop in
   which the FFI SQLite layer's real I/O (opening the file) never completes.
   All database setup therefore happens in plain `test()` calls (the real
   async zone) that run first, and a pump loop must never await a DB future —
   the screen's own `_loadTracks()` completes during pumping against the
   database already opened in the real zone, and the test only pumps until
   the rendered output appears.
2. **Shared FFI DB file race.** `databaseFactoryFfiNoIsolate` resolves to the
   fixed path `.dart_tool/sqflite_common_ffi/databases/owntone_sync.db`
   (`DatabaseHelper` hard-codes the file name), and
   `test/database/database_migration_test.dart` drives that same file in
   parallel isolates under `flutter test`'s default file parallelism.
   Seeding is **check-and-insert**: never delete or recreate the file, never
   delete rows, and wait for the file to go quiescent before writing
   (a stable `mtime` across two polls after observed churn, or a 7 s
   no-churn observation).

**BREAKS IF UNDONE:** awaiting a DB future inside a pump loop hangs the test
to its timeout (constraint 1 — a hang with no progress is a zone bug, not
slowness); deleting/recreating the shared file makes the suite flaky under
parallelism (constraint 2 — two connections at one path with different
inodes are not safe to write concurrently: `database is locked`, `disk I/O
error`, or a poisoned `readonly` connection). Any new widget test that seeds
or opens the DB must go through the helper, not re-derive this.

---

### 49. The geometry guards are a contract, not a snapshot

`test/detail_header_geometry_test.dart` encodes the **requirement** — spec B3
(detail header with artwork/title/metadata, collapsing on scroll) plus the two
blocker entries (2026-10-13 expanded, 2026-10-08 collapsed) — **not current
behaviour**. Nobody may weaken them (shrink finders, add tolerances, remove
assertions) to make them pass: a guard that no longer measures overlap is
worse than none. If one looks wrong, it gets adjudicated (orchestrator +
user), not edited.

**WHY:** this is constraint 5 of the widget-test program, and the reason Unit
A was required to end **RED** on the overlap assertions (harness errors like
`MissingPluginException` or finder-not-found mean fix the harness, not loosen
the guard). A guard that has been quietly widened to match a regression
turns the whole suite green while the defect ships.

**BREAKS IF UNDONE:** re-anchoring, re-theming, or "tidying" the detail
headers in a way that reintroduces an overlap will fail these guards — that
failure is the point. Editing the guards to make a real regression green
silently re-arms the 2026-10-13 / 2026-10-08 defects with no other signal.
The screen smoke tests (`test/screen_smoke_test.dart`) are the same class of
net: render + a few cited assertions, not a behaviour spec — they are not a
licence to loosen the geometry guards.

---

## Maintaining this file

**Every phase, before writing your report:** promote anything a future phase
must not undo into this file, in the format above. A fact that only lives in a
phase report will be missed — reports are historical records, not guidance, and
a later session reading one gets a partial picture.

If you resolved a concern that looked real but wasn't, add it as a
**RESOLVED CONCERN** on the relevant entry. That field exists specifically to
stop the next session re-deriving it.

Keep entries short. This file is read in full, every phase, by everyone.
