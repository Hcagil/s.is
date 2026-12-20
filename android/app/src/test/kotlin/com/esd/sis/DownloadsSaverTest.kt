package com.esd.sis

import android.content.ContentProvider
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.io.FileNotFoundException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.Shadows.shadowOf

/**
 * DownloadsSaver, written from the contract, not the code:
 * - returns true when the file at `path` is copied into MediaStore Downloads (a row inserted with IS_PENDING=1,
 *   bytes written, then un-pended by update());
 * - false when Android < 10;
 * - the canonical path is not under filesDir/admin_files/;
 * - the name (after cutting to its last path segment) is empty, over 200 chars, ".", "..", or has a control character;
 * - or the copy / the final un-pending update fails (then the pending row is deleted).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class DownloadsSaverTest {

    private val context: Context = ApplicationProvider.getApplicationContext()
    private lateinit var media: FakeMedia

    @Before
    fun setUp() {
        media = Robolectric.setupContentProvider(FakeMedia::class.java, "media")
    }

    /** Fake MediaStore provider used in tests. */
    class FakeMedia : ContentProvider() {
        val rows = linkedMapOf<Long, ContentValues>()      // id -> merged values
        val files = mutableMapOf<Long, File>()             // id -> backing file
        val insertedInto = mutableListOf<Uri>()            // collection URIs passed to insert
        var nextId = 1L
        var updateResult: Int? = null    // when set, update() returns this and changes nothing
        // when true, openFile hands back a read-only descriptor, so writing the copy fails
        // (Robolectric's openOutputStream(uri) swallows FileNotFoundException, a phone does not)
        var failWrite = false

        override fun onCreate() = true
        override fun getType(uri: Uri) = null

        override fun insert(uri: Uri, values: ContentValues?): Uri {
            val id = nextId++
            rows[id] = ContentValues(values)
            insertedInto += uri
            files[id] = File.createTempFile("media$id", ".bin")
            return ContentUris.withAppendedId(uri, id)
        }

        override fun update(uri: Uri, values: ContentValues?, s: String?, a: Array<String>?): Int {
            updateResult?.let { return it }
            val id = ContentUris.parseId(uri)
            val row = rows[id] ?: return 0
            row.putAll(values)
            return 1
        }

        override fun delete(uri: Uri, s: String?, a: Array<String>?): Int {
            val id = ContentUris.parseId(uri)
            return if (rows.remove(id) != null) 1 else 0
        }

        override fun query(
            uri: Uri,
            projection: Array<String>?,
            selection: String?,
            selectionArgs: Array<String>?,
            sortOrder: String?
        ): Cursor? = null

        override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
            val id = ContentUris.parseId(uri)
            val f = files[id] ?: throw FileNotFoundException("no row")
            val m = if (failWrite) ParcelFileDescriptor.MODE_READ_ONLY else ParcelFileDescriptor.parseMode(mode)
            return ParcelFileDescriptor.open(f, m)
        }

        fun bytesOf(id: Long) = files[id]!!.readBytes()
    }

    private fun adminFile(
        name: String = "doc.pdf",
        bytes: ByteArray = byteArrayOf(1, 2, 3, 4, 5)
    ): File =
        File(context.filesDir, "admin_files").apply { mkdirs() }.let { File(it, name) }.apply {
            writeBytes(bytes)
        }

    private fun refused(path: String, name: String) {
        assertFalse(DownloadsSaver(context).save(path, name))
        assertTrue(media.rows.isEmpty())
    }

    @Test
    fun `a file under admin_files is saved into Downloads with the same bytes`() {
        val bytes = ByteArray(5000) { (it % 251).toByte() }
        val f = adminFile("report.pdf", bytes)
        val saver = DownloadsSaver(context)
        assertTrue(saver.save(f.path, "report.pdf"))
        assertEquals(1, media.rows.size)
        val id = media.rows.keys.single()
        assertEquals("report.pdf", media.rows[id]!!.getAsString(MediaStore.MediaColumns.DISPLAY_NAME))
        assertEquals(0, media.rows[id]!!.getAsInteger(MediaStore.MediaColumns.IS_PENDING))
        assertTrue(media.insertedInto.single().path!!.contains("download"))
        assertArrayEquals(bytes, media.bytesOf(id))
    }

    @Test
    fun `a name with folders is saved under its last segment`() {
        val f = adminFile()
        val saver = DownloadsSaver(context)
        assertTrue(saver.save(f.path, "sub/dir/ok.pdf"))
        assertEquals(1, media.rows.size)
        val id = media.rows.keys.single()
        assertEquals("ok.pdf", media.rows[id]!!.getAsString(MediaStore.MediaColumns.DISPLAY_NAME))
    }

    @Test
    fun `a file in another filesDir folder is refused`() {
        val f = File(context.filesDir, "other").apply { mkdirs() }.let { File(it, "doc.pdf") }.apply {
            writeBytes(byteArrayOf(1))
        }
        refused(f.path, "doc.pdf")
    }

    @Test
    fun `a file in cacheDir is refused`() {
        val f = File(context.cacheDir, "admin_files").apply { mkdirs() }.let { File(it, "doc.pdf") }.apply {
            writeBytes(byteArrayOf(1))
        }
        refused(f.path, "doc.pdf")
    }

    @Test
    fun `a sibling folder whose name starts with admin_files is refused`() {
        val f = File(context.filesDir, "admin_files_evil").apply { mkdirs() }.let { File(it, "doc.pdf") }.apply {
            writeBytes(byteArrayOf(1))
        }
        refused(f.path, "doc.pdf")
    }

    @Test
    fun `a path that climbs out of admin_files is refused`() {
        val other = File(context.filesDir, "other").apply { mkdirs() }.let { File(it, "doc.pdf") }.apply {
            writeBytes(byteArrayOf(1))
        }
        adminFile() // ensure admin_files exists
        val path = File(context.filesDir, "admin_files").path + "/../other/doc.pdf"
        refused(path, "doc.pdf")
    }

    @Test
    fun `a symlink inside admin_files pointing outside is refused`() {
        val outside = File(context.filesDir, "other").apply { mkdirs() }.let { File(it, "doc.pdf") }.apply {
            writeBytes(byteArrayOf(1))
        }
        val dir = File(context.filesDir, "admin_files").apply { mkdirs() }
        val link = File(dir, "link.pdf")
        java.nio.file.Files.createSymbolicLink(link.toPath(), outside.toPath())
        refused(link.path, "doc.pdf")
    }

    @Test
    fun `the name dot is refused`() {
        refused(adminFile().path, ".")
    }

    @Test
    fun `the name dot dot is refused`() {
        refused(adminFile().path, "..")
    }

    @Test
    fun `a name whose last segment is dot dot is refused`() {
        refused(adminFile().path, "sub/..")
    }

    @Test
    fun `an empty name is refused`() {
        refused(adminFile().path, "")
    }

    @Test
    fun `a name with a newline is refused`() {
        refused(adminFile().path, "a\nb.pdf")
    }

    @Test
    fun `a name with a NUL character is refused`() {
        refused(adminFile().path, "a\u0000b.pdf")
    }

    @Test
    fun `a name of 201 characters is refused`() {
        val longName = "a".repeat(197) + ".pdf" // 201 chars
        refused(adminFile().path, longName)
    }

    @Test
    fun `a name of 200 characters is saved`() {
        val name = "a".repeat(196) + ".pdf" // 200 chars
        val saver = DownloadsSaver(context)
        assertTrue(saver.save(adminFile().path, name))
        assertEquals(name, media.rows.values.single().getAsString(MediaStore.MediaColumns.DISPLAY_NAME))
    }

    @Test
    fun `a failed un-pending update returns false and deletes the pending row`() {
        media.updateResult = 0
        refused(adminFile().path, "doc.pdf")
        assertEquals(1, media.insertedInto.size)
    }

    @Test
    fun `a copy whose write fails returns false and deletes the pending row`() {
        media.failWrite = true
        refused(adminFile().path, "doc.pdf")
        assertEquals(1, media.insertedInto.size)
    }

    @Test
    @Config(sdk = [28])
    fun `Android 9 is refused`() {
        refused(adminFile().path, "doc.pdf")
        // MediaStore.Downloads does not exist below Android 10: refused before any insert is tried
        assertTrue(shadowOf(context.contentResolver).insertStatements.isEmpty())
    }

    @Test
    @Config(sdk = [29])
    fun `Android 10 saves`() {
        val saver = DownloadsSaver(context)
        assertTrue(saver.save(adminFile().path, "doc.pdf"))
        assertEquals(1, media.rows.size)
    }

    @Test
    fun `a missing source file returns false and leaves no row`() {
        val dir = File(context.filesDir, "admin_files").apply { mkdirs() }
        refused(File(dir, "missing.pdf").path, "doc.pdf")
    }
}
