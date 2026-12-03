import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:audio_service/audio_service.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/local_database_repository.dart';
import '../controllers/playback_controller.dart';
import '../providers/browse_provider.dart';
import '../services/audio_handler.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/star_rating.dart';
import 'album_detail_screen.dart';
import 'artist_detail_screen.dart';

/// Hero tag shared by the mini player artwork and the sheet artwork.
const String nowPlayingArtworkHeroTag = 'now_playing_artwork_hero';

/// Presents the Now Playing sheet as a modal bottom sheet (never a pushed
/// route): drag-to-dismiss, back gesture dismisses, and the artwork can
/// hero from the mini player.
void showNowPlayingSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => const NowPlayingSheet(),
  );
}

class NowPlayingSheet extends StatefulWidget {
  const NowPlayingSheet({super.key});

  @override
  State<NowPlayingSheet> createState() => _NowPlayingSheetState();
}

class _NowPlayingSheetState extends State<NowPlayingSheet> {
  late final PlaybackController _controller;
  // Captured in initState (like _controller): an ancestor lookup during
  // dispose is unsafe once the tree is deactivated.
  late final BrowseProvider _browseProvider;
  StreamSubscription<MediaItem>? _skippedTrackSubscription;
  StreamSubscription<QueueExhaustedReason>? _queueExhaustedSubscription;
  String? _lastNoticeTrackId;
  DateTime? _lastNoticeAt;
  // True once a rating was committed while this sheet was open; the library
  // list under the sheet holds stale row data and is refreshed on dismiss.
  bool _ratingCommitted = false;
  // The sheet's OWN messenger. `ScaffoldMessenger.of(this.context)` would
  // resolve to an ancestor messenger (the nearest one above the route),
  // whose snackbar renders behind this sheet's barrier — invisible. The key
  // captures the messenger created in build(), which is a DESCENDANT of
  // this.context and therefore invisible to findAncestorStateOfType.
  final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Captured here (not read in dispose): looking up an ancestor during
    // dispose is unsafe once the element tree is deactivated.
    _controller = context.read<PlaybackController>();
    _browseProvider = context.read<BrowseProvider>();
    // While this sheet is open it owns the A9 skipped-track notice; the
    // Library screen suppresses its own so exactly one notice is shown.
    _controller.nowPlayingSheetOpen.value = true;
    _skippedTrackSubscription = _controller.skippedTrack.listen(_onSkippedTrack);
    // While this sheet is open it owns the A9 queue-exhausted notice too;
    // the Library screen suppresses its own (mirroring the skipped-track
    // handoff).
    _queueExhaustedSubscription = _controller.queueExhausted.listen(
      _onQueueExhausted,
    );
  }

  @override
  void dispose() {
    _skippedTrackSubscription?.cancel();
    _queueExhaustedSubscription?.cancel();
    _controller.nowPlayingSheetOpen.value = false;
    if (_ratingCommitted) _browseProvider.refresh();
    super.dispose();
  }

  /// A rating was committed on the artwork overlay: persist it locally (the
  /// sync worker pushes it at the next sync) and flag the library for a
  /// refresh when this sheet is dismissed.
  void _onRatingCommitted(int trackId, int rating) {
    _ratingCommitted = true;
    unawaited(LocalDatabaseRepository().setTrackRating(trackId, rating));
  }

  /// A9: the queue ran out of playable tracks, rendered on this sheet's own
  /// ScaffoldMessenger so it is visible while the sheet is open.
  void _onQueueExhausted(QueueExhaustedReason reason) {
    if (!mounted) return;
    final message = reason == QueueExhaustedReason.allFailed
        ? 'No playable tracks in the queue - sync again to repair missing files'
        : 'Queue ended - no more playable tracks';
    _messengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: Duration(
          seconds: reason == QueueExhaustedReason.allFailed ? 6 : 3,
        ),
      ),
    );
  }

  /// A9: one-line, non-blocking notice naming the skipped track, rendered on
  /// this sheet's own ScaffoldMessenger (via [_messengerKey]) so it is
  /// visible while the sheet is open (the ancestor messenger's snackbar
  /// renders behind the sheet).
  void _onSkippedTrack(MediaItem item) {
    if (!mounted) return;
    final now = DateTime.now();
    final recent =
        _lastNoticeTrackId == item.id &&
        _lastNoticeAt != null &&
        now.difference(_lastNoticeAt!) < const Duration(seconds: 5);
    if (recent) return;
    _lastNoticeTrackId = item.id;
    _lastNoticeAt = now;
    _messengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text('Skipped "${item.title}" - could not be played'),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _goToAlbum(MediaItem item) {
    final album = item.album ?? '';
    if (album.isEmpty) return;
    final nav = Navigator.of(context);
    nav.pop();
    nav.push(
      MaterialPageRoute(
        builder: (_) => AlbumDetailScreen(
          albumName: album,
          artistName: item.artist ?? '',
          artworkPath: _artFilePath(item.artUri),
          albumArtist: item.extras?['albumArtist'] as String?,
          year: item.extras?['year'] as int?,
        ),
      ),
    );
  }

  void _goToArtist(MediaItem item) {
    final artist = item.artist ?? '';
    if (artist.isEmpty) return;
    final nav = Navigator.of(context);
    nav.pop();
    nav.push(
      MaterialPageRoute(builder: (_) => ArtistDetailScreen(artistName: artist)),
    );
  }

  void _showTrackInfo(MediaItem item) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(item.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.artist ?? ''),
            if ((item.album ?? '').isNotEmpty) Text(item.album!),
            const SizedBox(height: 8),
            if (item.duration != null)
              Text('Duration: ${_formatTime(item.duration!)}'),
            if (item.artUri != null)
              Text('File: ${item.artUri!.toFilePath()}',
                  style: Theme.of(dialogContext).textTheme.bodySmall),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.read<PlaybackController>();
    final screenHeight = MediaQuery.sizeOf(context).height;

    // An explicit height makes the framework lay this out as a true bottom
    // sheet (bottom-aligned, rounded top, barrier, drag-to-dismiss). A
    // full-height child would instead become a full-screen page with the
    // content top-aligned.
    return ScaffoldMessenger(
      key: _messengerKey,
      child: SizedBox(
        width: double.infinity,
        height: screenHeight * 0.92,
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: SafeArea(
            top: false,
            child: StreamBuilder<MediaItem?>(
              stream: controller.mediaItem,
              builder: (context, itemSnapshot) {
                final item = itemSnapshot.data;
                if (item == null) {
                  return const Center(child: Text('No track playing'));
                }
                return ListView(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  children: [
                    Center(
                      child: Container(
                        width: 32,
                        height: 4,
                        decoration: BoxDecoration(
                          // B8 grey sweep: was Colors.grey[400]. Flutter's
                          // M3 BottomSheet handle default resolves to plain
                          // colorScheme.onSurfaceVariant (its doc mentions
                          // @0.4 but the code path — _BottomSheetDefaultsM3
                          // .dragHandleColor — carries no alpha); outlineVariant
                          // reads equivalent here and keeps it visible without
                          // glaring on the dark surface.
                          color: Theme.of(context).colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    _AlbumArtWithRating(
                      item: item,
                      onRatingCommitted: _onRatingCommitted,
                    ),
                    const SizedBox(height: 24),
                    _buildTrackInfo(context, item),
                    const SizedBox(height: 16),
                    _buildOrigin(controller),
                    const SizedBox(height: 24),
                    _SeekControl(controller: controller),
                    const SizedBox(height: 24),
                    _buildPlaybackControls(context, controller, item),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  String? _artFilePath(Uri? artUri) {
    if (artUri != null && artUri.scheme == 'file') {
      final path = artUri.toFilePath();
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  Widget _buildTrackInfo(BuildContext context, MediaItem item) {
    return Column(
      children: [
        Text(
          item.title,
          style: Theme.of(context).textTheme.headlineSmall,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
        Text(
          item.artist ?? '',
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if ((item.album ?? '').isNotEmpty && item.album != item.artist) ...[
          const SizedBox(height: 4),
          Text(
            item.album!,
            // B8 grey sweep: was Colors.grey[600], illegible on the dark sheet
            // surface (the sheet background is colorScheme.surface).
            style: TextStyle(
              fontSize: 16,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }

  Widget _buildOrigin(PlaybackController controller) {
    return StreamBuilder<QueueOrigin?>(
      stream: controller.queueOrigin,
      builder: (context, snapshot) {
        final origin = snapshot.data;
        if (origin == null) return const SizedBox.shrink();
        return Text(
          'Playing from ${origin.displayName}',
          style: TextStyle(
            fontSize: 13,
            // B8 grey sweep: was Colors.grey[600] (same dark-surface
            // legibility fix as the album line above).
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        );
      },
    );
  }

  Widget _buildPlaybackControls(
    BuildContext context,
    PlaybackController controller,
    MediaItem item,
  ) {
    final primary = Theme.of(context).colorScheme.primary;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return StreamBuilder<PlaybackState>(
      stream: controller.playbackState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final isPlaying = state?.playing ?? false;
        final shuffleOn = state?.shuffleMode == AudioServiceShuffleMode.all;
        final repeatMode = state?.repeatMode ?? AudioServiceRepeatMode.none;

        return Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  tooltip: shuffleOn ? 'Shuffle off' : 'Shuffle on',
                  icon: Icon(
                    Icons.shuffle,
                    size: 30,
                    color: shuffleOn ? primary : onSurface,
                  ),
                  onPressed: () => controller.toggleShuffle(),
                ),
                IconButton(
                  tooltip: 'Previous',
                  icon: const Icon(Icons.skip_previous, size: 44),
                  onPressed: () => controller.skipToPrevious(),
                ),
                IconButton(
                  tooltip: isPlaying ? 'Pause' : 'Play',
                  icon: Icon(
                    isPlaying ? Icons.pause_circle : Icons.play_circle,
                    size: 68,
                    color: primary,
                  ),
                  onPressed: () {
                    if (isPlaying) {
                      controller.pause();
                    } else {
                      controller.play();
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Next',
                  icon: const Icon(Icons.skip_next, size: 44),
                  onPressed: () => controller.skipToNext(),
                ),
                IconButton(
                  tooltip: switch (repeatMode) {
                    AudioServiceRepeatMode.one => 'Repeat one',
                    AudioServiceRepeatMode.all => 'Repeat all',
                    _ => 'Repeat off',
                  },
                  icon: Icon(
                    switch (repeatMode) {
                      AudioServiceRepeatMode.one => Icons.repeat_one,
                      AudioServiceRepeatMode.all => Icons.repeat,
                      _ => Icons.repeat_outlined,
                    },
                    size: 28,
                    color:
                        repeatMode == AudioServiceRepeatMode.none
                            ? onSurface
                            : primary,
                  ),
                  onPressed: () => controller.cycleRepeat(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  tooltip: 'Queue',
                  icon: const Icon(Icons.queue_music, size: 28),
                  onPressed: () => showQueueSheet(context),
                ),
                const Spacer(),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: (value) {
                    switch (value) {
                      case 'album':
                        _goToAlbum(item);
                      case 'artist':
                        _goToArtist(item);
                      case 'info':
                        _showTrackInfo(item);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'album', child: Text('Go to album')),
                    const PopupMenuItem(value: 'artist', child: Text('Go to artist')),
                    const PopupMenuItem(value: 'info', child: Text('Track info')),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

ImageProvider _artImageProvider(Uri? artUri) {
  if (artUri != null && artUri.scheme == 'file') {
    final file = File(artUri.toFilePath());
    if (file.existsSync()) {
      return FileImage(file);
    }
  }
  return const AssetImage('assets/images/placeholder_album_art.png');
}

/// The Now Playing artwork with a tap-to-toggle rating overlay (HTML5
/// video-controls behaviour): tapping the artwork reveals the star control,
/// tapping again hides it, and it auto-hides after a few seconds idle. The
/// auto-hide timer is suspended while a rating drag is in progress and
/// re-armed after release. The rating loads from the local DB for the current
/// track and reloads whenever the track changes.
class _AlbumArtWithRating extends StatefulWidget {
  final MediaItem item;
  final void Function(int trackId, int rating) onRatingCommitted;

  const _AlbumArtWithRating({
    required this.item,
    required this.onRatingCommitted,
  });

  @override
  State<_AlbumArtWithRating> createState() => _AlbumArtWithRatingState();
}

class _AlbumArtWithRatingState extends State<_AlbumArtWithRating> {
  int? _trackId;
  int _rating = 0;
  bool _loaded = false;
  bool _visible = false;
  bool _dragging = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _trackId = int.tryParse(widget.item.id);
    _loadRating();
  }

  @override
  void didUpdateWidget(_AlbumArtWithRating oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _hideTimer?.cancel();
      _trackId = int.tryParse(widget.item.id);
      _loaded = false;
      _dragging = false;
      setState(() => _visible = false);
      _loadRating();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadRating() async {
    final id = _trackId;
    if (id == null) return;
    final track = await LocalDatabaseRepository().getTrackById(id);
    // The track may have changed (or the sheet closed) while the read was
    // in flight; only apply the result for the track we started reading for.
    if (!mounted || int.tryParse(widget.item.id) != id) return;
    setState(() {
      _rating = track?.rating ?? 0;
      _loaded = true;
    });
  }

  void _hide() {
    if (!mounted) return;
    setState(() => _visible = false);
  }

  void _toggle() {
    if (_dragging) return;
    _hideTimer?.cancel();
    setState(() => _visible = !_visible);
    if (_visible) {
      _hideTimer = Timer(const Duration(seconds: 5), _hide);
    }
  }

  void _onDragStart() {
    _dragging = true;
    _hideTimer?.cancel();
  }

  void _onRelease(int settled) {
    _dragging = false;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), _hide);
    if (settled != _rating) {
      final id = _trackId;
      if (id == null) return;
      _rating = settled;
      widget.onRatingCommitted(id, settled);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Bounded square: this widget sits in a vertical ListView (unbounded
    // height), so a StackFit.expand Stack must be size-constrained here or
    // it asserts in performLayout and blanks the sheet.
    final width = MediaQuery.sizeOf(context).width * 0.55;
    return Hero(
      tag: nowPlayingArtworkHeroTag,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggle,
          child: SizedBox(
            width: width,
            height: width,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image(
                  image: _artImageProvider(widget.item.artUri),
                  fit: BoxFit.cover,
                ),
                if (_visible && _loaded)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black38,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: RatingControl(
                        rating: _rating,
                        onDragStart: _onDragStart,
                        onTap: _toggle,
                        onCommit: _onRelease,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Seek bar built on [PositionData]: max is the duration, the seek happens
/// once on release, and the scrub target time is shown while dragging.
class _SeekControl extends StatefulWidget {
  const _SeekControl({required this.controller});

  final PlaybackController controller;

  @override
  State<_SeekControl> createState() => _SeekControlState();
}

class _SeekControlState extends State<_SeekControl> {
  Duration? _scrubTarget;

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PositionData>(
      stream: widget.controller.positionData,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final position = data?.position ?? Duration.zero;
        final decodedDuration = data?.duration;
        final effectiveDuration =
            (decodedDuration != null && decodedDuration > Duration.zero)
                ? decodedDuration
                : Duration.zero;
        final hasDuration = effectiveDuration > Duration.zero;
        final safePosition =
            position > effectiveDuration ? effectiveDuration : position;
        final displayPosition = _scrubTarget ?? safePosition;
        final max =
            hasDuration ? effectiveDuration.inMilliseconds.toDouble() : 1.0;
        final value =
            (_scrubTarget ?? safePosition).inMilliseconds
                .toDouble()
                .clamp(0.0, max);

        return Column(
          children: [
            Row(
              children: [
                Text(
                  _formatTime(displayPosition),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const Spacer(),
                Text(
                  _formatTime(effectiveDuration),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            SliderTheme(
              data: SliderThemeData(
                activeTrackColor: Theme.of(context).colorScheme.primary,
                // B8 grey sweep: was Colors.grey[300] (near-invisible on
                // dark). Deliberate deviation from Flutter's M3 slider
                // default (surfaceContainerHighest): on this scheme's
                // #121212 surface override that is near-black; outlineVariant
                // measures luma ~70 over surface ~18 — visible in both schemes.
                inactiveTrackColor: Theme.of(context).colorScheme.outlineVariant,
                thumbColor: Theme.of(context).colorScheme.primary,
                overlayColor:
                    Theme.of(context).colorScheme.primary.withValues(alpha: 0.2),
                trackHeight: 4,
              ),
              child: Slider(
                value: value,
                max: max,
                onChanged: (value) {
                  // Display-only while dragging; the seek happens on release.
                  setState(() => _scrubTarget = Duration(milliseconds: value.toInt()));
                },
                onChangeEnd: (value) {
                  final target = Duration(milliseconds: value.toInt());
                  setState(() => _scrubTarget = null);
                  widget.controller.seek(target);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

String _formatTime(Duration duration) {
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  final hours = duration.inHours;
  if (hours > 0) {
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }
  return '${duration.inMinutes}:$seconds';
}
