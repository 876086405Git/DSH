package io.github.ccch1mneyyy.dsh_app.files.saf

import org.junit.Assert.*
import org.junit.Test

class SafLinuxFlagsTest {
    @Test fun arm64UsesTheDirectoryBitFromItsNativeHeader() {
        assertEquals(0x4000, SafLinuxFlags.directory(0x8000))
    }

    @Test fun x64UsesTheAsmGenericDirectoryBit() {
        assertEquals(0x10000, SafLinuxFlags.directory(0x20000))
    }

    @Test fun unknownNativeFlagsCannotSilentlyOpenNonDirectories() {
        assertThrows(IllegalArgumentException::class.java) { SafLinuxFlags.directory(0) }
    }
}
