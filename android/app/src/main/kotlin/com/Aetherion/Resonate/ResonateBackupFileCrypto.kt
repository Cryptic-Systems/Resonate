package com.Aetherion.Resonate

import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.nio.charset.StandardCharsets
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Streaming AES-256-GCM file encryption for large portable recovery payloads.
 *
 * The binary header is: 8-byte magic/version, 16-byte PBKDF2 salt, 12-byte
 * GCM nonce, followed by ciphertext and the 16-byte authentication tag.
 * Header metadata and the logical payload path are authenticated as AAD.
 */
internal object ResonateBackupFileCrypto {
    private val MAGIC = "RSBKDB01".toByteArray(StandardCharsets.US_ASCII)
    private const val ITERATIONS = 600_000
    private const val SALT_BYTES = 16
    private const val NONCE_BYTES = 12
    private const val TAG_BYTES = 16
    private const val BUFFER_BYTES = 64 * 1024

    fun isEncrypted(input: InputStream): Boolean {
        val markSupported = input.markSupported()
        if (!markSupported) return false
        input.mark(MAGIC.size)
        val prefix = ByteArray(MAGIC.size)
        var offset = 0
        while (offset < prefix.size) {
            val count = input.read(prefix, offset, prefix.size - offset)
            if (count < 0) break
            offset += count
        }
        input.reset()
        return offset == MAGIC.size && prefix.contentEquals(MAGIC)
    }

    fun encryptFile(source: File, destination: File, passphrase: String, context: String) {
        require(source.isFile && source.length() > 0L) { "The database snapshot is missing or empty." }
        val salt = ByteArray(SALT_BYTES).also(SecureRandom()::nextBytes)
        val nonce = ByteArray(NONCE_BYTES).also(SecureRandom()::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(deriveKey(passphrase, salt), "AES"), GCMParameterSpec(128, nonce))
        cipher.updateAAD(associatedData(context, salt, nonce))
        try {
            FileInputStream(source).use { input ->
                FileOutputStream(destination).use { output ->
                    output.write(MAGIC)
                    output.write(salt)
                    output.write(nonce)
                    transformEncrypt(input, output, cipher)
                    output.fd.sync()
                }
            }
        } catch (error: Throwable) {
            destination.delete()
            throw error
        }
    }

    /**
     * Decrypts to a private staging file. GCM authentication is completed
     * before this method returns; callers must not activate/open the file
     * before successful return. Failed authentication deletes the staging file.
     */
    fun decryptFile(source: InputStream, destination: File, passphrase: String, context: String) {
        try {
            val magic = readExact(source, MAGIC.size)
            require(magic.contentEquals(MAGIC)) { "The progress database is not an encrypted Resonate payload." }
            val salt = readExact(source, SALT_BYTES)
            val nonce = readExact(source, NONCE_BYTES)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(deriveKey(passphrase, salt), "AES"), GCMParameterSpec(128, nonce))
            cipher.updateAAD(associatedData(context, salt, nonce))
            FileOutputStream(destination).use { output ->
                transformDecrypt(source, output, cipher)
                output.fd.sync()
            }
        } catch (error: Throwable) {
            destination.delete()
            throw error
        }
    }

    private fun transformEncrypt(input: InputStream, output: OutputStream, cipher: Cipher) {
        val buffer = ByteArray(BUFFER_BYTES)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count == 0) continue
            val encrypted = cipher.update(buffer, 0, count)
            if (encrypted != null && encrypted.isNotEmpty()) output.write(encrypted)
        }
        val finalBytes = cipher.doFinal()
        if (finalBytes.isNotEmpty()) output.write(finalBytes)
    }

    /** Retains the final GCM tag in bounded memory until doFinal authenticates it. */
    private fun transformDecrypt(input: InputStream, output: OutputStream, cipher: Cipher) {
        var tail = ByteArray(0)
        val buffer = ByteArray(BUFFER_BYTES)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count == 0) continue
            val combined = ByteArray(tail.size + count)
            System.arraycopy(tail, 0, combined, 0, tail.size)
            System.arraycopy(buffer, 0, combined, tail.size, count)
            val processLength = (combined.size - TAG_BYTES).coerceAtLeast(0)
            if (processLength > 0) {
                val plain = cipher.update(combined, 0, processLength)
                if (plain != null && plain.isNotEmpty()) output.write(plain)
            }
            tail = combined.copyOfRange(processLength, combined.size)
        }
        require(tail.size == TAG_BYTES) { "Encrypted progress database is truncated." }
        val finalBytes = cipher.doFinal(tail)
        if (finalBytes.isNotEmpty()) output.write(finalBytes)
    }

    internal fun deriveKey(passphrase: String, salt: ByteArray): ByteArray {
        require(passphrase.trim().length >= 12) { "A recovery passphrase of at least 12 characters is required." }
        val mac = Mac.getInstance("HmacSHA256")
        val passwordBytes = passphrase.toByteArray(StandardCharsets.UTF_8)
        mac.init(SecretKeySpec(passwordBytes, "HmacSHA256"))
        val firstInput = ByteArray(salt.size + 4)
        System.arraycopy(salt, 0, firstInput, 0, salt.size)
        firstInput[firstInput.lastIndex] = 1
        var u = mac.doFinal(firstInput)
        val result = u.copyOf()
        repeat(ITERATIONS - 1) {
            u = mac.doFinal(u)
            for (index in result.indices) result[index] = (result[index].toInt() xor u[index].toInt()).toByte()
        }
        passwordBytes.fill(0)
        u.fill(0)
        return result
    }

    private fun associatedData(context: String, salt: ByteArray, nonce: ByteArray): ByteArray {
        val prefix = "resonate-recovery-v1:$context:".toByteArray(StandardCharsets.UTF_8)
        return prefix + salt + nonce
    }

    private fun readExact(input: InputStream, length: Int): ByteArray {
        val bytes = ByteArray(length)
        var offset = 0
        while (offset < length) {
            val count = input.read(bytes, offset, length - offset)
            if (count < 0) throw IllegalArgumentException("Encrypted progress database is truncated.")
            offset += count
        }
        return bytes
    }
}
