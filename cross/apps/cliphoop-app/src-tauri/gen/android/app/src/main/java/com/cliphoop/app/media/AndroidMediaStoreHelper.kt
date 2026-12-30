package com.cliphoop.app.media

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import app.tauri.plugin.JSObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream

data class AndroidVideoMeta(
    val uri: String,
    val fileName: String,
    val width: Int,
    val height: Int,
    val durationSec: Double,
    val fps: Double,
    val rotationDeg: Int,
    val hasAudio: Boolean,
    val sizeBytes: Long,
    val mimeType: String,
) {
    fun toJsObject(): JSObject {
        val obj = JSObject()
        obj.put("uri", uri)
        obj.put("fileName", fileName)
        obj.put("width", width)
        obj.put("height", height)
        obj.put("durationSec", durationSec)
        obj.put("fps", fps)
        obj.put("rotationDeg", rotationDeg)
        obj.put("hasAudio", hasAudio)
        obj.put("sizeBytes", sizeBytes)
        obj.put("mimeType", mimeType)
        return obj
    }
}

/**
 * SAF & MediaStore zero-copy streaming helper for Android 8-15 (API 26-36+).
 * Never copies gigabyte-sized source footage into app storage; reads directly via ParcelFileDescriptor.
 */
class AndroidMediaStoreHelper(private val context: Context) {

    /**
     * Builds an OpenDocument intent with persistable read URI permissions (supports multi-chapter DJI footage).
     */
    fun createOpenDocumentIntent(allowMultiple: Boolean = true): Intent {
        return Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "video/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, allowMultiple)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
    }

    /**
     * Builds an Android Photo Picker (PickVisualMedia / PickMultipleVisualMedia) intent for gallery video selection.
     */
    fun createPickVisualMediaIntent(allowMultiple: Boolean = true): Intent {
        val request = PickVisualMediaRequest.Builder()
            .setMediaType(ActivityResultContracts.PickVisualMedia.VideoOnly)
            .build()
        return if (allowMultiple) {
            ActivityResultContracts.PickMultipleVisualMedia(20).createIntent(context, request)
        } else {
            ActivityResultContracts.PickVisualMedia().createIntent(context, request)
        }
    }

    /**
     * Takes persistable read permission when returned from SAF OpenDocument.
     */
    fun takePersistableReadPermission(uri: Uri, flags: Int) {
        val takeFlags = flags and Intent.FLAG_GRANT_READ_URI_PERMISSION
        if (takeFlags != 0) {
            try {
                context.contentResolver.takePersistableUriPermission(uri, takeFlags)
            } catch (_: SecurityException) {
                // Non-persistable URI (e.g. Photo Picker ephemeral grant) - still readable during session
            }
        }
    }

    /**
     * Opens a read-only ParcelFileDescriptor directly against a content:// or file:// URI.
     */
    fun openReadDescriptor(uriString: String): ParcelFileDescriptor {
        val uri = Uri.parse(uriString)
        return context.contentResolver.openFileDescriptor(uri, "r")
            ?: throw IllegalStateException("Unable to open ParcelFileDescriptor for $uriString")
    }

    /**
     * Opens a streaming InputStream without staging full video files to disk.
     */
    fun openInputStream(uriString: String): InputStream {
        val uri = Uri.parse(uriString)
        return context.contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("Unable to open InputStream for $uriString")
    }

    /**
     * Probes video dimensions, duration, fps, rotation, and audio track via ParcelFileDescriptor (zero copy).
     */
    fun probeVideoUri(uriString: String): AndroidVideoMeta {
        val uri = Uri.parse(uriString)
        var displayName = uri.lastPathSegment ?: "video.mp4"
        var sizeBytes = 0L

        context.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                    displayName = cursor.getString(nameIdx)
                }
                if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    sizeBytes = cursor.getLong(sizeIdx)
                }
            }
        }

        val mimeType = context.contentResolver.getType(uri) ?: "video/mp4"
        val retriever = MediaMetadataRetriever()
        var width = 0
        var height = 0
        var durationSec = 0.0
        var fps = 30.0
        var rotationDeg = 0
        var hasAudio = false

        try {
            openReadDescriptor(uriString).use { pfd ->
                retriever.setDataSource(pfd.fileDescriptor)
                width = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                    ?.toIntOrNull() ?: 0
                height = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                    ?.toIntOrNull() ?: 0
                val durationMs =
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                        ?.toLongOrNull() ?: 0L
                durationSec = durationMs / 1000.0
                rotationDeg =
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                        ?.toIntOrNull()?.let { ((it % 360) + 360) % 360 } ?: 0
                hasAudio = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO)
                    .equals("yes", ignoreCase = true)

                val captureFps =
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)
                        ?.toDoubleOrNull()
                val frameCount = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)
                        ?.toDoubleOrNull()
                } else {
                    null
                }
                fps = when {
                    captureFps != null && captureFps > 0.0 -> captureFps
                    frameCount != null && durationSec > 0.1 -> frameCount / durationSec
                    else -> 30.0
                }
            }
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
                // Ignore release failures
            }
        }

        return AndroidVideoMeta(
            uri = uriString,
            fileName = displayName,
            width = width,
            height = height,
            durationSec = durationSec,
            fps = fps,
            rotationDeg = rotationDeg,
            hasAudio = hasAudio,
            sizeBytes = sizeBytes,
            mimeType = mimeType,
        )
    }

    /**
     * Streams a finished highlight MP4 into MediaStore.Video.Media (Movies/ClipHoop) and triggers gallery indexing.
     */
    fun saveVideoToGallery(
        sourceFile: File,
        displayName: String,
        relativeSubdir: String = "Movies/ClipHoop",
    ): String {
        require(sourceFile.exists() && sourceFile.isFile) {
            "Exported video file does not exist: ${sourceFile.absolutePath}"
        }

        val finalName = if (displayName.endsWith(".mp4", ignoreCase = true)) {
            displayName
        } else {
            "$displayName.mp4"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, finalName)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, relativeSubdir)
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val insertedUri = resolver.insert(collection, values)
                ?: throw IllegalStateException("Failed to insert MediaStore record for $finalName")

            try {
                resolver.openOutputStream(insertedUri)?.use { out ->
                    FileInputStream(sourceFile).use { input ->
                        input.copyTo(out, bufferSize = 64 * 1024)
                    }
                } ?: throw IllegalStateException("Failed to open MediaStore output stream")

                val doneValues = ContentValues().apply {
                    put(MediaStore.Video.Media.IS_PENDING, 0)
                }
                resolver.update(insertedUri, doneValues, null, null)
                return insertedUri.toString()
            } catch (err: Throwable) {
                resolver.delete(insertedUri, null, null)
                throw err
            }
        } else {
            @Suppress("DEPRECATION")
            val moviesDir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES),
                "ClipHoop"
            )
            if (!moviesDir.exists()) {
                moviesDir.mkdirs()
            }
            val dest = File(moviesDir, finalName)
            FileInputStream(sourceFile).use { input ->
                FileOutputStream(dest).use { out ->
                    input.copyTo(out, bufferSize = 64 * 1024)
                }
            }
            MediaScannerConnection.scanFile(
                context,
                arrayOf(dest.absolutePath),
                arrayOf("video/mp4"),
                null
            )
            return Uri.fromFile(dest).toString()
        }
    }
}
