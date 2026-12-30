package com.cliphoop.app.media

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.webkit.WebView
import androidx.activity.result.ActivityResult
import androidx.appcompat.app.AppCompatActivity
import app.tauri.annotation.ActivityCallback
import app.tauri.annotation.Command
import app.tauri.annotation.InvokeArg
import app.tauri.annotation.TauriPlugin
import app.tauri.plugin.Invoke
import app.tauri.plugin.JSArray
import app.tauri.plugin.JSObject
import app.tauri.plugin.Plugin
import java.io.File
import java.util.concurrent.Executors

@InvokeArg
internal class PickVideosArgs {
    var allowMultiple: Boolean = true
    var usePhotoPicker: Boolean = false
}

@InvokeArg
internal class ProbeUriArgs {
    lateinit var uri: String
}

@InvokeArg
internal class SaveGalleryArgs {
    lateinit var sourcePath: String
    lateinit var displayName: String
}

@InvokeArg
internal class PlayerPrepareArgs {
    var uris: List<String> = emptyList()
    var startIndex: Int = 0
    var rotate180: Boolean = false
    var playbackRate: Float = 1.0f
}

@InvokeArg
internal class PlayerControlArgs {
    lateinit var action: String
    var seekMs: Long? = null
    var clipIndex: Int? = null
    var playbackRate: Float? = null
    var rotate180: Boolean? = null
}

@InvokeArg
internal class ExportSegmentArg {
    lateinit var uri: String
    var startMs: Long = 0L
    var endMs: Long = 0L
    var rimAnchorX: Double = 0.5
    var rotate180: Boolean = false
}

@InvokeArg
internal class ExportVideoArgs {
    lateinit var jobId: String
    lateinit var sessionId: String
    var segments: List<ExportSegmentArg> = emptyList()
    var outputFileName: String = "cliphoop_highlight.mp4"
    var vertical9x16: Boolean = false
    var saveToGallery: Boolean = true
}

@InvokeArg
internal class CancelExportArgs {
    lateinit var jobId: String
}

@InvokeArg
internal class AnalysisServiceStartArgs {
    var title: String = "ClipHoop Analysis"
    var progressPct: Int = 0
}

@InvokeArg
internal class AnalysisServiceUpdateArgs {
    var title: String = "ClipHoop Analysis"
    var progressPct: Int = 0
    var goals: Int = 0
    var fps: Double = 0.0
}

@InvokeArg
internal class Extract720pArgs {
    lateinit var uri: String
    var intervalMs: Long = 200L
    var maxFrames: Int = 16
    var rotate180: Boolean = false
}

/**
 * Tauri v2 Android Mobile Plugin bridging SAF/MediaStore, Media3 ExoPlayer & Transformer,
 * Foreground Analysis Service (with thermal + trimMemory guardrails), and MediaCodec 720p RGB extraction.
 */
@TauriPlugin
class ClipHoopMediaPlugin(private val activity: Activity) : Plugin(activity) {
    private val mediaStoreHelper = AndroidMediaStoreHelper(activity.applicationContext)
    private val videoPipeline = AndroidVideoPipeline(activity.applicationContext, mediaStoreHelper)
    private val frameExtractor = AndroidFrameExtractor(mediaStoreHelper)
    private val workerExecutor = Executors.newSingleThreadExecutor()

    override fun load(webView: WebView) {
        super.load(webView)
        ClipHoopAnalysisService.clearListeners()
        ClipHoopAnalysisService.addThermalListener { code, level ->
            val payload = JSObject().apply {
                put("thermalStatusCode", code)
                put("thermalLevel", level)
            }
            trigger("android-thermal-status", payload)
        }
        ClipHoopAnalysisService.addTrimMemoryListener { level ->
            val payload = JSObject().apply {
                put("level", level)
                put("action", "evict_onnx_and_thumbnail_caches")
            }
            trigger("android-memory-trim", payload)
        }
        ClipHoopAnalysisService.addCancelListener {
            val payload = JSObject().apply {
                put("cancelledByNotification", true)
            }
            trigger("android-analysis-cancelled", payload)
        }
    }

    override fun onDestroy(activity: AppCompatActivity) {
        videoPipeline.release()
        workerExecutor.shutdownNow()
        super.onDestroy(activity)
    }

    @Command
    fun pickVideos(invoke: Invoke) {
        val args = runCatching { invoke.parseArgs(PickVideosArgs::class.java) }
            .getOrElse { PickVideosArgs() }
        val intent = if (args.usePhotoPicker) {
            mediaStoreHelper.createPickVisualMediaIntent(args.allowMultiple)
        } else {
            mediaStoreHelper.createOpenDocumentIntent(args.allowMultiple)
        }
        startActivityForResult(invoke, intent, "onVideosPicked")
    }

    @ActivityCallback
    fun onVideosPicked(invoke: Invoke, result: ActivityResult) {
        if (result.resultCode != Activity.RESULT_OK) {
            val empty = JSObject().apply { put("videos", JSArray()) }
            invoke.resolve(empty)
            return
        }

        val data: Intent? = result.data
        val uris = mutableListOf<Uri>()
        val clipData = data?.clipData
        if (clipData != null) {
            for (i in 0 until clipData.itemCount) {
                clipData.getItemAt(i)?.uri?.let { uris.add(it) }
            }
        } else {
            data?.data?.let { uris.add(it) }
        }

        val flags = data?.flags ?: 0
        workerExecutor.execute {
            try {
                val arr = JSArray()
                for (uri in uris) {
                    mediaStoreHelper.takePersistableReadPermission(uri, flags)
                    val meta = mediaStoreHelper.probeVideoUri(uri.toString())
                    arr.put(meta.toJsObject())
                }
                val resp = JSObject().apply { put("videos", arr) }
                invoke.resolve(resp)
            } catch (err: Throwable) {
                invoke.reject(err.message ?: "Failed to probe picked SAF videos")
            }
        }
    }

    @Command
    fun probeContentUri(invoke: Invoke) {
        val args = invoke.parseArgs(ProbeUriArgs::class.java)
        workerExecutor.execute {
            try {
                val meta = mediaStoreHelper.probeVideoUri(args.uri)
                invoke.resolve(meta.toJsObject())
            } catch (err: Throwable) {
                invoke.reject(err.message ?: "Failed to probe content URI")
            }
        }
    }

    @Command
    fun saveVideoToGallery(invoke: Invoke) {
        val args = invoke.parseArgs(SaveGalleryArgs::class.java)
        workerExecutor.execute {
            try {
                val savedUri = mediaStoreHelper.saveVideoToGallery(
                    sourceFile = File(args.sourcePath),
                    displayName = args.displayName,
                )
                val obj = JSObject().apply {
                    put("ok", true)
                    put("galleryUri", savedUri)
                }
                invoke.resolve(obj)
            } catch (err: Throwable) {
                invoke.reject(err.message ?: "Failed to save video to MediaStore gallery")
            }
        }
    }

    @Command
    fun playerPrepare(invoke: Invoke) {
        val args = invoke.parseArgs(PlayerPrepareArgs::class.java)
        try {
            val state = videoPipeline.preparePlaylist(
                uris = args.uris,
                startIndex = args.startIndex,
                rotate180 = args.rotate180,
                playbackRate = args.playbackRate,
            )
            invoke.resolve(playerStateToJs(state))
        } catch (err: Throwable) {
            invoke.reject(err.message ?: "Failed to prepare ExoPlayer playlist")
        }
    }

    @Command
    fun playerControl(invoke: Invoke) {
        val args = invoke.parseArgs(PlayerControlArgs::class.java)
        try {
            val state = videoPipeline.controlPlayer(
                action = args.action,
                seekMs = args.seekMs,
                clipIndex = args.clipIndex,
                playbackRate = args.playbackRate,
                rotate180 = args.rotate180,
            )
            invoke.resolve(playerStateToJs(state))
        } catch (err: Throwable) {
            invoke.reject(err.message ?: "Failed to control ExoPlayer")
        }
    }

    @Command
    fun exportVideo(invoke: Invoke) {
        val args = invoke.parseArgs(ExportVideoArgs::class.java)
        try {
            val request = AndroidExportRequest(
                jobId = args.jobId,
                sessionId = args.sessionId,
                segments = args.segments.map {
                    AndroidExportSegment(
                        uri = it.uri,
                        startMs = it.startMs,
                        endMs = it.endMs,
                        rimAnchorX = it.rimAnchorX,
                        rotate180 = it.rotate180,
                    )
                },
                outputFileName = args.outputFileName,
                vertical9x16 = args.vertical9x16,
                saveToGallery = args.saveToGallery,
            )
            val outputPath = videoPipeline.startExport(request) { progress ->
                val evt = JSObject().apply {
                    put("jobId", progress.jobId)
                    put("sessionId", progress.sessionId)
                    put("progressPct", progress.progressPct)
                    put("done", progress.done)
                    put("cancelled", progress.cancelled)
                    put("outputPath", progress.outputPath)
                    put("galleryUri", progress.galleryUri)
                    put("error", progress.error)
                }
                trigger("android-export-progress", evt)
            }
            val resp = JSObject().apply {
                put("jobId", args.jobId)
                put("outputPath", outputPath)
                put("started", true)
            }
            invoke.resolve(resp)
        } catch (err: Throwable) {
            invoke.reject(err.message ?: "Failed to start Media3 Transformer export")
        }
    }

    @Command
    fun cancelExport(invoke: Invoke) {
        val args = invoke.parseArgs(CancelExportArgs::class.java)
        val cancelled = videoPipeline.cancelExport(args.jobId)
        invoke.resolve(JSObject().apply { put("cancelled", cancelled) })
    }

    @Command
    fun startAnalysisService(invoke: Invoke) {
        val args = runCatching { invoke.parseArgs(AnalysisServiceStartArgs::class.java) }
            .getOrElse { AnalysisServiceStartArgs() }
        ClipHoopAnalysisService.start(activity.applicationContext, args.title, args.progressPct)
        invoke.resolve(guardSnapshotToJs(ClipHoopAnalysisService.snapshot()))
    }

    @Command
    fun updateAnalysisService(invoke: Invoke) {
        val args = invoke.parseArgs(AnalysisServiceUpdateArgs::class.java)
        ClipHoopAnalysisService.update(
            activity.applicationContext,
            args.title,
            args.progressPct,
            args.goals,
            args.fps,
        )
        invoke.resolve(guardSnapshotToJs(ClipHoopAnalysisService.snapshot()))
    }

    @Command
    fun stopAnalysisService(invoke: Invoke) {
        ClipHoopAnalysisService.stop(activity.applicationContext)
        invoke.resolve(guardSnapshotToJs(ClipHoopAnalysisService.snapshot()))
    }

    @Command
    fun extract720pFrames(invoke: Invoke) {
        val args = invoke.parseArgs(Extract720pArgs::class.java)
        workerExecutor.execute {
            try {
                val timestamps = JSArray()
                val summary = frameExtractor.extractRgb720pFrames(
                    uriString = args.uri,
                    intervalMs = args.intervalMs,
                    maxFrames = args.maxFrames,
                    rotate180 = args.rotate180,
                ) { frame ->
                    timestamps.put(frame.timestampUs / 1_000_000.0)
                    true
                }
                val resp = JSObject().apply {
                    put("extractedCount", summary.extractedCount)
                    put("width", summary.width)
                    put("height", summary.height)
                    put("usedHardwareCodec", summary.usedHardwareCodec)
                    put("cancelled", summary.cancelled)
                    put("timestampsSec", timestamps)
                }
                invoke.resolve(resp)
            } catch (err: Throwable) {
                invoke.reject(err.message ?: "Failed to extract 720p RGB frames via MediaCodec")
            }
        }
    }

    @Command
    fun getDeviceGuardStatus(invoke: Invoke) {
        invoke.resolve(guardSnapshotToJs(ClipHoopAnalysisService.snapshot()))
    }

    private fun playerStateToJs(state: AndroidPlayerState): JSObject {
        return JSObject().apply {
            put("ready", state.ready)
            put("playing", state.playing)
            put("currentIndex", state.currentIndex)
            put("clipCount", state.clipCount)
            put("positionMs", state.positionMs)
            put("durationMs", state.durationMs)
            put("playbackRate", state.playbackRate)
            put("rotate180", state.rotate180)
        }
    }

    private fun guardSnapshotToJs(snap: DeviceGuardSnapshot): JSObject {
        return JSObject().apply {
            put("serviceRunning", snap.serviceRunning)
            put("thermalStatusCode", snap.thermalStatusCode)
            put("thermalLevel", snap.thermalLevel)
            put("lastTrimMemoryLevel", snap.lastTrimMemoryLevel)
            put("cacheReleaseCount", snap.cacheReleaseCount)
        }
    }
}
