package dev.educoder.owntone_sync

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.BatteryManager
import android.util.Log
import androidx.documentfile.provider.DocumentFile
import androidx.work.CoroutineWorker
import androidx.work.ForegroundInfo
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.ExistingWorkPolicy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import com.squareup.moshi.Moshi
import com.squareup.moshi.JsonClass
import java.io.IOException

class BackgroundSyncWorker(
    context: Context,
    params: WorkerParameters
) : CoroutineWorker(context, params) {

    companion object {
        private const val TAG = "BackgroundSyncWorker"
    }

    /**
     * Handles a CancellationException thrown while doWork() was running, from
     * wherever it originated (setForeground(), a suspend call inside the sync
     * loop, etc). WorkManager stops a worker's coroutine for two very
     * different reasons and we need to tell them apart:
     *
     *  - The user tapped "Cancel" (stopReason == STOP_REASON_CANCELLED_BY_APP):
     *    a real, terminal cancellation - log it to sync history.
     *  - Anything else (charging/Wi-Fi constraint no longer met, Doze,
     *    background execution limits, timeout, ...): WorkManager itself
     *    re-enqueues and automatically re-runs this same work once the
     *    condition is met again. This can happen many times in a row (e.g.
     *    a battery trickle-charging near 100% flips the "charging" signal on
     *    and off repeatedly overnight), so it must NOT be logged as a
     *    cancellation or a failure each time - that's what was flooding sync
     *    history with dozens of spurious "Cancelled"/"Failed" entries.
     */
    private suspend fun handleInterruption(
        startTime: Long,
        triggerType: String,
        cause: CancellationException,
        eventTrackingEnabled: Boolean,
        eventSyncResult: EventSyncResult
    ): Result {
        val duration = System.currentTimeMillis() - startTime

        if (stopReason == WorkInfo.STOP_REASON_CANCELLED_BY_APP) {
            Log.i(TAG, "Sync cancelled by user")
            try {
                DatabaseHelper(applicationContext).insertSyncHistory(
                    DatabaseHelper.SyncHistoryRecord(
                        timestamp = System.currentTimeMillis(),
                        status = "cancelled",
                        playlistsSynced = 0,
                        tracksDownloaded = 0,
                        tracksDeleted = 0,
                        playsSynced = if (eventTrackingEnabled) eventSyncResult.playsSynced else null,
                        skipsSynced = if (eventTrackingEnabled) eventSyncResult.skipsSynced else null,
                        errorMessage = "Cancelled by user",
                        durationMs = duration,
                        triggerType = triggerType
                    )
                )
            } catch (dbError: Exception) {
                Log.e(TAG, "Failed to log cancellation to database", dbError)
            }

            SyncProgressBroadcaster.dismissNotification(applicationContext)
            SyncProgressBroadcaster.broadcastSyncComplete("cancelled", "Cancelled by user")
            return Result.success()
        }

        Log.w(
            TAG,
            "Sync interrupted by system (stopReason=$stopReason), " +
                "WorkManager will retry automatically once conditions are met",
            cause
        )
        SyncProgressBroadcaster.dismissNotification(applicationContext)
        SyncProgressBroadcaster.broadcastSyncComplete(
            "interrupted",
            "Sync paused - will resume automatically once charging/Wi-Fi conditions are met"
        )
        // The Result we return here is moot when WorkManager itself stopped the
        // job for a constraint it's still tracking (it controls the outcome),
        // but failure() is the safe choice for any other stop reason.
        return Result.failure()
    }

    /**
     * Is the device connected to any power source (AC, USB, or wireless
     * charger) right now? Deliberately NOT "is the battery actively
     * charging" (BatteryManager.EXTRA_STATUS / isCharging) - once a battery
     * is near-full, Android trickle-charges it, flipping the "charging"
     * signal on and off every few minutes to avoid overcharging while still
     * being plugged in the whole time. EXTRA_PLUGGED reflects the physical
     * connection instead, so it stays stable across those trickle cycles.
     */
    private fun isPluggedIn(context: Context): Boolean {
        val batteryStatus = context.registerReceiver(
            null,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        )
        val plugged = batteryStatus?.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1) ?: -1
        return plugged > 0
    }

    /** Reads the user's saved sync schedule, or null if unset/unparseable. */
    private fun readSyncSchedule(context: Context): SyncSchedule? {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val syncScheduleJson = prefs.getString("flutter.sync_schedule", null) ?: return null
        return try {
            Moshi.Builder().build().adapter(SyncSchedule::class.java).fromJson(syncScheduleJson)
        } catch (e: Exception) {
            Log.e(TAG, "Error parsing sync schedule", e)
            null
        }
    }

    private suspend fun <T> loggedOperation(
        operation: String,
        block: suspend () -> T
    ): T {
        Log.d(TAG, "Starting: $operation")
        return try {
            val result = block()
            Log.d(TAG, "Completed: $operation")
            result
        } catch (e: Exception) {
            Log.e(TAG, "Failed: $operation", e)
            throw SyncException("$operation failed: ${e.message}", e)
        }
    }

    private suspend fun <T> withTimeout(
        timeoutMs: Long,
        operationName: String,
        block: suspend () -> T
    ): T {
        return withContext(Dispatchers.IO) {
            try {
                kotlinx.coroutines.withTimeout(timeoutMs) {
                    block()
                }
            } catch (e: kotlinx.coroutines.TimeoutCancellationException) {
                throw SyncException("Timeout after ${timeoutMs}ms: $operationName")
            }
        }
    }

    private fun createInitialForegroundInfo(): ForegroundInfo {
        return SyncProgressBroadcaster.createForegroundInfo(
            applicationContext,
            id,  // worker.id
            currentPlaylist = "Initializing sync...",
            currentPlaylistIndex = 0,
            totalPlaylists = 1,
            downloadedTracks = 0,
            totalTracks = 0,
            currentTrackTitle = null,
            downloadProgress = null
        )
    }

    override suspend fun doWork(): Result {
        return try {
            doWorkInternal()
        } finally {
            // Structural re-arm: no matter how this run ends - success,
            // failure, user cancel, system interruption, skip - the next
            // scheduled sync is re-queued. This generalizes the rule stated
            // at the skip-today site ("skipping today must not break the
            // recurring schedule") from per-path patches into a guarantee,
            // so a new exit path cannot silently kill the chain.
            // scheduleNextSync() reads flutter.sync_schedule fresh and
            // returns early when !schedule.enabled, so this cannot
            // resurrect a schedule the user disabled.
            scheduleNextSync()
        }
    }

    private suspend fun doWorkInternal(): Result {
        val worker = this@BackgroundSyncWorker
        val triggerType = inputData.getString("trigger_type") ?: "scheduled"
        val startTime = System.currentTimeMillis()

        // Charging is checked here, once, at the moment the sync is about to
        // start - NOT as a WorkManager Constraint (which re-checks Android's
        // "actively charging" signal continuously and stops the job the
        // instant it flips, which trickle-charging near 100% does over and
        // over all night). "Plugged into power" is what actually matters -
        // the device can top up the battery whenever needed for as long as
        // it stays plugged in, whether or not the charging chip happens to
        // be active at this exact moment. A manual sync always proceeds
        // regardless, same as it always has.
        if (triggerType != "manual") {
            val schedule = readSyncSchedule(applicationContext)
            if (schedule?.requiresCharging == true && !isPluggedIn(applicationContext)) {
                Log.i(TAG, "Skipping scheduled sync - device is not plugged in")
                try {
                    DatabaseHelper(applicationContext).insertSyncHistory(
                        DatabaseHelper.SyncHistoryRecord(
                            timestamp = System.currentTimeMillis(),
                            status = "skipped",
                            playlistsSynced = 0,
                            tracksDownloaded = 0,
                            tracksDeleted = 0,
                            playsSynced = null,
                            skipsSynced = null,
                            errorMessage = "Device not plugged into power",
                            durationMs = System.currentTimeMillis() - startTime,
                            triggerType = triggerType
                        )
                    )
                } catch (dbError: Exception) {
                    Log.e(TAG, "Failed to log skipped sync to database", dbError)
                }
                SyncProgressBroadcaster.broadcastSyncComplete(
                    "skipped",
                    "Device not plugged into power"
                )
                // Skipping today must not break the recurring schedule; the
                // re-arm happens in doWork's finally, like every other
                // exit.
                return Result.success()
            }
        }

        // CRITICAL: Call setForeground IMMEDIATELY before any other work
        // This prevents WorkManager from killing the job on Android 12+
        try {
            setForeground(createInitialForegroundInfo())
            Log.i(TAG, "Foreground service started successfully")
        } catch (e: CancellationException) {
            // WorkManager stopped us before we even got going - e.g. the
            // charging/Wi-Fi constraint was already unmet again by the time
            // this restart attempt began. Not a real failure - see
            // handleInterruption().
            return handleInterruption(startTime, triggerType, e, false, EventSyncResult(0, 0, 0))
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start foreground service - sync cannot proceed", e)

            // If we can't start foreground service, we must fail immediately
                        val errorMsg = if (
                android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S &&
                e is android.app.ForegroundServiceStartNotAllowedException
            ) {
                "Cannot start sync: Foreground service not allowed (check app permissions and battery settings)"
            } else {
                "Cannot start sync: ${e.message}"
            }

            // Log failure to history
            try {
                val dbHelper = DatabaseHelper(applicationContext)
                dbHelper.insertSyncHistory(
                    DatabaseHelper.SyncHistoryRecord(
                        timestamp = System.currentTimeMillis(),
                        status = "failed",
                        playlistsSynced = 0,
                        tracksDownloaded = 0,
                        tracksDeleted = 0,
                        playsSynced = null,
                        skipsSynced = null,
                        errorMessage = errorMsg,
                        durationMs = System.currentTimeMillis() - startTime,
                        triggerType = triggerType
                    )
                )
            } catch (dbError: Exception) {
                Log.e(TAG, "Failed to log foreground service failure", dbError)
            }

            SyncProgressBroadcaster.dismissNotification(applicationContext)
            SyncProgressBroadcaster.broadcastSyncComplete("failed", errorMsg)
            return Result.failure()
        }

        // Flag to track if we've already written history (prevent duplicates)
        var historyWritten = false

        // Declare before the try block so catch handlers can capture them
        var eventTrackingEnabled = true
        var eventSyncResult = EventSyncResult(0, 0, 0)

        return withContext(Dispatchers.IO) {
            try {
                Log.i(TAG, "=== SYNC WORKER STARTED ===")
                Log.i(TAG, "Worker ID: ${worker.id}")
                Log.i(TAG, "Run attempt: ${worker.runAttemptCount}")
                Log.i(TAG, "Tags: ${worker.tags}")
                Log.i(TAG, "Trigger type: $triggerType")

                SyncProgressBroadcaster.updateProgress(
                    applicationContext, worker, "Starting sync...", 0, 0, 0, 0
                )

            Log.i(TAG, "Starting background sync")

            // Get server URL from shared preferences
            val prefs = applicationContext.getSharedPreferences(
                "FlutterSharedPreferences",
                Context.MODE_PRIVATE
            )
            val serverUrl = prefs.getString("flutter.server_url", null)

            if (serverUrl == null) {
                Log.e(TAG, "No server URL configured")
                throw SyncException("No server URL configured")
            }

            // Initialize helpers
            val dbHelper = DatabaseHelper(applicationContext)
            val fileOps = FileOperations(applicationContext)
            val apiClient = OwnToneApiClient(serverUrl, fileOps)

            // Sync pending play/skip events
            eventSyncResult = EventSyncResult(0, 0, 0)
            Log.i(TAG, "Syncing pending play/skip events")
            eventSyncResult = syncEvents(applicationContext, worker, apiClient, dbHelper)

            // Track ratings (Phase 8): snapshot the pending rating edits
            // once, before the playlist loop. The pass below touches the v7
            // schema (the pending_track_edits table AND the
            // synced_tracks.rating column), and this worker opens the DB
            // without migrating, so if either is absent (a scheduled sync
            // that runs before the app has launched once after an update)
            // the whole rating pass is skipped and the rest of the sync
            // proceeds normally.
            val ratingPassActive = dbHelper.hasRatingSupport()
            if (!ratingPassActive) {
                Log.w(TAG, "Rating sync skipped: v7 schema not present (pending_track_edits table or synced_tracks.rating column missing)")
            }
            val pendingRatingEdits: MutableMap<Int, DatabaseHelper.PendingTrackEdit> =
                if (ratingPassActive) {
                    dbHelper.getPendingTrackEdits("rating").associateTo(mutableMapOf()) { it.trackId to it }
                } else {
                    mutableMapOf()
                }
            val ratingPush = mutableMapOf<Int, Int>()

            // Get selected playlist IDs - Flutter stores StringList with special encoding
            val playlistIdsString = prefs.getString("flutter.selected_playlist_ids", null)
            if (playlistIdsString == null || playlistIdsString.isEmpty()) {
                Log.i(TAG, "No playlists selected for sync")
                throw SyncException("No playlists selected for sync")
            }

            // Parse Flutter's StringList format: "prefix!["id1","id2"]"
            val playlistIds = try {
                val jsonPart = if (playlistIdsString.contains("!")) {
                    playlistIdsString.substringAfter("!")
                } else {
                    playlistIdsString
                }

                val moshi = Moshi.Builder().build()
                val adapter = moshi.adapter<Array<String>>(Array<String>::class.java)
                val list = adapter.fromJson(jsonPart) ?: emptyArray()
                list.map { it.toInt() }
            } catch (e: Exception) {
                Log.e(TAG, "Error parsing playlist IDs: $playlistIdsString", e)
                throw SyncException("Error parsing playlist IDs: $playlistIdsString", e)
            }

            if (playlistIds.isEmpty()) {
                Log.i(TAG, "No playlists selected for sync")
                throw SyncException("No playlists selected for sync")
            }

            var tracksDownloaded = 0
            var syncCancelled = false
            var cancellationReason: String? = null

            SyncProgressBroadcaster.updateProgress(
                applicationContext, worker, "Reading existing tracks", 0, playlistIds.size, 0, 0
            )

            // Get all existing files in tracks directory (one SAF call)
            val existingFiles = fileOps.getExistingFiles("tracks").toMutableSet()
            Log.d(TAG, "Found ${existingFiles.size} existing files in tracks directory")

            // Count total tracks first
            var totalTracks = 0
            for (playlistId in playlistIds) {
                try {
                    val tracksResponse = apiClient.getPlaylistTracks(playlistId)
                    totalTracks += tracksResponse.items.size
                } catch (e: Exception) {
                    Log.e(TAG, "Error counting tracks for playlist $playlistId", e)
                }
            }

            var tracksProcessed = 0;
            val playlistDetails = mutableListOf<Map<String, Any?>>()

            // Sync each playlist
            for ((playlistIndex, playlistId) in playlistIds.withIndex()) {
                // Check if work is cancelled
                if (isStopped) {
                    Log.i(TAG, "Sync cancelled by user")
                    syncCancelled = true
                    break
                }

                var playlistError: String? = null
                var playlistName = "Playlist $playlistId"
                var tracksInPlaylist = 0

                try {
                    Log.i(TAG, "Syncing playlist $playlistId")

                    // Fetch playlist metadata with timeout
                    val playlist = withTimeout(60000, "Fetching playlist metadata") {
                        val playlistsResponse = apiClient.getPlaylists()
                        playlistsResponse.items.find { it.id == playlistId }
                            ?: throw SyncException("Playlist $playlistId not found on server")
                    }

                    playlistName = playlist.name

                    // Update notification with playlist name
                    SyncProgressBroadcaster.updateProgress(
                        applicationContext, worker, "Validating playlist ${playlist.name}",
                        playlistIndex, playlistIds.size, tracksProcessed, totalTracks
                    )

                    // Fetch tracks for this playlist with timeout
                    val serverTracks = withTimeout(60000, "Fetching tracks for playlist ${playlist.name}") {
                        val tracksResponse = apiClient.getPlaylistTracks(playlistId)
                        tracksResponse.items
                    }

                    Log.i(TAG, "Playlist ${playlist.name} has ${serverTracks.size} tracks")

                    // Deduplicate tracks by ID (but keep original list for playlist_tracks table)
                    val uniqueTrackIds = serverTracks.map { it.id }.distinct()
                    val uniqueTracks = uniqueTrackIds.mapNotNull { trackId ->
                        serverTracks.find { it.id == trackId }
                    }

                    if (uniqueTracks.size < serverTracks.size) {
                        Log.d(TAG, "Deduplicated ${serverTracks.size} tracks to ${uniqueTracks.size} unique tracks")
                    }

                    tracksInPlaylist = serverTracks.size  // Original count for history

                    // Get existing tracks from database with timeout
                    val existingTracks = withTimeout(30000, "Querying database for existing tracks") {
                        dbHelper.getTracksByIds(uniqueTrackIds)
                    }

                    // Rating reconciliation (Phase 8): both sides are already
                    // in hand here, so this costs no extra HTTP. S is the
                    // server rating on the freshly fetched track; E is the
                    // pending edit (if any), whose base_value is the server
                    // value when the user's edit was made.
                    //   no E,  S != local  -> server changed: pull S
                    //   no E,  S == local  -> nothing
                    //   E,     S != base   -> server changed: server wins, drop E
                    //   E,     S == base   -> local edit only: queue the push
                    if (ratingPassActive) {
                        for (track in uniqueTracks) {
                            val local = existingTracks[track.id] ?: continue
                            val edit = pendingRatingEdits[track.id]
                            val serverRating = track.rating
                            if (edit == null) {
                                if (serverRating != local.rating) {
                                    dbHelper.updateTrackRating(track.id, serverRating)
                                }
                            } else {
                                val base = edit.baseValue.toIntOrNull()
                                if (base != null && serverRating == base) {
                                    // Push the user's value, not S: they can
                                    // differ (that is the whole point of the
                                    // edit), and the edit row is the record
                                    // of what the user set.
                                    edit.newValue.toIntOrNull()?.let { ratingPush[track.id] = it }
                                } else {
                                    // The server changed since the edit (or
                                    // the baseline is unreadable): server
                                    // wins in both places.
                                    dbHelper.updateTrackRating(track.id, serverRating)
                                    dbHelper.deletePendingTrackEdit(track.id, "rating")
                                    pendingRatingEdits.remove(track.id)
                                }
                            }
                        }
                    }

                    // Determine which tracks to download
                    val tracksToDownload = uniqueTracks.filter { track ->
                        val localTrack = existingTracks[track.id]
                        localTrack == null || !existingFiles.contains(localTrack.localPath)
                    }

                    Log.i(TAG, "Need to download ${tracksToDownload.size} tracks")

                    // Count already-validated tracks as processed
                    val alreadyValidatedCount = uniqueTracks.size - tracksToDownload.size
                    tracksProcessed += alreadyValidatedCount
                    Log.i(TAG, "${alreadyValidatedCount} tracks already on device")

                    // Download tracks
                    for (track in tracksToDownload) {
                        // Check if work is cancelled
                        if (isStopped) {
                            Log.i(TAG, "Sync cancelled, stopping downloads")
                            syncCancelled = true
                            cancellationReason = "Sync cancelled by user"
                            break
                        }

                        try {
                            // Download track with streaming
                            val downloadResult = apiClient.downloadTrack(
                                track,
                                onProgress = { bytesRead, totalBytes ->
                                    if (!isStopped) {
                                        try {
                                            val downloadProgress = if (totalBytes > 0) {
                                                (bytesRead.toDouble() / totalBytes.toDouble())
                                            } else {
                                                0.0
                                            }

                                            kotlinx.coroutines.runBlocking {
                                                SyncProgressBroadcaster.updateProgress(
                                                    applicationContext, worker, playlist.name,
                                                    playlistIndex, playlistIds.size,
                                                    tracksProcessed, totalTracks,
                                                    "Downloading ${track.title}", downloadProgress
                                                )
                                            }
                                        } catch (e: Exception) {
                                            Log.d(TAG, "Ignoring progress update error: ${e.message}")
                                        }
                                    }
                                },
                                isCancelled = { isStopped }
                            )

                            // Get the content URI for the downloaded file using DocumentFile
                            val musicFolderUriString = fileOps.getMusicFolderUri()
                            val contentUri = if (musicFolderUriString != null) {
                                try {
                                    val musicFolder = DocumentFile.fromTreeUri(applicationContext, Uri.parse(musicFolderUriString))
                                    val pathParts = downloadResult.filePath.split("/")
                                    var currentFolder: DocumentFile? = musicFolder
                                    for (i in 0 until pathParts.size - 1) {
                                        val part = pathParts[i]
                                        val child = currentFolder?.findFile(part)
                                        if (child != null && child.isDirectory) {
                                            currentFolder = child
                                        } else {
                                            currentFolder = null
                                            break
                                        }
                                    }
                                    val trackFileName = pathParts.last()
                                    currentFolder?.findFile(trackFileName)?.uri?.toString()
                                } catch (e: Exception) {
                                    Log.e(TAG, "Failed to get content URI for track: ${downloadResult.filePath}", e)
                                    null
                                }
                            } else {
                                null
                            }

                            // Save to database
                            dbHelper.insertOrUpdateTrack(
                                DatabaseHelper.SyncedTrack(
                                    id = track.id,
                                    title = track.title,
                                    artist = track.artist,
                                    album = track.album,
                                    albumArtist = track.albumArtist,
                                    localPath = downloadResult.filePath,
                                    serverPath = track.path,
                                    downloadTimestamp = System.currentTimeMillis(),
                                    fileSize = downloadResult.bytesWritten,
                                    genre = track.genre ?: "",
                                    lengthMs = track.lengthMs,
                                    trackNumber = track.trackNumber,
                                    discNumber = track.discNumber,
                                    year = track.year,
                                     artworkUrl = track.artworkUrl ?: "",
                                     artworkPath = null,
                                     contentUri = contentUri
                                 )
                             )

                             if (contentUri == null) {
                                 // This file was just (re)downloaded but its
                                 // document URI could not be resolved. A
                                 // content_uri cached from a previous
                                 // download is stale (the new file has a new
                                 // document id), so invalidate it explicitly
                                 // — the upsert preserves omitted columns.
                                 dbHelper.invalidateTrackContentUri(track.id)
                             }

                             // Add to existingFiles set to prevent duplicate downloads
                            existingFiles.add(downloadResult.filePath)

                            tracksDownloaded++
                            tracksProcessed++
                            Log.i(TAG, "Downloaded track: ${track.title} (${downloadResult.bytesWritten} bytes)")

                        } catch (e: java.io.InterruptedIOException) {
                            Log.i(TAG, "Download cancelled by user")
                            syncCancelled = true
                            cancellationReason = "Cancelled by user"
                            break
                        } catch (e: StorageFullException) {
                            Log.e(TAG, "Storage full - cancelling sync", e)
                            syncCancelled = true
                            cancellationReason = e.message ?: "Storage full - not enough space to continue sync"
                            break
                        } catch (e: Exception) {
                            Log.e(TAG, "Error downloading track ${track.id} (${track.title})", e)
                            // Continue to next track
                        }
                    }

                    // Add all tracks to playlist relationship (including duplicates from original list)
                    dbHelper.clearPlaylistTracks(playlistId)
                    for (track in serverTracks) {  // Use original list with duplicates
                        dbHelper.addTrackToPlaylist(playlistId, track.id)
                    }

                    // Update playlist metadata
                    dbHelper.insertOrUpdatePlaylist(
                        DatabaseHelper.SyncedPlaylist(
                            id = playlist.id,
                            name = playlist.name,
                            path = playlist.path,
                            type = playlist.type,
                            lastSynced = System.currentTimeMillis()
                        )
                    )

                    // Generate playlist file
                    generatePlaylistFile(playlist, serverTracks, dbHelper, fileOps)

                } catch (e: SyncException) {
                    Log.e(TAG, "Error syncing playlist $playlistId: ${e.message}", e)
                    playlistError = e.message
                } catch (e: Exception) {
                    Log.e(TAG, "Error syncing playlist $playlistId", e)
                    playlistError = "Unexpected error: ${e.message ?: e.javaClass.simpleName}"
                }

                // Record playlist in history (success or failure)
                playlistDetails.add(mapOf<String, Any?>(
                    "playlist_id" to playlistId,
                    "playlist_name" to playlistName,
                    "tracks_in_playlist" to tracksInPlaylist,
                    "error_message" to playlistError
                ))
            }

            // Artwork resolution (v8): one pass over every track whose
            // artwork_source IS NULL — freshly downloaded tracks and
            // tracks that have sat on disk since earlier versions take the
            // identical path (there is no separate backfill). Per-track
            // source precedence: embedded picture in the audio file (the
            // same content:// URI the player uses), then the server's
            // artwork endpoint, then 'none' when both were checked and
            // found nothing — the negative cache. A per-track failure
            // leaves that track's artwork_source NULL (retried next sync)
            // and must never fail the track download or the sync.
            if (syncCancelled) {
                Log.i(TAG, "Artwork resolution skipped: sync cancelled")
            } else if (!dbHelper.hasArtworkSupport()) {
                Log.w(TAG, "Artwork resolution skipped: v8 schema not present (artwork_source column missing)")
            } else {
                val artworkCancelled = resolveArtwork(
                    apiClient, fileOps, dbHelper, playlistIds.size,
                    tracksProcessed, totalTracks
                )
                if (artworkCancelled) {
                    syncCancelled = true
                    cancellationReason = "Cancelled by user"
                }
            }

            // Rating coverage sweep (Phase 8): the playlist loop only sees
            // tracks in currently selected playlists, so an edit on a track
            // that dropped out of every synced playlist (membership is
            // server-curated) would never push. Apply the same rules to the
            // remaining edit rows, fetching the server value per track.
            // Normally zero rows, therefore zero requests.
            if (ratingPassActive && !syncCancelled) {
                for ((trackId, edit) in pendingRatingEdits.toList()) {
                    if (trackId in ratingPush) continue
                    try {
                        val serverRating = apiClient.getTrack(trackId).rating
                        val base = edit.baseValue.toIntOrNull()
                        if (base != null && serverRating == base) {
                            edit.newValue.toIntOrNull()?.let { ratingPush[trackId] = it }
                        } else {
                            // Server wins. The local row may no longer exist
                            // (orphan cleanup); the update is a no-op then.
                            dbHelper.updateTrackRating(trackId, serverRating)
                            dbHelper.deletePendingTrackEdit(trackId, "rating")
                        }
                    } catch (e: Exception) {
                        // Leave the row in place: the next sync retries.
                        Log.e(TAG, "Rating sweep failed for track $trackId", e)
                    }
                }
            }

            // Push the queued rating edits: one bulk request, falling back
            // to per-track PUTs so one rejected track does not strand the
            // rest. Each edit row is deleted only when its own write
            // succeeded, so a failed push retries indefinitely (no
            // strike-out data loss, unlike pending_events).
            if (ratingPassActive && !syncCancelled && ratingPush.isNotEmpty()) {
                try {
                    apiClient.updateTrackRatings(ratingPush)
                    for (trackId in ratingPush.keys) {
                        dbHelper.deletePendingTrackEdit(trackId, "rating")
                    }
                    Log.i(TAG, "Pushed ${ratingPush.size} track rating(s) in one bulk request")
                } catch (e: Exception) {
                    Log.w(TAG, "Bulk rating push failed, falling back to per-track PUTs", e)
                    for ((trackId, rating) in ratingPush) {
                        try {
                            apiClient.updateTrackRating(trackId, rating)
                            dbHelper.deletePendingTrackEdit(trackId, "rating")
                        } catch (e2: Exception) {
                            Log.e(TAG, "Failed to push rating for track $trackId; will retry next sync", e2)
                        }
                    }
                }
            }

            var tracksDeleted = 0
            val deleteOrphanedFiles = prefs.getBoolean("flutter.delete_orphaned_files", false)

            if (deleteOrphanedFiles && !syncCancelled) {
                Log.i(TAG, "Checking for orphaned files...")

                // Get all track IDs that are in any synced playlist
                val allSyncedTrackIds = mutableSetOf<Int>()
                for (playlistId in playlistIds) {
                    val trackIds = dbHelper.getTracksForPlaylist(playlistId)
                    allSyncedTrackIds.addAll(trackIds.map { it.id })
                }

                // Get all tracks in the database
                val allLocalTracks = dbHelper.getAllTracks()

                // Find orphans: tracks in DB but not in any synced playlist
                val orphanedTracks = allLocalTracks.filter { it.id !in allSyncedTrackIds }

                Log.i(TAG, "Found ${orphanedTracks.size} orphaned tracks")

                // Batch delete orphaned files
                val orphanedPaths = orphanedTracks.map { it.localPath }
                val deleteResult = fileOps.deleteFiles(
                    filePaths = orphanedPaths,
                    onProgress = { deleted, total ->
                        // Update progress during deletion
                        runBlocking {
                            SyncProgressBroadcaster.updateProgress(
                                applicationContext, worker,
                                "Deleting orphaned files",
                                playlistIds.size, playlistIds.size,
                                deleted, total,
                                "Deleted $deleted of $total files",
                                deleted.toDouble() / total
                            )
                        }
                    },
                    isCancelled = { isStopped }
                )

                // Remove successfully deleted tracks from database
                val successfullyDeletedPaths = orphanedPaths.toSet() - deleteResult.failedPaths.toSet()
                for (track in orphanedTracks) {
                    if (successfullyDeletedPaths.contains(track.localPath)) {
                        dbHelper.deleteTrack(track.id)
                        tracksDeleted++
                    }
                }

                if (deleteResult.failedPaths.isNotEmpty()) {
                    Log.w(TAG, "Failed to delete ${deleteResult.failedPaths.size} orphaned files")
                    deleteResult.failedPaths.take(10).forEach { path ->
                        Log.w(TAG, "  Failed: $path")
                    }
                    if (deleteResult.failedPaths.size > 10) {
                        Log.w(TAG, "  ... and ${deleteResult.failedPaths.size - 10} more")
                    }
                }

                Log.i(TAG, "Deleted $tracksDeleted orphaned tracks")
            }

            val duration = System.currentTimeMillis() - startTime

            // syncCancelled can be set either by a genuine user cancellation or
            // by WorkManager stopping us mid-run because a constraint (charging,
            // Wi-Fi, ...) is no longer met - it retries automatically once the
            // condition returns, so that case must not be logged as a
            // cancellation (see handleInterruption() for the full rationale).
            val stoppedBySystem = syncCancelled && isStopped &&
                stopReason != WorkInfo.STOP_REASON_CANCELLED_BY_APP

            if (stoppedBySystem) {
                Log.w(
                    TAG,
                    "Sync interrupted by system mid-run (stopReason=$stopReason), " +
                        "WorkManager will retry automatically once conditions are met"
                )
                SyncProgressBroadcaster.dismissNotification(applicationContext)
                SyncProgressBroadcaster.broadcastSyncComplete(
                    "interrupted",
                    "Sync paused - will resume automatically once charging/Wi-Fi conditions are met"
                )
                Result.failure()
            } else {
                // Derive the run-level status from the per-playlist outcomes.
                // Per-playlist errors are already persisted in
                // sync_history_playlists.error_message; without this, a run in
                // which every playlist failed (e.g. server unreachable - the
                // per-iteration try/catch swallows each call) would be
                // recorded as a plain "success".
                val failedPlaylists =
                    playlistDetails.count { it["error_message"] != null }
                val status = computeSyncStatus(
                    playlistIds.size, failedPlaylists, syncCancelled
                )
                val statusMessage = when (status) {
                    "failed" -> "All ${playlistIds.size} playlists failed to sync"
                    "partial" ->
                        "$failedPlaylists of ${playlistIds.size} playlists failed to sync"
                    else -> null
                }

                // Log sync history
                val syncId = dbHelper.insertSyncHistory(
                    DatabaseHelper.SyncHistoryRecord(
                        timestamp = System.currentTimeMillis(),
                        status = status,
                        playlistsSynced = playlistIds.size,
                        tracksDownloaded = tracksDownloaded,
                        tracksDeleted = tracksDeleted,
                        playsSynced = if (eventTrackingEnabled) eventSyncResult.playsSynced else null,
                        skipsSynced = if (eventTrackingEnabled) eventSyncResult.skipsSynced else null,
                        errorMessage = if (syncCancelled) cancellationReason else statusMessage,
                        durationMs = duration,
                        triggerType = triggerType
                    )
                )
                historyWritten = true

                // Insert playlist details
                for (detail in playlistDetails) {
                    dbHelper.insertSyncHistoryPlaylist(
                        DatabaseHelper.SyncHistoryPlaylist(
                            syncId = syncId.toInt(),
                            playlistId = detail["playlist_id"] as Int,
                            playlistName = detail["playlist_name"] as String,
                            tracksInPlaylist = detail["tracks_in_playlist"] as Int,
                            errorMessage = detail["error_message"] as String?
                        )
                    )
                }

                Log.i(TAG, "Background sync completed: $tracksDownloaded tracks downloaded in ${duration}ms (status=$status)")
                if (syncCancelled) {
                    SyncProgressBroadcaster.dismissNotification(applicationContext)
                    SyncProgressBroadcaster.broadcastSyncComplete(
                        "cancelled",
                        cancellationReason ?: "Sync cancelled by user"
                    )
                } else if (status == "success") {
                    SyncProgressBroadcaster.dismissNotification(applicationContext)
                    SyncProgressBroadcaster.broadcastSyncComplete("success")
                } else {
                    // Surface a run-level failure (all playlists failed) or a
                    // partial one (some playlists failed) to the UI so it does
                    // not look identical to a clean success.
                    SyncProgressBroadcaster.dismissNotification(applicationContext)
                    SyncProgressBroadcaster.broadcastSyncComplete(status, statusMessage)
                }

                // The run itself completed (history written, notification
                // dismissed); the outcome lives in the status column above,
                // not in the WorkManager result. The next scheduled run is
                // re-queued by doWork's finally.
                Result.success()
            }
            } catch (e: CancellationException) {
                handleInterruption(startTime, triggerType, e, eventTrackingEnabled, eventSyncResult)

            } catch (e: Exception) {
                val duration = System.currentTimeMillis() - startTime
                Log.e(TAG, "Background sync failed with exception", e)

                val errorMessage = when (e) {
                    is SyncException -> e.message ?: "Sync error"
                    is StorageFullException -> e.message ?: "Storage full"
                    is IOException -> "Network or I/O error: ${e.message}"
                    else -> "Unexpected error: ${e.message ?: e.javaClass.simpleName}"
                }

                if (!historyWritten) {
                    try {
                        val dbHelper = DatabaseHelper(applicationContext)
                        dbHelper.insertSyncHistory(
                            DatabaseHelper.SyncHistoryRecord(
                                timestamp = System.currentTimeMillis(),
                                status = "failed",
                                playlistsSynced = 0,
                                tracksDownloaded = 0,
                                tracksDeleted = 0,
                                playsSynced = if (eventTrackingEnabled) eventSyncResult.playsSynced else null,
                                skipsSynced = if (eventTrackingEnabled) eventSyncResult.skipsSynced else null,
                                errorMessage = errorMessage,
                                durationMs = duration,
                                triggerType = triggerType
                            )
                        )
                        historyWritten = true
                    } catch (dbError: Exception) {
                        Log.e(TAG, "Failed to log sync failure to database", dbError)
                    }
                }

                SyncProgressBroadcaster.dismissNotification(applicationContext)
                SyncProgressBroadcaster.broadcastSyncComplete("failed", errorMessage)

                // A failed run must not kill the chain (Result.failure() is
                // terminal). The re-arm happens in doWork's finally, like
                // every other exit. Result.retry() was deliberately not used:
                // it re-runs the same work and only re-arms the recurring
                // chain if a retry eventually succeeds - a failure that
                // outlasts the retries would leave the schedule dead anyway.
                Result.failure()
            }
        }
    }

    /**
     * Resolves and caches album art for every track with
     * artwork_source IS NULL, writing the cache path back through a narrow
     * UPDATE (the download-path upsert preserves omitted columns, so
     * artwork_path is never blanked by a later re-download).
     *
     * Returns true when the worker was stopped mid-pass; the caller
     * records the run as cancelled, exactly like the download loop.
     */
    private suspend fun resolveArtwork(
        apiClient: OwnToneApiClient,
        fileOps: FileOperations,
        dbHelper: DatabaseHelper,
        totalPlaylists: Int,
        tracksProcessed: Int,
        totalTracks: Int
    ): Boolean {
        val tracks = try {
            dbHelper.getTracksNeedingArtwork()
        } catch (e: Exception) {
            Log.e(TAG, "Failed to query tracks needing artwork", e)
            return false
        }
        if (tracks.isEmpty()) return false

        Log.i(TAG, "Resolving artwork for ${tracks.size} track(s)")
        try {
            SyncProgressBroadcaster.updateProgress(
                applicationContext, this@BackgroundSyncWorker, "Resolving artwork",
                totalPlaylists, totalPlaylists, tracksProcessed, totalTracks,
                "${tracks.size} tracks without cached artwork", null
            )
        } catch (e: Exception) {
            Log.d(TAG, "Ignoring artwork progress update error: ${e.message}")
        }

        var fromEmbedded = 0
        var fromServer = 0
        var absent = 0
        var failed = 0

        for ((index, track) in tracks.withIndex()) {
            if (isStopped) {
                Log.i(TAG, "Sync cancelled during artwork resolution")
                return true
            }
            try {
                // 1. EMBEDDED in the audio file, always tried first.
                var bytes: ByteArray? = null
                var source: String? = null
                var embeddedAttempted = false
                val uriString = track.contentUri
                if (uriString != null && uriString.startsWith("content://")) {
                    try {
                        embeddedAttempted = true
                        fileOps.extractEmbeddedPicture(Uri.parse(uriString))?.let {
                            bytes = it
                            source = "embedded"
                        }
                    } catch (e: Exception) {
                        // Read error, not "no art": fall through to the
                        // server, and if it also comes up empty the track
                        // stays NULL (the embedded side was never checked).
                        Log.w(TAG, "Embedded artwork read failed for track ${track.id}; trying server", e)
                    }
                }

                // 2. SERVER fallback (baseUrl + relative artwork_url).
                if (bytes == null) {
                    val serverBytes = apiClient.fetchTrackArtwork(track.artworkUrl)
                        ?.takeIf { it.isNotEmpty() }
                    if (serverBytes != null) {
                        bytes = serverBytes
                        source = "server"
                    }
                }

                when {
                    bytes != null && source != null -> {
                        val path = fileOps.storeArtworkFile(bytes!!)
                        if (path != null) {
                            dbHelper.updateTrackArtwork(track.id, path, source)
                            if (source == "embedded") fromEmbedded++ else fromServer++
                            Log.d(TAG, "Artwork for track ${track.id} from $source: $path")
                        } else {
                            failed++
                            Log.w(TAG, "Artwork store failed for track ${track.id}; will retry next sync")
                        }
                    }
                    // 3. Nothing. 'none' is only written when the embedded
                    // side was actually checked (both sources confirmed
                    // absent). If there was no content_uri to read the
                    // file from, the file may still carry embedded art we
                    // could not see — keep it NULL and retry.
                    embeddedAttempted -> {
                        dbHelper.updateTrackArtwork(track.id, null, "none")
                        absent++
                    }
                }
            } catch (e: Exception) {
                failed++
                Log.w(TAG, "Artwork resolution failed for track ${track.id}; will retry next sync", e)
            }
            if (index % 50 == 49) {
                Log.d(TAG, "Artwork progress: ${index + 1}/${tracks.size}")
            }
        }

        Log.i(TAG, "Artwork resolution complete: $fromEmbedded embedded, $fromServer server, $absent absent, $failed failed (will retry)")
        return false
    }

    private fun generatePlaylistFile(
        playlist: OwnToneApiClient.Playlist,
        tracks: List<OwnToneApiClient.Track>,
        dbHelper: DatabaseHelper,
        fileOps: FileOperations
    ) {
        try {
            val buffer = StringBuilder()
            buffer.append("#EXTM3U\n")
            buffer.append("#PLAYLIST:${playlist.name}\n")
            buffer.append("#EXTENC:UTF-8\n")

            for (track in tracks) {
                val localTrack = dbHelper.getTrackById(track.id)
                if (localTrack != null) {
                    val duration = track.lengthMs / 1000
                    buffer.append("#EXTINF:$duration,${track.artist} - ${track.title}\n")

                    // Make path relative to playlists folder
                    val relativePath = "../${localTrack.localPath}"
                    buffer.append("$relativePath\n")
                }
            }

            val sanitizedName = fileOps.sanitizeFilename(playlist.name)
            val playlistPath = "playlists/$sanitizedName.m3u"

            val content = buffer.toString()
            fileOps.writeFile(playlistPath, content.toByteArray(Charsets.UTF_8))

            Log.i(TAG, "Generated playlist file: $playlistPath")
        } catch (e: Exception) {
            Log.e(TAG, "Error generating playlist file", e)
        }
    }

    private fun scheduleNextSync() {
        val prefs = applicationContext.getSharedPreferences(
            "FlutterSharedPreferences",
            Context.MODE_PRIVATE
        )
        val syncScheduleJson = prefs.getString("flutter.sync_schedule", null) ?: return

        try {
            val moshi = Moshi.Builder().build()
            val adapter = moshi.adapter(SyncSchedule::class.java)
            val schedule = adapter.fromJson(syncScheduleJson) ?: return

            if (!schedule.enabled) return

            // Calculate delay until next scheduled time (tomorrow)
            val now = java.util.Calendar.getInstance()
            val scheduledTime = java.util.Calendar.getInstance().apply {
                set(java.util.Calendar.HOUR_OF_DAY, schedule.hour)
                set(java.util.Calendar.MINUTE, schedule.minute)
                set(java.util.Calendar.SECOND, 0)
                set(java.util.Calendar.MILLISECOND, 0)
                add(java.util.Calendar.DAY_OF_MONTH, 1) // Tomorrow
            }

            val delayMillis = scheduledTime.timeInMillis - now.timeInMillis

            // Charging is intentionally NOT a WorkManager constraint here - see
            // the comment at the top of doWork() for why. It's re-checked
            // (once) when the worker actually starts instead. The network
            // constraint stays, since falling back to cellular mid-download
            // would actually violate what "Only on Wi-Fi" promises.
            val constraints = androidx.work.Constraints.Builder()
                .setRequiredNetworkType(
                    if (schedule.requiresWifi) androidx.work.NetworkType.UNMETERED
                    else androidx.work.NetworkType.CONNECTED
                )
                .build()

            val syncWorkRequest = androidx.work.OneTimeWorkRequestBuilder<BackgroundSyncWorker>()
                .setInitialDelay(delayMillis, java.util.concurrent.TimeUnit.MILLISECONDS)
                .setConstraints(constraints)
                .addTag("sync-task")
                .build()

            WorkManager.getInstance(applicationContext)
                .enqueueUniqueWork(
                    "sync-task",
                    androidx.work.ExistingWorkPolicy.REPLACE,
                    syncWorkRequest
                )

            Log.d(TAG, "Next sync scheduled for ${scheduledTime.time}")

            // Save expected sync time for missed sync detection
            prefs.edit().putString("flutter.expected_next_sync", scheduledTime.timeInMillis.toString()).apply()

        } catch (e: Exception) {
            Log.e(TAG, "Error scheduling next sync", e)
        }
    }

    private suspend fun syncEvents(
        context: Context,
        worker: CoroutineWorker,
        apiClient: OwnToneApiClient,
        dbHelper: DatabaseHelper
    ): EventSyncResult {
        val unsyncedEvents = dbHelper.getUnsyncedEvents()

        if (unsyncedEvents.isEmpty()) {
            Log.d(TAG, "No events to sync")
            return EventSyncResult(0, 0, 0)
        }

        Log.i(TAG, "Syncing ${unsyncedEvents.size} events")

        // Group events by track_id
        val eventsByTrack = unsyncedEvents.groupBy { it.trackId }

        // Resolve the progress line's title once for the whole batch. A
        // lookup failure must not fail the event upload - fall back to the
        // bare track id for anything that cannot be resolved, which also
        // covers tracks whose local row is gone but whose events are still
        // pending (invariant 27: the server library is in external flux).
        val trackTitles = try {
            dbHelper.getTracksByIds(eventsByTrack.keys.toList())
                .mapValues { it.value.title }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to look up track titles for progress: ${e.message}")
            emptyMap()
        }

        var totalEventsSynced = 0
        var totalPlaysSynced = 0
        var totalSkipsSynced = 0
        var eventsDeleted = 0
        var trackIndex = 0

        for ((trackId, events) in eventsByTrack) {
            trackIndex++

            // Update progress
            SyncProgressBroadcaster.updateProgress(
                context, worker,
                "Syncing playback events",
                0, 1,
                trackIndex, eventsByTrack.size,
                trackTitles[trackId] ?: "Track $trackId",
                trackIndex.toDouble() / eventsByTrack.size
            )

            try {
                // Accumulate counts and find most recent timestamps
                var playCount = 0
                var skipCount = 0
                var mostRecentTimePlayed: Long? = null
                var mostRecentTimeSkipped: Long? = null

                for (event in events) {
                    when (event.eventType) {
                        "play" -> {
                            playCount++
                            if (mostRecentTimePlayed == null || event.timestamp > mostRecentTimePlayed) {
                                mostRecentTimePlayed = event.timestamp
                            }
                        }
                        "skip" -> {
                            skipCount++
                            if (mostRecentTimeSkipped == null || event.timestamp > mostRecentTimeSkipped) {
                                mostRecentTimeSkipped = event.timestamp
                            }
                        }
                    }
                }

                Log.d(TAG, "Syncing track $trackId: +$playCount plays, +$skipCount skips")

                // Update track stats on server
                apiClient.updateTrackStats(
                    trackId,
                    additionalPlayCount = playCount,
                    additionalSkipCount = skipCount,
                    mostRecentTimePlayed = mostRecentTimePlayed,
                    mostRecentTimeSkipped = mostRecentTimeSkipped
                )

                // Success - delete these events
                val eventIds = events.map { it.id }
                dbHelper.deleteEvents(eventIds)
                totalEventsSynced += events.size
                totalPlaysSynced += playCount
                totalSkipsSynced += skipCount

                Log.i(TAG, "Successfully synced ${events.size} events for track $trackId")

            } catch (e: Exception) {
                Log.e(TAG, "Failed to sync events for track $trackId", e)

                // Increment retry count for all events in this batch
                for (event in events) {
                    val newRetryCount = event.retryCount + 1

                    if (newRetryCount >= 5) {
                        // Max retries reached - delete the event
                        dbHelper.deleteEvent(event.id)
                        eventsDeleted++
                        Log.w(TAG, "Deleted event ${event.id} after $newRetryCount retries")
                    } else {
                        // Increment retry count
                        dbHelper.incrementRetryCount(event.id)
                    }
                }
            }
        }

        if (eventsDeleted > 0) {
            Log.i(TAG, "Deleted $eventsDeleted events after max retries")
        }

        Log.i(TAG, "Event sync completed: $totalEventsSynced events synced, $eventsDeleted events deleted")
        return EventSyncResult(totalEventsSynced, totalPlaysSynced, totalSkipsSynced)
    }

    @com.squareup.moshi.JsonClass(generateAdapter = true)
    data class SyncSchedule(
        val enabled: Boolean,
        val hour: Int,
        val minute: Int,
        val requiresCharging: Boolean,
        val requiresWifi: Boolean
    )

    data class EventSyncResult(
        val eventsSynced: Int,
        val playsSynced: Int,
        val skipsSynced: Int
    )
}

/**
 * Decides the sync_history `status` for a run that completed the playlist
 * loop. Pure on purpose - the first unit-test target when test
 * infrastructure exists.
 *
 *   cancelled run                -> "cancelled"
 *   every playlist failed        -> "failed"
 *   some playlists failed        -> "partial"
 *   no playlist failures         -> "success"
 */
fun computeSyncStatus(
    totalPlaylists: Int,
    failedPlaylists: Int,
    cancelled: Boolean
): String {
    if (cancelled) return "cancelled"
    if (totalPlaylists > 0 && failedPlaylists >= totalPlaylists) return "failed"
    if (failedPlaylists > 0) return "partial"
    return "success"
}

class SyncException(message: String, cause: Throwable? = null) : Exception(message, cause)