package com.atlas.music.atlas_music

import android.content.ContentUris
import android.content.Context
import android.content.ContextWrapper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.MediaStore.MediaColumns
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import java.util.UUID
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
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

    @Test
    fun saveSnapshotReplacesInPlaceAndLeavesManualExportAlone() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val resolver = context.contentResolver
        val files = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val relativePath = "Documents/Atlas Music/"
        @Suppress("DEPRECATION")
        val includingPending = MediaStore.setIncludePending(files)
        // Skip if any snapshot already exists, so a real snapshot is never replaced.
        // Fail closed: only an explicit "no" from the shell probe is safe.
        val physicalSnapshot = instrumentation.uiAutomation.executeShellCommand(
            "test -e '/sdcard/Documents/Atlas Music/snapshot.json' && echo yes || echo no"
        ).use { pfd ->
            ParcelFileDescriptor.AutoCloseInputStream(pfd).bufferedReader().readText().trim()
        }
        val priorRows = checkNotNull(resolver.query(
            includingPending,
            arrayOf(MediaColumns._ID),
            "${MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaColumns.RELATIVE_PATH} = ?",
            arrayOf("snapshot%.json", relativePath),
            null
        )).use { it.count }
        assumeTrue(
            "Skipping: snapshot already exists or probe failed",
            physicalSnapshot == "no" && priorRows == 0
        )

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
        val saveSnapshot = MainActivity::class.java.getDeclaredMethod(
            "saveSnapshot", String::class.java
        ).apply { isAccessible = true }
        val stem = "atlas-snapshot-test-${UUID.randomUUID()}"
        val manualJson = """{"app":"atlas_music","version":1,"fixture":"$stem","manual":true}"""
        val firstSnapshot = """{"app":"atlas_music","version":1,"fixture":"$stem","sequence":1,"padding":"${"x".repeat(64)}"}"""
        val secondSnapshot = """{"app":"atlas_music","fixture":"$stem","sequence":2}"""
        check(secondSnapshot.length < firstSnapshot.length)
        val ownedSelection = "${MediaColumns.OWNER_PACKAGE_NAME} = ? AND " +
            "${MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaColumns.RELATIVE_PATH} = ?"
        val manualArgs = arrayOf(context.packageName, "$stem%.json", relativePath)
        val snapshotArgs = arrayOf(context.packageName, "snapshot%.json", relativePath)
        val columns = arrayOf(
            MediaColumns._ID, MediaColumns.DISPLAY_NAME, MediaColumns.RELATIVE_PATH,
            MediaColumns.MIME_TYPE, MediaColumns.IS_PENDING
        )
        try {
            val manualName = checkNotNull(save.invoke(activity, "$stem.json", manualJson) as String?) {
                "saveToDownloads returned null"
            }
            assertEquals("$stem.json", manualName)
            assertEquals(true, saveSnapshot.invoke(activity, firstSnapshot))
            assertEquals(true, saveSnapshot.invoke(activity, secondSnapshot))

            val snapshots = mutableMapOf<String, String>()
            checkNotNull(resolver.query(includingPending, columns, ownedSelection, snapshotArgs, null)).use { rows ->
                assertEquals("One snapshot file", 1, rows.count)
                while (rows.moveToNext()) {
                    assertEquals("snapshot.json", rows.getString(1))
                    assertEquals("Documents/Atlas Music", rows.getString(2).trimEnd('/'))
                    assertEquals("application/json", rows.getString(3))
                    assertEquals("Snapshot row pending", 0, rows.getInt(4))
                    val uri = ContentUris.withAppendedId(files, rows.getLong(0))
                    val text = checkNotNull(resolver.openInputStream(uri)).bufferedReader().use { it.readText() }
                    snapshots[rows.getString(1)] = text
                }
            }
            assertEquals(mapOf("snapshot.json" to secondSnapshot), snapshots)

            val manual = mutableMapOf<String, String>()
            checkNotNull(resolver.query(includingPending, columns, ownedSelection, manualArgs, null)).use { rows ->
                assertEquals("One manual export", 1, rows.count)
                while (rows.moveToNext()) {
                    assertEquals(manualName, rows.getString(1))
                    assertEquals("Documents/Atlas Music", rows.getString(2).trimEnd('/'))
                    val uri = ContentUris.withAppendedId(files, rows.getLong(0))
                    val text = checkNotNull(resolver.openInputStream(uri)).bufferedReader().use { it.readText() }
                    manual[rows.getString(1)] = text
                }
            }
            assertEquals(mapOf(manualName to manualJson), manual)
        } finally {
            checkNotNull(resolver.query(includingPending, columns, ownedSelection, manualArgs, null)).use { rows ->
                while (rows.moveToNext()) {
                    val uri = ContentUris.withAppendedId(files, rows.getLong(0))
                    assertEquals("Fixture cleanup failed", 1, resolver.delete(uri, ownedSelection, manualArgs))
                }
            }
            // Only delete snapshot-shaped rows that carry this run's unique fixture marker.
            checkNotNull(resolver.query(includingPending, columns, ownedSelection, snapshotArgs, null)).use { rows ->
                while (rows.moveToNext()) {
                    val uri = ContentUris.withAppendedId(files, rows.getLong(0))
                    val text = try {
                        resolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
                    } catch (_: Exception) {
                        null
                    }
                    val hasMarker = text != null && try {
                        JSONObject(text).optString("fixture") == stem
                    } catch (_: Exception) {
                        false
                    }
                    if (hasMarker) {
                        assertEquals(
                            "Fixture cleanup failed",
                            1,
                            resolver.delete(uri, ownedSelection, snapshotArgs)
                        )
                    }
                }
            }
        }
    }
}
