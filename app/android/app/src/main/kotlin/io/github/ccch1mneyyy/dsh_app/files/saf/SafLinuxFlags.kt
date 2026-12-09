package io.github.ccch1mneyyy.dsh_app.files.saf

/** Linux flags absent from the API 26 public OsConstants surface. */
object SafLinuxFlags {
    // bionic/libc/kernel/uapi/asm-generic/fcntl.h (Android 8.0 and later).
    const val O_CLOEXEC = 0x80000
    const val O_PATH = 0x200000

    /** arm64 overrides O_DIRECTORY/O_NOFOLLOW; x86_64 uses asm-generic.
     * Use the public native O_NOFOLLOW value, not a guessed process ABI. */
    fun directory(noFollow: Int): Int = when (noFollow) {
        0x8000 -> 0x4000
        0x20000 -> 0x10000
        else -> throw IllegalArgumentException("unsupported Linux open flags")
    }
}
