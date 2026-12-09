package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardOpenOption.APPEND
import java.nio.file.StandardOpenOption.TRUNCATE_EXISTING
import java.nio.file.StandardOpenOption.WRITE
import java.nio.file.attribute.FileTime
import java.nio.file.attribute.PosixFilePermissions

/** POSIX JVM implementation; Android uses OsSafPosix for native errno and stat values. */
class NioSafPosix : SafPosix {
    override fun lstat(file: File): SafStat? = try {
        val attrs = Files.readAttributes(file.toPath(), "unix:mode,size,lastModifiedTime,dev,ino", NOFOLLOW_LINKS)
        SafStat(
            (attrs.getValue("mode") as Number).toInt(),
            (attrs.getValue("size") as Number).toLong(),
            (attrs.getValue("lastModifiedTime") as FileTime).toMillis(),
            (attrs.getValue("dev") as Number).toLong(),
            (attrs.getValue("ino") as Number).toLong(),
        )
    } catch (_: NoSuchFileException) { null }

    override fun readlink(file: File): String = Files.readSymbolicLink(file.toPath()).toString()

    override fun list(directory: File): List<String> = Files.newDirectoryStream(directory.toPath()).use { entries ->
        entries.map { it.fileName.toString() }
    }

    override fun chmod(file: File, mode: Int) {
        Files.setAttribute(file.toPath(), "unix:mode", mode and 0xfff, NOFOLLOW_LINKS)
    }

    override fun unlink(file: File) { Files.delete(file.toPath()) }
    override fun rmdir(directory: File) { Files.delete(directory.toPath()) }

    override fun mkdir(directory: File, mode: Int) {
        Files.createDirectory(directory.toPath(), permissions(mode))
        chmod(directory, mode)
    }

    override fun rename(source: File, target: File, replace: Boolean) {
        if (replace) Files.move(source.toPath(), target.toPath(), ATOMIC_MOVE)
        else Files.move(source.toPath(), target.toPath())
    }

    override fun createFile(file: File, mode: Int) {
        Files.createFile(file.toPath(), permissions(mode))
        chmod(file, mode)
    }

    override fun input(file: File): InputStream = Files.newInputStream(file.toPath(), NOFOLLOW_LINKS)

    override fun output(file: File, append: Boolean): OutputStream =
        Files.newOutputStream(file.toPath(), WRITE, if (append) APPEND else TRUNCATE_EXISTING, NOFOLLOW_LINKS)

    private fun permissions(mode: Int) = PosixFilePermissions.asFileAttribute(
        PosixFilePermissions.fromString(buildString {
            for (shift in listOf(6, 3, 0)) {
                val bits = (mode shr shift) and 7
                append(if (bits and 4 != 0) 'r' else '-')
                append(if (bits and 2 != 0) 'w' else '-')
                append(if (bits and 1 != 0) 'x' else '-')
            }
        }),
    )
}
