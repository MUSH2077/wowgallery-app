package io.wowgallery.wowgallery

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.ContentResolver
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import java.io.FileOutputStream
import java.io.FilterOutputStream
import java.io.InputStream
import java.io.OutputStream

/** Reuses the same pending MediaStore.Video protocol as MediaSaveWriter. */
class VideoPublicationMediaStore(private val context: Context) : VideoPublicationMedia {
    private val resolver get() = context.contentResolver
    private val collection get() = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    private val columns = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.OWNER_PACKAGE_NAME,
        MediaStore.MediaColumns.IS_PENDING, MediaStore.MediaColumns.RELATIVE_PATH,
        MediaStore.MediaColumns.MIME_TYPE, MediaStore.MediaColumns.SIZE)

    private fun uri(value: String): Uri {
        require(VideoPublicationJournal.validUri(value))
        return Uri.parse(value)
    }
    private fun queryArgs(selection: String?, args: Array<String>?) = Bundle().apply {
        putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE)
        if (selection != null) putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
        if (args != null) putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
    }
    @Suppress("DEPRECATION") // API 29 equivalent; API 30+ uses the official match-pending query argument.
    private fun rows(target: Uri, selection: String? = null, args: Array<String>? = null): List<VideoPublicationRow> {
        val cursor = if (Build.VERSION.SDK_INT >= 30) resolver.query(target, columns, queryArgs(selection, args), null)
            else resolver.query(MediaStore.setIncludePending(target), columns, selection, args, null)
        return cursor?.use { cursor ->
            val rows = mutableListOf<VideoPublicationRow>()
            while (cursor.moveToNext()) {
                require(rows.size < 2) // Duplicate nonce rows are unresolved, never bulk-deleted.
                require((1..4).none { cursor.isNull(it) })
                require(cursor.getInt(2) in 0..1)
                val pending = cursor.getInt(2) == 1
                val indexedSize = if (cursor.isNull(5)) null else cursor.getLong(5)
                require(pending || indexedSize != null)
                rows.add(VideoPublicationRow(ContentUris.withAppendedId(collection, cursor.getLong(0)).toString(),
                    cursor.getString(1), pending, cursor.getString(3), cursor.getString(4), indexedSize))
            }
            rows
        } ?: error("MediaStore query unavailable")
    }
    override fun findPending(request: VideoPublicationRequest): List<VideoPublicationRow> = rows(collection,
        "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = 1 AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ?",
        arrayOf(context.packageName, request.pendingPath))

    override fun insert(request: VideoPublicationRequest): String {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, request.displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, request.mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, request.pendingPath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        return (resolver.insert(collection, values) ?: error("Cannot create pending video")).toString()
    }
    override fun query(uri: String): VideoPublicationRow? = rows(uri(uri)).also { require(it.size <= 1) }.singleOrNull()
    override fun openInput(uri: String): InputStream = resolver.openInputStream(uri(uri)) ?: error("Unreadable video")
    override fun openOutput(uri: String): OutputStream {
        val descriptor = resolver.openFileDescriptor(uri(uri), "w") ?: error("Unwritable video")
        try {
            val stream = FileOutputStream(descriptor.fileDescriptor)
            return object : FilterOutputStream(stream) {
                override fun write(bytes: ByteArray, offset: Int, length: Int) = stream.write(bytes, offset, length)
                override fun close() {
                    try { stream.flush(); stream.fd.sync() }
                    finally { try { stream.close() } finally { descriptor.close() } }
                }
            }
        } catch (error: Exception) { descriptor.close(); throw error }
    }
    @Suppress("DEPRECATION")
    override fun publish(uri: String, request: VideoPublicationRequest) {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.RELATIVE_PATH, request.finalPath)
            put(MediaStore.MediaColumns.IS_PENDING, 0)
        }
        val selection = "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = 1 AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.MIME_TYPE} = ?"
        val args = arrayOf(context.packageName, request.pendingPath, request.mimeType)
        val count = if (Build.VERSION.SDK_INT >= 30) resolver.update(uri(uri), values, queryArgs(selection, args))
            else resolver.update(MediaStore.setIncludePending(uri(uri)), values, selection, args)
        check(count == 1)
    }
    @Suppress("DEPRECATION")
    override fun delete(row: VideoPublicationRow) {
        require(row.owner == context.packageName)
        val selection = "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.MIME_TYPE} = ?"
        val args = arrayOf(context.packageName, if (row.pending) "1" else "0", row.relativePath, row.mimeType)
        val count = if (Build.VERSION.SDK_INT >= 30) resolver.delete(uri(row.uri), queryArgs(selection, args))
            else resolver.delete(MediaStore.setIncludePending(uri(row.uri)), selection, args)
        check(count == 1)
    }
}
