package com.atlas.music.atlas_music

import java.io.ByteArrayInputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class BackupScanTest {
    private val mib = 1024 * 1024
    private val scan = BackupScan()

    private fun backup(id: Int) = """{"app":"atlas_music","id":$id}"""

    @Test
    fun copiesDoNotHideNestedOrMediaStoreResults() {
        repeat(20) { copy ->
            scan.consider("copy$copy.json", 0, -1) { backup(0).byteInputStream() }
        }
        scan.consider("nested.json", 0, -1) { backup(1).byteInputStream() }
        repeat(25) { id ->
            scan.consider("media$id.json", 0, -1) { backup(id).byteInputStream() }
        }
        assertEquals((0 until 20).map { backup(it) }, scan.results.map { it["content"] })
        assertEquals("nested.json", scan.results[1]["name"])
        assertTrue(scan.full)
    }

    @Test
    fun unknownLengthMultibyteFilesShareStrictByteLimit() {
        val bytes = """{"app":"atlas_music","text":"${"é".repeat(8 * mib)}"}"""
            .toByteArray()
        scan.consider("first.json", 0, -1) { bytes.inputStream() }
        bytes[bytes.lastIndex - 2] = 0xa8.toByte()
        val second = bytes.inputStream()
        scan.consider("second.json", 0, 1) { second }
        assertEquals(32 * mib, bytes.size * 2 - second.available())
        assertEquals(1, scan.results.size)
        assertTrue(scan.full)
    }

    @Test
    fun rejectedAndDuplicateReadsLeaveNoRoomForUnverifiedPrefix() {
        val bytes = backup(0).toByteArray()
        repeat(2) { scan.consider("copy.json", 0, -1) { bytes.inputStream() } }
        val unrelated = ByteArray(16 * mib)
        scan.consider("other.json", 0, -1) { unrelated.inputStream() }
        val last = backup(1).toByteArray()
        scan.consider("more.json", 0, -1) {
            ByteArrayInputStream(unrelated, 0, unrelated.size - 2 * bytes.size - last.size)
        }
        val stream = (last + "extra".toByteArray()).inputStream()
        scan.consider("last.json", 0, -1) { stream }
        assertEquals(5, stream.available())
        assertEquals(1, scan.results.size)
        assertTrue(scan.full)
    }

    @Test
    fun exactFileLimitNeedsEofAndOverrunProbeCountsAgainstTotal() {
        val bytes = ByteArray(20 * mib + 2)
        val exact = ByteArrayInputStream(bytes, 0, 20 * mib)
        assertEquals(20 * mib, BackupScan().read(exact).length)
        val oversized = bytes.inputStream()
        assertThrows(TooLargeException::class.java) { scan.read(oversized) }
        assertEquals(1, oversized.available())
        val next = bytes.inputStream()
        scan.consider("next.json", 0, -1) { next }
        assertEquals(12 * mib - 1, bytes.size - next.available())
        assertTrue(scan.full)
    }
}
