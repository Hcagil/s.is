package com.esd.sis

import java.io.File

/** The camera's cache folder: emptied at a start of the app and by a wipe of the admin panels, except the photo still in use. */
internal object CaptureFolder {
    fun clean(dir: File, keep: File?) {
        dir.listFiles()?.forEach { file ->
            if (file.isFile && file.absolutePath != keep?.absolutePath) {
                file.delete()
            }
        }
    }
}
