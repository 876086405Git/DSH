package io.github.ccch1mneyyy.dsh_app.media

import java.io.File
import org.junit.Assert.*
import org.junit.Test

class MediaVideosTest {
    @Test fun onlyExistingAbsoluteLocalFilesAreAccepted() {
        assertFalse(MediaVideos.localFile("https://example.com/movie.mp4"))
        assertFalse(MediaVideos.localFile("content://media/video/12"))
        assertFalse(MediaVideos.localFile("relative.mp4"))
        assertFalse(MediaVideos.localFile(null))
        val file = File.createTempFile("media-video", ".mp4")
        try {
            assertTrue(MediaVideos.localFile(file.absolutePath))
            assertFalse(MediaVideos.localFile(file.parent))
        } finally { file.delete() }
    }
    @Test fun seekIsClampedToTheClip() {
        assertEquals(0L, MediaVideos.seek(-100L, 5_000L))
        assertEquals(2_000L, MediaVideos.seek(2_000L, 5_000L))
        assertEquals(5_000L, MediaVideos.seek(Long.MAX_VALUE, 5_000L))
        assertEquals(0L, MediaVideos.seek(100L, -1L))
    }
    @Test fun speedStaysPlayable() {
        assertEquals(1f, MediaVideos.speed(null))
        assertEquals(1.5f, MediaVideos.speed(1.5))
        assertEquals(0.25f, MediaVideos.speed(0.0))
        assertEquals(4f, MediaVideos.speed(10.0))
        assertEquals(1f, MediaVideos.speed(Double.NaN))
    }
    @Test fun displaySizeTurnsAndStretches() {
        assertEquals(1920 to 1080, MediaVideos.displaySize(1920, 1080, 0, 1f))
        assertEquals(1080 to 1920, MediaVideos.displaySize(1920, 1080, 90, 1f))
        assertEquals(1080 to 1920, MediaVideos.displaySize(1920, 1080, -90, 1f))
        assertEquals(1920 to 1080, MediaVideos.displaySize(1440, 1080, 0, 4f / 3f))
        assertEquals(0, MediaVideos.rotation(45))
        assertEquals(270, MediaVideos.rotation(630))
    }
    @Test fun postersAreSmallAndPreserveAspectWithoutUpscaling() {
        assertEquals(512 to 288, MediaVideos.posterSize(3840, 2160))
        assertEquals(288 to 512, MediaVideos.posterSize(1080, 1920))
        assertEquals(100 to 200, MediaVideos.posterSize(100, 200))
        assertEquals(1 to 512, MediaVideos.posterSize(1, 4096))
    }
}
