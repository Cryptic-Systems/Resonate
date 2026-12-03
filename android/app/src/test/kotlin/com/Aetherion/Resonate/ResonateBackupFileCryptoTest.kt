package com.Aetherion.Resonate

import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.Random
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ResonateBackupFileCryptoTest {
    @get:Rule
    val temporaryFolder = TemporaryFolder()

    private val passphrase = "correct horse battery staple"
    private val context = "Progress/resonate_library.db"

    @Test
    fun pbkdf2MatchesUtf8Sha256PortableFormatVector() {
        val salt = ByteArray(16) { it.toByte() }
        val expected = "ef177144eec9420cbc1093d2a8b344a92bc506d0d4ec9c028dd19f8324d8c1e6"
            .chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        assertArrayEquals(
            expected,
            ResonateBackupFileCrypto.deriveKey("correct horse battery staple", salt),
        )
    }

    @Test
    fun streamsLargePayloadAndAuthenticatesBeforeSuccess() {
        val original = ByteArray(3 * 1024 * 1024 + 137).also { Random(42).nextBytes(it) }
        val plain = File(temporaryFolder.root, "library.db")
        val encrypted = File(temporaryFolder.root, "library.db.enc")
        val restored = File(temporaryFolder.root, "restored.db")
        plain.writeBytes(original)

        ResonateBackupFileCrypto.encryptFile(plain, encrypted, passphrase, context)
        assertTrue(BufferedInputStream(FileInputStream(encrypted)).use {
            ResonateBackupFileCrypto.isEncrypted(it)
        })
        ResonateBackupFileCrypto.decryptFile(
            BufferedInputStream(FileInputStream(encrypted)), restored, passphrase, context,
        )
        assertArrayEquals(original, restored.readBytes())
    }

    @Test
    fun wrongPassphraseAndTamperingNeverLeaveStagedPlaintext() {
        val plain = File(temporaryFolder.root, "library.db")
        val encrypted = File(temporaryFolder.root, "library.db.enc")
        val restored = File(temporaryFolder.root, "restored.db")
        plain.writeBytes(ByteArray(96 * 1024 + 9) { (it % 251).toByte() })
        ResonateBackupFileCrypto.encryptFile(plain, encrypted, passphrase, context)

        try {
            ResonateBackupFileCrypto.decryptFile(
                BufferedInputStream(FileInputStream(encrypted)), restored,
                "a completely different recovery passphrase", context,
            )
            throw AssertionError("Wrong passphrase unexpectedly authenticated.")
        } catch (_: Exception) {
            assertFalse(restored.exists() && restored.length() > 0L)
        }

        val corrupted = File(temporaryFolder.root, "corrupted.enc")
        val bytes = encrypted.readBytes()
        bytes[bytes.lastIndex] = (bytes.last().toInt() xor 0x40).toByte()
        corrupted.writeBytes(bytes)
        try {
            ResonateBackupFileCrypto.decryptFile(
                BufferedInputStream(FileInputStream(corrupted)), restored, passphrase, context,
            )
            throw AssertionError("Tampered ciphertext unexpectedly authenticated.")
        } catch (_: Exception) {
            assertFalse(restored.exists() && restored.length() > 0L)
        }
    }

    @Test
    fun authenticatedContextCannotBeChanged() {
        val plain = File(temporaryFolder.root, "library.db")
        val encrypted = File(temporaryFolder.root, "library.db.enc")
        val restored = File(temporaryFolder.root, "restored.db")
        plain.writeText("SQLite snapshot fixture")
        ResonateBackupFileCrypto.encryptFile(plain, encrypted, passphrase, context)

        try {
            ResonateBackupFileCrypto.decryptFile(
                BufferedInputStream(FileInputStream(encrypted)), restored, passphrase,
                "Progress/another_database.db",
            )
            throw AssertionError("A substituted logical file unexpectedly authenticated.")
        } catch (_: Exception) {
            assertFalse(restored.exists() && restored.length() > 0L)
        }
    }
}
