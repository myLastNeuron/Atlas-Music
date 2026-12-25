package com.atlas.music.atlas_music

import android.content.ContentUris
import android.content.Context
import android.content.ContextWrapper
import android.provider.MediaStore
import android.provider.MediaStore.MediaColumns
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import java.util.UUID
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

@SdkSuppress(minSdkVersion = 29)
class BackupExportTest {
    @Test
    fun sameNameExportsPublishTwoReadableBackups() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val resolver = context.contentResolver
        // Supply the real app resolver without starting Flutter or first-run prompts.
        lateinit var activity: MainActivity
        instrumentation.runOnMainSync {
            activity = MainActivity()
            ContextWrapper::class.java.getDeclaredMethod("attachBaseContext", Context::class.java)
                .apply { isAccessible = true }
                .invoke(activity, context)
        }
        val save = MainActivity::class.java.getDeclaredMethod(
            "saveToDownloads", String::class.java, String::class.java
        ).apply { isAccessible = true }
        val files = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val stem = "atlas-export-test-${UUID.randomUUID()}"
        val selection = "${MediaColumns.OWNER_PACKAGE_NAME} = ? AND ${MediaColumns.DISPLAY_NAME} LIKE ?"
        val args = arrayOf(context.packageName, "$stem%.json")
        val columns = arrayOf(
            MediaColumns._ID, MediaColumns.DISPLAY_NAME, MediaColumns.RELATIVE_PATH,
            MediaColumns.MIME_TYPE, MediaColumns.IS_PENDING
        )
        try {
            val expected = (1..2).associate { sequence ->
                val json = """{"app":"atlas_music","version":1,"fixture":"$stem","sequence":$sequence}"""
                val name = checkNotNull(save.invoke(activity, "$stem.json", json) as String?) {
                    "saveToDownloads returned null on write $sequence"
                }
                name to json
            }
            assertEquals("Names returned by saveToDownloads", 2, expected.size)
            val ids = mutableSetOf<Long>()
            val actual = mutableMapOf<String, String>()
            checkNotNull(resolver.query(files, columns, selection, args, null)).use { rows ->
                assertEquals(2, rows.count)
                while (rows.moveToNext()) {
                    val id = rows.getLong(0)
                    ids.add(id)
                    assertEquals("Documents/Atlas Music", rows.getString(2).trimEnd('/'))
                    assertEquals("application/json", rows.getString(3))
                    assertEquals("File still pending", 0, rows.getInt(4))
                    val uri = ContentUris.withAppendedId(files, id)
                    val text = checkNotNull(resolver.openInputStream(uri)).bufferedReader().use { it.readText() }
                    assertEquals("atlas_music", JSONObject(text).getString("app"))
                    actual[rows.getString(1)] = text
                }
            }
            assertEquals(2, ids.size)
            assertEquals(expected, actual)
        } finally {
            // Discover our rows independently of returned names, even after a failed save.
            @Suppress("DEPRECATION")
            val includingPending = MediaStore.setIncludePending(files)
            checkNotNull(resolver.query(includingPending, columns, selection, args, null)).use { rows ->
                while (rows.moveToNext()) {
                    val uri = ContentUris.withAppendedId(files, rows.getLong(0))
                    assertEquals("Fixture cleanup failed", 1, resolver.delete(uri, selection, args))
                }
            }
        }
    }
}
