package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import android.Manifest.permission.*

class GalleryAccessTest {
    private fun access(sdk: Int, vararg granted: String) = galleryAccess(sdk) { it in granted }

    @Test fun oldDevicesUseStorageUntilIndependentMediaPermissionsExist() {
        assertEquals(GalleryAccess.None, access(26))
        assertEquals(GalleryAccess.Full, access(26, READ_EXTERNAL_STORAGE))
        assertEquals(GalleryAccess.Full, access(32, READ_EXTERNAL_STORAGE))
        assertEquals(GalleryAccess.None, access(33, READ_EXTERNAL_STORAGE))
        assertEquals(GalleryAccess.Full, access(33, READ_MEDIA_IMAGES))
        assertEquals(GalleryAccess.Full, access(33, READ_MEDIA_VIDEO))
    }

    @Test fun fullGrantsTakePrecedenceWhenTheSelectedFlagIsAlsoSet() {
        assertEquals(GalleryAccess.None, access(33, READ_MEDIA_VISUAL_USER_SELECTED))
        assertEquals(GalleryAccess.Selected, access(34, READ_MEDIA_VISUAL_USER_SELECTED))
        assertEquals(GalleryAccess.Selected, access(37, READ_MEDIA_VISUAL_USER_SELECTED))
        assertEquals(GalleryAccess.Full, access(37, READ_MEDIA_IMAGES, READ_MEDIA_VIDEO, READ_MEDIA_VISUAL_USER_SELECTED))
        assertEquals(GalleryAccess.None, access(37))
    }
}
