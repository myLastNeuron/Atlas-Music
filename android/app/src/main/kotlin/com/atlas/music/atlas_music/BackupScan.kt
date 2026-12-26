package com.atlas.music.atlas_music

import java.io.ByteArrayOutputStream
import java.io.InputStream

internal class TooLargeException : Exception()

internal class BackupScan {
    private val seen = HashSet<String>()
    private val buffer = ByteArray(16 * 1024)
    private var remaining = MAX_SCAN_TOTAL_BYTES
    val results = ArrayList<Map<String, Any>>()
    val full: Boolean get() = remaining == 0 || results.size >= MAX_SCAN_FILES

    fun consider(name: String, modified: Long, size: Long, open: () -> InputStream?) {
        if (full || size > MAX_BACKUP_BYTES || size > remaining) return
        val text = try {
            open()?.use { read(it) } ?: return
        } catch (_: Exception) {
            return
        }
        if (!text.contains("\"app\"") || !text.contains("atlas_music")) return
        if (!seen.add(text)) return
        results.add(
            mapOf("name" to name, "modifiedAt" to modified, "content" to text)
        )
    }

    fun read(input: InputStream): String {
        val out = ByteArrayOutputStream()
        while (remaining > 0) {
            // Charge the one-byte overrun probe too. Only EOF proves completeness.
            val limit = minOf(buffer.size, remaining, MAX_BACKUP_BYTES - out.size() + 1)
            val count = input.read(buffer, 0, limit)
            if (count < 0) return out.toString("UTF-8")
            remaining -= count
            if (out.size() + count > MAX_BACKUP_BYTES) throw TooLargeException()
            out.write(buffer, 0, count)
        }
        // No budget left to distinguish exact EOF from a truncated document.
        throw TooLargeException()
    }

    companion object {
        internal const val MAX_BACKUP_BYTES = 20 * 1024 * 1024
        private const val MAX_SCAN_TOTAL_BYTES = 32 * 1024 * 1024
        private const val MAX_SCAN_FILES = 20
    }
}
