package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.InputStream
import java.io.OutputStream

enum class SafNodeKind {
    REGULAR, DIRECTORY, SYMLINK, FIFO, SOCKET, BLOCK, CHARACTER, OTHER,
}

data class SafStat(
    val mode: Int,
    val size: Long,
    val modifiedAtMs: Long,
    val device: Long,
    val inode: Long,
) {
    val kind: SafNodeKind get() = when (mode and 0xf000) {
        0x8000 -> SafNodeKind.REGULAR
        0x4000 -> SafNodeKind.DIRECTORY
        0xa000 -> SafNodeKind.SYMLINK
        0x1000 -> SafNodeKind.FIFO
        0xc000 -> SafNodeKind.SOCKET
        0x6000 -> SafNodeKind.BLOCK
        0x2000 -> SafNodeKind.CHARACTER
        else -> SafNodeKind.OTHER
    }
    val permissionBits: Int get() = mode and 0xfff
    val isSpecial: Boolean get() = kind != SafNodeKind.REGULAR && kind != SafNodeKind.DIRECTORY && kind != SafNodeKind.SYMLINK
    fun sameNode(other: SafStat): Boolean = device == other.device && inode == other.inode && kind == other.kind
}

/** Paths have already been resolved by the caller; lstat and leaf I/O never follow a link. */
interface SafPosix {
    fun lstat(file: File): SafStat?
    fun readlink(file: File): String
    fun list(directory: File): List<String>
    fun chmod(file: File, mode: Int)
    fun unlink(file: File)
    fun rmdir(directory: File)
    fun mkdir(directory: File, mode: Int)
    fun rename(source: File, target: File, replace: Boolean = false)
    fun createFile(file: File, mode: Int)
    fun input(file: File): InputStream
    fun output(file: File, append: Boolean = false): OutputStream
}
