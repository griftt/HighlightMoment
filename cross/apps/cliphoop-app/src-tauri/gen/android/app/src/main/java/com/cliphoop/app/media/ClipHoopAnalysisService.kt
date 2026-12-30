package com.cliphoop.app.media

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

data class DeviceGuardSnapshot(
    val serviceRunning: Boolean,
    val thermalStatusCode: Int,
    val thermalLevel: String,
    val lastTrimMemoryLevel: Int,
    val cacheReleaseCount: Int,
)

/**
 * Foreground keep-alive service for on-device ClipHoop basketball analysis on Android 13-15 (API 33-36+).
 * Provides:
 * - Notification progress bar + one-tap Cancel action
 * - PowerManager thermal throttling guardrail (OnThermalStatusChangedListener)
 * - ComponentCallbacks2.onTrimMemory hook to evict ONNX & thumbnail caches under memory pressure
 */
class ClipHoopAnalysisService : Service() {

    companion object {
        const val CHANNEL_ID = "cliphoop_analysis_channel"
        const val NOTIFICATION_ID = 20261
        const val ACTION_START = "com.cliphoop.app.action.ANALYSIS_START"
        const val ACTION_UPDATE = "com.cliphoop.app.action.ANALYSIS_UPDATE"
        const val ACTION_STOP = "com.cliphoop.app.action.ANALYSIS_STOP"
        const val ACTION_CANCEL_FROM_NOTIFICATION = "com.cliphoop.app.action.ANALYSIS_CANCEL"

        const val EXTRA_TITLE = "title"
        const val EXTRA_PROGRESS = "progress"
        const val EXTRA_GOALS = "goals"
        const val EXTRA_FPS = "fps"

        private val running = AtomicBoolean(false)
        private val thermalCode = AtomicInteger(0)
        private val thermalLabel = AtomicReference("normal")
        private val lastTrimLevel = AtomicInteger(0)
        private val cacheReleases = AtomicInteger(0)

        private val thermalListeners = CopyOnWriteArrayList<(Int, String) -> Unit>()
        private val trimMemoryListeners = CopyOnWriteArrayList<(Int) -> Unit>()
        private val cancelListeners = CopyOnWriteArrayList<() -> Unit>()

        fun addThermalListener(listener: (Int, String) -> Unit) {
            thermalListeners.add(listener)
        }

        fun addTrimMemoryListener(listener: (Int) -> Unit) {
            trimMemoryListeners.add(listener)
        }

        fun addCancelListener(listener: () -> Unit) {
            cancelListeners.add(listener)
        }

        fun clearListeners() {
            thermalListeners.clear()
            trimMemoryListeners.clear()
            cancelListeners.clear()
        }

        fun snapshot(): DeviceGuardSnapshot {
            return DeviceGuardSnapshot(
                serviceRunning = running.get(),
                thermalStatusCode = thermalCode.get(),
                thermalLevel = thermalLabel.get(),
                lastTrimMemoryLevel = lastTrimLevel.get(),
                cacheReleaseCount = cacheReleases.get(),
            )
        }

        fun start(context: Context, title: String, progressPct: Int = 0) {
            val intent = Intent(context, ClipHoopAnalysisService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_PROGRESS, progressPct)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun update(context: Context, title: String, progressPct: Int, goals: Int, fps: Double) {
            if (!running.get()) return
            val intent = Intent(context, ClipHoopAnalysisService::class.java).apply {
                action = ACTION_UPDATE
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_PROGRESS, progressPct)
                putExtra(EXTRA_GOALS, goals)
                putExtra(EXTRA_FPS, fps)
            }
            context.startService(intent)
        }

        fun stop(context: Context) {
            val intent = Intent(context, ClipHoopAnalysisService::class.java).apply {
                action = ACTION_STOP
            }
            context.startService(intent)
        }

        fun mapThermalLevel(status: Int): String {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                when (status) {
                    PowerManager.THERMAL_STATUS_NONE,
                    PowerManager.THERMAL_STATUS_LIGHT -> "normal"
                    PowerManager.THERMAL_STATUS_MODERATE -> "throttle_light"
                    PowerManager.THERMAL_STATUS_SEVERE -> "throttle_heavy"
                    else -> "pause_recommended"
                }
            } else {
                "normal"
            }
        }
    }

    private var powerManager: PowerManager? = null
    private var thermalStatusListener: PowerManager.OnThermalStatusChangedListener? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
        registerThermalGuard()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_CANCEL_FROM_NOTIFICATION -> {
                running.set(false)
                cancelListeners.forEach { runCatching { it() } }
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                running.set(false)
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "ClipHoop"
                val progress = intent.getIntExtra(EXTRA_PROGRESS, 0).coerceIn(0, 100)
                val goals = intent.getIntExtra(EXTRA_GOALS, 0)
                val fps = intent.getDoubleExtra(EXTRA_FPS, 0.0)
                val subtitle = "$goals goals · ${"%.1f".format(fps)} FPS · ${thermalLabel.get()}"
                val nm = getSystemService(NotificationManager::class.java)
                nm?.notify(NOTIFICATION_ID, buildNotification(title, subtitle, progress))
                return START_STICKY
            }
            else -> {
                val title = intent?.getStringExtra(EXTRA_TITLE) ?: "ClipHoop Analysis"
                val progress = intent?.getIntExtra(EXTRA_PROGRESS, 0)?.coerceIn(0, 100) ?: 0
                val notification = buildNotification(title, "On-device detection active", progress)
                startForegroundWithType(notification)
                running.set(true)
                return START_STICKY
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        lastTrimLevel.set(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW ||
            level == ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN
        ) {
            cacheReleases.incrementAndGet()
            trimMemoryListeners.forEach { runCatching { it(level) } }
        }
    }

    override fun onDestroy() {
        running.set(false)
        unregisterThermalGuard()
        super.onDestroy()
    }

    private fun startForegroundWithType(notification: Notification) {
        if (Build.VERSION.SDK_INT >= 35) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ClipHoop Video Analysis",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Shows on-device basketball highlight analysis progress"
                setShowBadge(false)
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(title: String, subtitle: String, progressPct: Int): Notification {
        val cancelIntent = Intent(this, ClipHoopAnalysisService::class.java).apply {
            action = ACTION_CANCEL_FROM_NOTIFICATION
        }
        val cancelPending = PendingIntent.getService(
            this,
            1,
            cancelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(100, progressPct, progressPct <= 0)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Cancel", cancelPending)
            .build()
    }

    private fun registerThermalGuard() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val pm = getSystemService(PowerManager::class.java) ?: return
            powerManager = pm
            val current = pm.currentThermalStatus
            thermalCode.set(current)
            thermalLabel.set(mapThermalLevel(current))

            val listener = PowerManager.OnThermalStatusChangedListener { status ->
                val mapped = mapThermalLevel(status)
                thermalCode.set(status)
                thermalLabel.set(mapped)
                thermalListeners.forEach { runCatching { it(status, mapped) } }
            }
            thermalStatusListener = listener
            pm.addThermalStatusListener(listener)
        }
    }

    private fun unregisterThermalGuard() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val listener = thermalStatusListener
            if (listener != null) {
                runCatching { powerManager?.removeThermalStatusListener(listener) }
            }
            thermalStatusListener = null
        }
    }
}
