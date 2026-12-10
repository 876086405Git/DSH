package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.FileSystems
import java.nio.file.FileSystemException
import java.nio.file.Files
import java.util.Locale
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Linux filename behavior and injected MIME lookup; this does not instantiate Android's MIME database. */
class SafDocumentNamesTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy { File(temp.root, "runtime/rootfs").apply { File(this, "root/workspace").mkdirs() } }
    private val state = SafShareState(workspace = true)
    private val access = SafDocumentAccess({ _, _ -> true }, { _, _, _ -> false })
    private val documents by lazy { SafDocuments(SafPathResolver(root), state, { true }) }
    private fun id(path: String = "") = "workspace:/$path"
    private fun local(path: String) = File(root, "root/workspace/$path")
    private fun file(path: String, bytes: ByteArray = "value".toByteArray()) = local(path).apply {
        parentFile.mkdirs()
        writeBytes(bytes)
    }

    @Before fun requireLinuxUnixAttributes() {
        assumeTrue("These byte-exact filename fixtures require Linux unix file attributes",
            System.getProperty("os.name").startsWith("Linux") &&
                "unix" in FileSystems.getDefault().supportedFileAttributeViews())
    }

    @Test fun acceptedNamesRoundTripThroughCreateListRenameCopyAndDelete() {
        local("names").mkdirs()
        local("copies").mkdirs()
        val names = listOf(
            "中文 文件.txt", " leading.txt", "trailing.txt ", ".config",
            "symbols !#$&'()+,;=@[]^{}~.txt", "line\nbreak.txt", "tab\tname",
            "emoji-😀.txt", "é.txt", "e\u0301.txt", "a%2Fb", "a%3Ab",
        )
        for (name in names) {
            assertEquals(id("names/$name"), documents.create(id("names"), "text/plain", name, access))
            local("names/$name").writeText("payload")
        }
        val rows = documents.children(id("names"), access)
        assertEquals(names.toSet(), rows.map { it.name }.toSet())
        assertEquals(names.size, rows.size)
        for ((index, name) in names.withIndex()) {
            val original = id("names/$name")
            val info = documents.query(original, access)
            assertEquals(name, info.name)
            assertEquals(original, info.id)
            assertEquals(7L, info.size)
            assertTrue(info.readable && info.writable && info.canCopy)
            val renamed = documents.rename(original, "roundtrip-$index", access)
            assertEquals(id("names/roundtrip-$index"), renamed)
            assertFalse(local("names/$name").exists())
            assertEquals(original, documents.rename(renamed, name, access))
            val copied = documents.copy(original, id("copies"), access)
            assertEquals(id("copies/$name"), copied)
            assertEquals(name, documents.query(copied, access).name)
            assertEquals("payload", local("copies/$name").readText())
            documents.delete(original, access)
            documents.delete(copied, access)
        }
        assertTrue(documents.children(id("names"), access).isEmpty())
        assertTrue(documents.children(id("copies"), access).isEmpty())
    }

    @Test fun listingSkipsReservedDotNamesWithoutChangingLiteralPercentNames() {
        val reserved = listOf("%2e", "%2E%2e", ".%2E")
        val ordinary = listOf("a%2Fb", "a%3Ab", "%2e%2e.txt", ".config%2fbackup")
        for (name in reserved + ordinary) file(name)

        val rows = documents.children(id(), access)
        assertEquals(ordinary.toSet(), rows.map { it.name }.toSet())
        assertEquals(ordinary.map(::id).toSet(), rows.map { it.id }.toSet())
        for (name in ordinary) assertEquals(name, documents.query(id(name), access).name)
        for (name in reserved) {
            assertThrows(IllegalArgumentException::class.java) { documents.query(id(name), access) }
            assertThrows(IllegalArgumentException::class.java) {
                documents.create(id(), SafDocuments.BINARY_MIME, name, access)
            }
            assertEquals("value", local(name).readText())
        }
    }

    @Test fun namesWithinTheFilesystemUtf8ByteLimitRemainUnchanged() {
        require255ByteNameLimit()
        val names = listOf("a".repeat(255), "中".repeat(85), "😀".repeat(63))
        assertEquals(listOf(255, 255, 252), names.map { it.toByteArray(Charsets.UTF_8).size })
        for (name in names) {
            val created = documents.create(id(), SafDocuments.BINARY_MIME, name, access)
            assertEquals(id(name), created)
            assertEquals(name, documents.query(created, access).name)
        }
        assertEquals(names.toSet(), documents.children(id(), access).map { it.name }.toSet())
        for (name in names) documents.delete(id(name), access)
        assertTrue(documents.children(id(), access).isEmpty())
    }

    @Test fun namesBeyondTheFilesystemUtf8ByteLimitFailWithoutAReplacementName() {
        require255ByteNameLimit()
        file("existing")
        val before = documents.children(id(), access).map { it.id }.toSet()
        val names = listOf("a".repeat(256), "中".repeat(86), "😀".repeat(64))
        assertEquals(listOf(256, 258, 256), names.map { it.toByteArray(Charsets.UTF_8).size })
        for (name in names) {
            assertThrows(IOException::class.java) {
                documents.create(id(), SafDocuments.BINARY_MIME, name, access)
            }
            assertEquals(before, documents.children(id(), access).map { it.id }.toSet())
        }
        assertEquals("value", local("existing").readText())
        assertEquals(id("after"), documents.create(id(), SafDocuments.BINARY_MIME, "after", access))
    }

    @Test fun mimeLookupReceivesOnlyTheLastExtensionLowercasedWithRootLocale() {
        val cases = listOf(
            Triple("REPORT.TXT", "txt", "text/plain"),
            Triple("archive.tar.GZ", "gz", "application/gzip"),
            Triple(".hidden.TXT", "txt", "text/plain"),
            Triple(".profile", "profile", SafDocuments.BINARY_MIME),
            Triple("trailing.", "", SafDocuments.BINARY_MIME),
            Triple("libsample.so.6", "6", SafDocuments.BINARY_MIME),
            Triple("report.I", "i", "application/x-locale-probe"),
            Triple("run-script", "", SafDocuments.BINARY_MIME),
        )
        for ((name, _, _) in cases) file(name)
        val lookups = mutableListOf<String>()
        val table = mapOf("txt" to "text/plain", "gz" to "application/gzip", "i" to "application/x-locale-probe")
        val kernel = SafDocuments(SafPathResolver(root), state, { true }, mimeTypeFromExtension = { extension ->
            lookups += extension
            table[extension]
        })
        val previousLocale = Locale.getDefault()
        try {
            Locale.setDefault(Locale.forLanguageTag("tr-TR"))
            for ((name, extension, mime) in cases) {
                lookups.clear()
                assertEquals(name, mime, kernel.query(id(name), access).mimeType)
                assertEquals(name, listOf(extension), lookups)
            }
            assertEquals(cases.associate { it.first to it.third },
                kernel.children(id(), access).associate { it.name to it.mimeType })
        } finally {
            Locale.setDefault(previousLocale)
        }
    }

    @Test fun absentOrBlankMimeResultsFallBackWithoutReadingContents() {
        file("unknown.u")
        file("empty.e")
        file("blank.b")
        file("known.k")
        file("script", "#!/bin/sh\nexit 0\n".toByteArray())
        file("elf", byteArrayOf(0x7f, 0x45, 0x4c, 0x46, 0))
        local("directory.txt").mkdirs()
        var contentReads = 0
        var contentWrites = 0
        val backend = object : SafPosix by NioSafPosix() {
            override fun input(file: File): InputStream {
                contentReads++
                throw AssertionError("Metadata must not open document contents")
            }
            override fun output(file: File, append: Boolean): OutputStream {
                contentWrites++
                throw AssertionError("Metadata must not modify document contents")
            }
        }
        val lookups = mutableListOf<String>()
        val kernel = SafDocuments(SafPathResolver(root, backend), state, { true }, mimeTypeFromExtension = { extension ->
            lookups += extension
            when (extension) {
                "e" -> ""
                "b" -> " \t"
                "k" -> "application/x-test-document"
                else -> null
            }
        })
        val expected = mapOf(
            "unknown.u" to SafDocuments.BINARY_MIME,
            "empty.e" to SafDocuments.BINARY_MIME,
            "blank.b" to SafDocuments.BINARY_MIME,
            "known.k" to "application/x-test-document",
            "script" to SafDocuments.BINARY_MIME,
            "elf" to SafDocuments.BINARY_MIME,
            "directory.txt" to SafDocuments.DIRECTORY_MIME,
        )
        for ((name, mime) in expected) assertEquals(name, mime, kernel.query(id(name), access).mimeType)
        assertEquals(expected, kernel.children(id(), access).associate { it.name to it.mimeType })
        assertEquals(mapOf("u" to 2, "e" to 2, "b" to 2, "k" to 2, "" to 4),
            lookups.groupingBy { it }.eachCount())
        assertEquals(0, contentReads)
        assertEquals(0, contentWrites)
    }

    /** Check the fixture filesystem directly so a product failure cannot become an assumption skip. */
    private fun require255ByteNameLimit() {
        val directory = temp.newFolder("name-limit-probe")
        fun accepted(name: String): Boolean {
            val path = File(directory, name).toPath()
            var created = false
            return try {
                Files.createFile(path)
                created = true
                true
            } catch (_: FileSystemException) {
                false
            } finally {
                if (created) Files.delete(path)
            }
        }
        assumeTrue("The fixture filesystem must accept 255-byte names and reject 256-byte names",
            accepted("p".repeat(255)) && !accepted("p".repeat(256)))
    }
}
