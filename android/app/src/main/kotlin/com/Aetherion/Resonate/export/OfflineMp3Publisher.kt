package com.Aetherion.Resonate.export

import android.system.Os
import java.io.File
import java.io.RandomAccessFile

/**
 * Validates a complete temporary MP3 before publishing it with a same-directory
 * POSIX rename. Existing destination files are replaced only after validation.
 */
internal object OfflineMp3Publisher {
    data class PublishedFile(
        val file: File,
        val validation: OfflineMp3FileValidator.Result,
    )

    fun publish(
        temporaryFile: File,
        destinationFile: File,
        expectedSampleRate: Int,
        expectedBitrateKbps: Int,
        expectedPcmFrames: Long,
        rename: (source: String, destination: String) -> Unit = { source, destination ->
            Os.rename(source, destination)
        },
    ): PublishedFile {
        require(temporaryFile.isFile) { "Temporary MP3 output does not exist." }
        val destinationParent = destinationFile.parentFile
            ?: throw IllegalArgumentException("MP3 destination must have a parent directory.")
        require(destinationParent.isDirectory || destinationParent.mkdirs()) {
            "Could not create the MP3 destination directory."
        }
        require(temporaryFile.canonicalFile.parentFile == destinationParent.canonicalFile) {
            "Temporary and final MP3 files must be on the same filesystem directory."
        }
        require(temporaryFile.canonicalFile != destinationFile.canonicalFile) {
            "Temporary MP3 path must differ from the final destination."
        }

        val validation = OfflineMp3FileValidator.validate(
            temporaryFile,
            expectedSampleRate,
            expectedBitrateKbps,
            expectedPcmFrames,
        )
        RandomAccessFile(temporaryFile, "rw").use { it.fd.sync() }

        // POSIX rename within one directory atomically replaces an existing file.
        // No partially encoded output is ever exposed under the final filename.
        rename(temporaryFile.absolutePath, destinationFile.absolutePath)
        require(destinationFile.isFile && destinationFile.length() == validation.fileBytes) {
            "Published MP3 file could not be verified."
        }
        return PublishedFile(destinationFile, validation)
    }
}
