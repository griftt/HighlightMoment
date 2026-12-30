package com.cliphoop.app.media

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Crop
import androidx.media3.effect.Presentation
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicBoolean

data class AndroidExportSegment(
    val uri: String,
    val startMs: Long,
    val endMs: Long,
    val rimAnchorX: Double = 0.5,
    val rotate180: Boolean = false,
)

data class AndroidExportRequest(
    val jobId: String,
    val sessionId: String,
    val segments: List<AndroidExportSegment>,
    val outputFileName: String,
    val vertical9x16: Boolean,
    val saveToGallery: Boolean = true,
)

data class AndroidExportProgress(
    val jobId: String,
    val sessionId: String,
    val progressPct: Int,
    val done: Boolean,
    val cancelled: Boolean,
    val outputPath: String,
    val galleryUri: String? = null,
    val error: String? = null,
)

data class AndroidPlayerState(
    val ready: Boolean,
    val playing: Boolean,
    val currentIndex: Int,
    val clipCount: Int,
    val positionMs: Long,
    val durationMs: Long,
    val playbackRate: Float,
    val rotate180: Boolean,
)

/**
 * Hardware Media3 ExoPlayer (swipe preloading / speed / seek / 180° state) +
 * Media3 Transformer (hardware trim / concat / 180° / 9:16 rim-anchor crop export with progress & cancel).
 */
@OptIn(UnstableApi::class)
class AndroidVideoPipeline(
    private val context: Context,
    private val mediaStoreHelper: AndroidMediaStoreHelper,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var exoPlayer: ExoPlayer? = null
    private var currentRotate180: Boolean = false
    private var currentRate: Float = 1.0f

    private class ActiveExport(
        val transformer: Transformer,
        val outputFile: File,
        val cancelled: AtomicBoolean = AtomicBoolean(false),
        var progressRunnable: Runnable? = null,
    )

    private val activeExports = ConcurrentHashMap<String, ActiveExport>()

    private fun <T> runOnMainSync(block: () -> T): T {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            return block()
        }
        val latch = CountDownLatch(1)
        var result: Result<T>? = null
        mainHandler.post {
            result = runCatching(block)
            latch.countDown()
        }
        latch.await()
        return result!!.getOrThrow()
    }

    private fun ensurePlayerOnMain(): ExoPlayer {
        val existing = exoPlayer
        if (existing != null) return existing

        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                1500,  // minBufferMs for instant swipe start
                8000,  // maxBufferMs to preload next highlight smoothly
                500,   // bufferForPlaybackMs
                1000,  // bufferForPlaybackAfterRebufferMs
            )
            .build()

        return ExoPlayer.Builder(context)
            .setLoadControl(loadControl)
            .build()
            .apply {
                repeatMode = Player.REPEAT_MODE_ONE
                playWhenReady = true
            }
            .also { exoPlayer = it }
    }

    /**
     * Loads a session's clip queue into ExoPlayer for hardware preloading and instant swipe switching.
     */
    fun preparePlaylist(
        uris: List<String>,
        startIndex: Int = 0,
        rotate180: Boolean = false,
        playbackRate: Float = 1.0f,
    ): AndroidPlayerState = runOnMainSync {
        val player = ensurePlayerOnMain()
        currentRotate180 = rotate180
        currentRate = playbackRate.coerceIn(0.25f, 4.0f)

        val items = uris.map { MediaItem.fromUri(Uri.parse(it)) }
        player.setMediaItems(items, startIndex.coerceIn(0, (items.size - 1).coerceAtLeast(0)), 0L)
        player.playbackParameters = PlaybackParameters(currentRate)
        player.prepare()
        snapshotPlayerOnMain(player)
    }

    fun controlPlayer(
        action: String,
        seekMs: Long? = null,
        clipIndex: Int? = null,
        playbackRate: Float? = null,
        rotate180: Boolean? = null,
    ): AndroidPlayerState = runOnMainSync {
        val player = ensurePlayerOnMain()
        if (rotate180 != null) {
            currentRotate180 = rotate180
        }
        if (playbackRate != null) {
            currentRate = playbackRate.coerceIn(0.25f, 4.0f)
            player.playbackParameters = PlaybackParameters(currentRate)
        }

        when (action) {
            "play" -> player.play()
            "pause" -> player.pause()
            "seek" -> {
                if (seekMs != null) {
                    player.seekTo(seekMs.coerceAtLeast(0L))
                }
            }
            "select" -> {
                if (clipIndex != null && player.mediaItemCount > 0) {
                    player.seekTo(clipIndex.coerceIn(0, player.mediaItemCount - 1), 0L)
                }
            }
            "release" -> {
                player.release()
                exoPlayer = null
                return@runOnMainSync AndroidPlayerState(
                    ready = false,
                    playing = false,
                    currentIndex = 0,
                    clipCount = 0,
                    positionMs = 0L,
                    durationMs = 0L,
                    playbackRate = currentRate,
                    rotate180 = currentRotate180,
                )
            }
        }
        snapshotPlayerOnMain(player)
    }

    private fun snapshotPlayerOnMain(player: ExoPlayer): AndroidPlayerState {
        return AndroidPlayerState(
            ready = player.playbackState != Player.STATE_IDLE,
            playing = player.isPlaying,
            currentIndex = player.currentMediaItemIndex,
            clipCount = player.mediaItemCount,
            positionMs = player.currentPosition.coerceAtLeast(0L),
            durationMs = player.duration.coerceAtLeast(0L),
            playbackRate = currentRate,
            rotate180 = currentRotate180,
        )
    }

    /**
     * Computes Media3 NDC [-1, 1] Crop effect centered horizontally around normalized rimAnchorX (0..1)
     * for 9:16 vertical reel output, followed by strict 1080x1920 Presentation scaling.
     */
    private fun buildVideoEffects(
        segment: AndroidExportSegment,
        vertical9x16: Boolean,
        srcWidth: Int,
        srcHeight: Int,
    ): List<Effect> {
        val effects = mutableListOf<Effect>()
        if (segment.rotate180) {
            effects.add(
                ScaleAndRotateTransformation.Builder()
                    .setRotationDegrees(180f)
                    .build()
            )
        }
        if (vertical9x16) {
            val w = srcWidth.coerceAtLeast(16).toFloat()
            val h = srcHeight.coerceAtLeast(16).toFloat()
            val targetAspect = 9f / 16f
            val srcAspect = w / h

            if (srcAspect > targetAspect) {
                val cropWidthFrac = (targetAspect / srcAspect).coerceIn(0.1f, 1.0f)
                val halfSpanNdc = cropWidthFrac // In [-1, 1] width is 2.0, so half-span = frac
                val anchor = segment.rimAnchorX.toFloat().coerceIn(0f, 1f)
                val centerNdc = (anchor * 2f - 1f).coerceIn(
                    -1f + halfSpanNdc,
                    1f - halfSpanNdc
                )
                effects.add(
                    Crop(
                        (centerNdc - halfSpanNdc).coerceIn(-1f, 1f),
                        (centerNdc + halfSpanNdc).coerceIn(-1f, 1f),
                        -1f,
                        1f,
                    )
                )
            }
            effects.add(
                Presentation.createForWidthAndHeight(
                    1080,
                    1920,
                    Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
                )
            )
        }
        return effects
    }

    /**
     * Runs hardware-accelerated Media3 Transformer export (trim / concat / 180° / 9:16 rim-anchor crop)
     * with real-time progress callbacks and immediate cancellation support.
     */
    fun startExport(
        request: AndroidExportRequest,
        onProgress: (AndroidExportProgress) -> Unit,
    ): String {
        require(request.segments.isNotEmpty()) { "Export requires at least one segment" }

        val exportDir = File(context.cacheDir, "cliphoop_exports").apply { mkdirs() }
        val safeName = if (request.outputFileName.endsWith(".mp4", ignoreCase = true)) {
            request.outputFileName
        } else {
            "${request.outputFileName}.mp4"
        }
        val outputFile = File(exportDir, "${request.jobId}_$safeName")
        if (outputFile.exists()) {
            outputFile.delete()
        }

        val editedItems = request.segments.map { seg ->
            val meta = runCatching { mediaStoreHelper.probeVideoUri(seg.uri) }.getOrNull()
            val effW = if (meta != null && (meta.rotationDeg == 90 || meta.rotationDeg == 270)) {
                meta.height
            } else {
                meta?.width ?: 1920
            }
            val effH = if (meta != null && (meta.rotationDeg == 90 || meta.rotationDeg == 270)) {
                meta.width
            } else {
                meta?.height ?: 1080
            }

            val mediaItemBuilder = MediaItem.Builder()
                .setUri(Uri.parse(seg.uri))
            if (seg.endMs > seg.startMs) {
                mediaItemBuilder.setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(seg.startMs.coerceAtLeast(0L))
                        .setEndPositionMs(seg.endMs)
                        .build()
                )
            }

            val videoEffects = buildVideoEffects(seg, request.vertical9x16, effW, effH)
            EditedMediaItem.Builder(mediaItemBuilder.build())
                .setEffects(Effects(emptyList(), videoEffects))
                .build()
        }

        val composition = Composition.Builder(listOf(EditedMediaItemSequence(editedItems))).build()

        mainHandler.post {
            val holder = ProgressHolder()
            val listener = object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    val active = activeExports.remove(request.jobId)
                    active?.progressRunnable?.let { mainHandler.removeCallbacks(it) }
                    if (active?.cancelled?.get() == true) {
                        outputFile.delete()
                        return
                    }

                    val galleryUri = if (request.saveToGallery) {
                        runCatching {
                            mediaStoreHelper.saveVideoToGallery(outputFile, safeName)
                        }.getOrNull()
                    } else {
                        null
                    }

                    onProgress(
                        AndroidExportProgress(
                            jobId = request.jobId,
                            sessionId = request.sessionId,
                            progressPct = 100,
                            done = true,
                            cancelled = false,
                            outputPath = outputFile.absolutePath,
                            galleryUri = galleryUri,
                        )
                    )
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    val active = activeExports.remove(request.jobId)
                    active?.progressRunnable?.let { mainHandler.removeCallbacks(it) }
                    outputFile.delete()
                    onProgress(
                        AndroidExportProgress(
                            jobId = request.jobId,
                            sessionId = request.sessionId,
                            progressPct = 0,
                            done = true,
                            cancelled = active?.cancelled?.get() == true,
                            outputPath = outputFile.absolutePath,
                            error = exportException.message ?: "Media3 Transformer export failed",
                        )
                    )
                }
            }

            val transformer = Transformer.Builder(context)
                .addListener(listener)
                .build()

            val active = ActiveExport(transformer = transformer, outputFile = outputFile)
            val pollRunnable = object : Runnable {
                override fun run() {
                    if (active.cancelled.get() || !activeExports.containsKey(request.jobId)) {
                        return
                    }
                    val state = transformer.getProgress(holder)
                    if (state == Transformer.PROGRESS_STATE_AVAILABLE) {
                        onProgress(
                            AndroidExportProgress(
                                jobId = request.jobId,
                                sessionId = request.sessionId,
                                progressPct = holder.progress.coerceIn(0, 99),
                                done = false,
                                cancelled = false,
                                outputPath = outputFile.absolutePath,
                            )
                        )
                    }
                    mainHandler.postDelayed(this, 180L)
                }
            }
            active.progressRunnable = pollRunnable
            activeExports[request.jobId] = active

            transformer.start(composition, outputFile.absolutePath)
            mainHandler.postDelayed(pollRunnable, 120L)
        }

        return outputFile.absolutePath
    }

    fun cancelExport(jobId: String): Boolean {
        val active = activeExports.remove(jobId) ?: return false
        active.cancelled.set(true)
        mainHandler.post {
            active.progressRunnable?.let { mainHandler.removeCallbacks(it) }
            runCatching { active.transformer.cancel() }
            active.outputFile.delete()
        }
        return true
    }

    fun release() {
        val jobIds = activeExports.keys.toList()
        for (id in jobIds) {
            cancelExport(id)
        }
        mainHandler.post {
            exoPlayer?.release()
            exoPlayer = null
        }
    }
}
