package com.Aetherion.Resonate

import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Streaming AES-256-GCM file encryption for large portable recovery payloads.
 *
 * Binary header: 8-byte magic/version, 16-byte PBKDF2 salt, 12-byte GCM nonce,
 * then ciphertext and a 16-byte authentication tag. Header metadata and the
 * logical payload path are authenticated as GCM additional authenticated data.
 *
 * Decryption uses a bounded-memory authentication pass followed by a separate
 * AES-CTR pass. No unauthenticated plaintext is written, and large ciphertext
 * is never buffered in memory by a provider's GCM implementation.
 */
internal object ResonateBackupFileCrypto {
    private val MAGIC = "RSBKDB01".toByteArray(StandardCharsets.US_ASCII)
    private const val ITERATIONS = 600_000
    private const val SALT_BYTES = 16
    private const val NONCE_BYTES = 12
    private const val TAG_BYTES = 16
    private const val HEADER_BYTES = 8 + SALT_BYTES + NONCE_BYTES
    private const val BUFFER_BYTES = 64 * 1024
    private val GHASH_R = byteArrayOf(0xe1.toByte(), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

    fun isEncrypted(input: InputStream): Boolean {
        if (!input.markSupported()) return false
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
        val keyBytes = deriveKey(passphrase, salt)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(keyBytes, "AES"), GCMParameterSpec(128, nonce))
            cipher.updateAAD(associatedData(context, salt, nonce))
            FileInputStream(source).use { input ->
                FileOutputStream(destination).use { output ->
                    output.write(MAGIC)
                    output.write(salt)
                    output.write(nonce)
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
                    output.fd.sync()
                }
            }
        } catch (error: Throwable) {
            destination.delete()
            throw error
        } finally {
            keyBytes.fill(0)
        }
    }

    /**
     * Authenticates the entire source in a bounded-memory first pass. Only
     * after the tag matches does a second pass stream plaintext to a private
     * staging file. The caller may open/activate that file only on success.
     */
    fun decryptFile(source: File, destination: File, passphrase: String, context: String) {
        try {
            require(source.isFile && source.length() >= (HEADER_BYTES + TAG_BYTES)) {
                "Encrypted progress database is truncated."
            }
            val header = FileInputStream(source).use { input ->
                require(readExact(input, MAGIC.size).contentEquals(MAGIC)) {
                    "The progress database is not an encrypted Resonate payload."
                }
                Pair(readExact(input, SALT_BYTES), readExact(input, NONCE_BYTES))
            }
            val salt = header.first
            val nonce = header.second
            val keyBytes = deriveKey(passphrase, salt)
            try {
                verifyTag(source, keyBytes, salt, nonce, context)
                decryptCtr(source, destination, keyBytes, nonce)
            } finally {
                keyBytes.fill(0)
            }
        } catch (error: Throwable) {
            destination.delete()
            throw error
        }
    }

    internal fun deriveKey(passphrase: String, salt: ByteArray): ByteArray {
        require(passphrase.trim().length >= 12) { "A recovery passphrase of at least 12 characters is required." }
        require(salt.size == SALT_BYTES)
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
        firstInput.fill(0)
        u.fill(0)
        return result
    }

    /**
     * Creates the portable JSON envelope used by Dart's ResonateBackupCrypto.
     * Envelope fields, KDF, nonce size and AAD are kept byte-for-byte compatible.
     */
    fun encryptJsonPayload(plaintext: ByteArray, passphrase: String, context: String): org.json.JSONObject {
        require(context.isNotBlank()) { "Backup payload context is required." }
        val salt = ByteArray(SALT_BYTES).also(SecureRandom()::nextBytes)
        val nonce = ByteArray(NONCE_BYTES).also(SecureRandom()::nextBytes)
        val key = deriveKey(passphrase, salt)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
            cipher.updateAAD("resonate-recovery-v1:$context".toByteArray(StandardCharsets.UTF_8))
            val sealed = cipher.doFinal(plaintext)
            val ciphertext = sealed.copyOfRange(0, sealed.size - TAG_BYTES)
            val tag = sealed.copyOfRange(sealed.size - TAG_BYTES, sealed.size)
            return org.json.JSONObject()
                .put("format", "resonate_encrypted_payload")
                .put("version", 1)
                .put("algorithm", "AES-256-GCM")
                .put("kdf", "PBKDF2-HMAC-SHA256")
                .put("iterations", ITERATIONS)
                .put("salt", android.util.Base64.encodeToString(salt, android.util.Base64.NO_WRAP))
                .put("nonce", android.util.Base64.encodeToString(nonce, android.util.Base64.NO_WRAP))
                .put("mac", android.util.Base64.encodeToString(tag, android.util.Base64.NO_WRAP))
                .put("ciphertext", android.util.Base64.encodeToString(ciphertext, android.util.Base64.NO_WRAP))
        } finally {
            key.fill(0)
            salt.fill(0)
            nonce.fill(0)
        }
    }

    /**
     * Decrypts a small JSON envelope produced by Dart's ResonateBackupCrypto.
     * The exact AAD and PBKDF2 parameters are shared with the portable format.
     */
    fun decryptJsonPayload(envelope: org.json.JSONObject, passphrase: String, context: String): ByteArray {
        require(envelope.optString("format") == "resonate_encrypted_payload" &&
            envelope.optInt("version") == 1 &&
            envelope.optString("algorithm") == "AES-256-GCM" &&
            envelope.optString("kdf") == "PBKDF2-HMAC-SHA256" &&
            envelope.optInt("iterations") == ITERATIONS) {
            "Encrypted backup payload format is unsupported."
        }
        val salt = android.util.Base64.decode(envelope.getString("salt"), android.util.Base64.DEFAULT)
        val nonce = android.util.Base64.decode(envelope.getString("nonce"), android.util.Base64.DEFAULT)
        val tag = android.util.Base64.decode(envelope.getString("mac"), android.util.Base64.DEFAULT)
        val ciphertext = android.util.Base64.decode(envelope.getString("ciphertext"), android.util.Base64.DEFAULT)
        require(salt.size == SALT_BYTES && nonce.size == NONCE_BYTES && tag.size == TAG_BYTES) {
            "Encrypted backup payload metadata is malformed."
        }
        val key = deriveKey(passphrase, salt)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
            cipher.updateAAD("resonate-recovery-v1:$context".toByteArray(StandardCharsets.UTF_8))
            return cipher.doFinal(ciphertext + tag)
        } finally {
            key.fill(0)
            salt.fill(0)
            nonce.fill(0)
            tag.fill(0)
        }
    }

    private fun verifyTag(source: File, key: ByteArray, salt: ByteArray, nonce: ByteArray, context: String) {
        val aes = Cipher.getInstance("AES/ECB/NoPadding")
        aes.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"))
        val h = aes.doFinal(ByteArray(16))
        val j0 = nonce + byteArrayOf(0, 0, 0, 1)
        val ghash = GHash(h)
        val aad = associatedData(context, salt, nonce)
        ghash.update(aad, 0, aad.size)
        ghash.padBlock()

        val ciphertextLength = source.length() - HEADER_BYTES - TAG_BYTES
        require(ciphertextLength >= 0L) { "Encrypted progress database is truncated." }
        FileInputStream(source).use { raw ->
            val input = BufferedInputStream(raw)
            skipExact(input, HEADER_BYTES.toLong())
            var remaining = ciphertextLength
            val buffer = ByteArray(BUFFER_BYTES)
            while (remaining > 0L) {
                val wanted = minOf(buffer.size.toLong(), remaining).toInt()
                val count = input.read(buffer, 0, wanted)
                if (count < 0) throw IllegalArgumentException("Encrypted progress database is truncated.")
                if (count == 0) continue
                ghash.update(buffer, 0, count)
                remaining -= count
            }
            ghash.padBlock()
            val lengths = ByteBuffer.allocate(16).order(ByteOrder.BIG_ENDIAN)
                .putLong(aad.size.toLong() * 8L)
                .putLong(ciphertextLength * 8L)
                .array()
            ghash.update(lengths, 0, lengths.size)
            val expectedTag = aes.doFinal(j0).let { mask ->
                val digest = ghash.digest()
                ByteArray(TAG_BYTES) { index -> (mask[index].toInt() xor digest[index].toInt()).toByte() }
            }
            val actualTag = readExact(input, TAG_BYTES)
            require(MessageDigest.isEqual(expectedTag, actualTag)) {
                "Could not authenticate this backup. Check the recovery passphrase or file integrity."
            }
            require(input.read() == -1) { "Encrypted progress database contains trailing data." }
        }
        h.fill(0)
    }

    private fun decryptCtr(source: File, destination: File, key: ByteArray, nonce: ByteArray) {
        val aes = Cipher.getInstance("AES/ECB/NoPadding")
        aes.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"))
        val counter = nonce + byteArrayOf(0, 0, 0, 1)
        val ciphertextLength = source.length() - HEADER_BYTES - TAG_BYTES
        var streamBlock = ByteArray(0)
        var streamOffset = 16
        try {
            FileInputStream(source).use { raw ->
                val input = BufferedInputStream(raw)
                skipExact(input, HEADER_BYTES.toLong())
                FileOutputStream(destination).use { output ->
                    val buffer = ByteArray(BUFFER_BYTES)
                    var remaining = ciphertextLength
                    while (remaining > 0L) {
                        val wanted = minOf(buffer.size.toLong(), remaining).toInt()
                        val count = input.read(buffer, 0, wanted)
                        if (count < 0) throw IllegalArgumentException("Encrypted progress database is truncated.")
                        if (count == 0) continue
                        for (index in 0 until count) {
                            if (streamOffset == 16) {
                                incrementCounter(counter)
                                streamBlock = aes.doFinal(counter)
                                streamOffset = 0
                            }
                            buffer[index] = (buffer[index].toInt() xor streamBlock[streamOffset].toInt()).toByte()
                            streamOffset++
                        }
                        output.write(buffer, 0, count)
                        remaining -= count
                    }
                    output.fd.sync()
                }
            }
        } catch (error: Throwable) {
            destination.delete()
            throw error
        } finally {
            counter.fill(0)
            streamBlock.fill(0)
        }
    }

    private class GHash(h: ByteArray) {
        private val state = ByteArray(16)
        private val pending = ByteArray(16)
        private var pendingSize = 0
        // A byte-position lookup table reduces each GHASH block from 128
        // bit-serial field steps to 16 table lookups and bounded XOR work.
        private val table: Array<Array<ByteArray>> = Array(16) { position ->
            Array(256) { value ->
                val basis = ByteArray(16)
                basis[position] = value.toByte()
                multiplySlow(basis, h)
            }
        }

        fun update(bytes: ByteArray, offset: Int, length: Int) {
            var position = offset
            var remaining = length
            while (remaining > 0) {
                val count = minOf(16 - pendingSize, remaining)
                System.arraycopy(bytes, position, pending, pendingSize, count)
                pendingSize += count
                position += count
                remaining -= count
                if (pendingSize == 16) {
                    process(pending)
                    pending.fill(0)
                    pendingSize = 0
                }
            }
        }

        fun padBlock() {
            if (pendingSize == 0) return
            for (index in pendingSize until 16) pending[index] = 0
            process(pending)
            pending.fill(0)
            pendingSize = 0
        }

        fun digest(): ByteArray = state.copyOf()

        private fun process(block: ByteArray) {
            val product = ByteArray(16)
            for (position in 0 until 16) {
                val value = (state[position].toInt() xor block[position].toInt()) and 0xff
                val contribution = table[position][value]
                for (index in 0 until 16) {
                    product[index] = (product[index].toInt() xor contribution[index].toInt()).toByte()
                }
            }
            System.arraycopy(product, 0, state, 0, 16)
            product.fill(0)
        }
    }

    /** NIST SP 800-38D multiplication in GF(2^128), with the GCM reduction polynomial. */
    private fun multiplySlow(x: ByteArray, y: ByteArray): ByteArray {
        val z = ByteArray(16)
        val v = y.copyOf()
        for (bit in 0 until 128) {
            if ((x[bit / 8].toInt() and (1 shl (7 - (bit % 8)))) != 0) {
                for (index in 0 until 16) z[index] = (z[index].toInt() xor v[index].toInt()).toByte()
            }
            val leastBitSet = (v[15].toInt() and 1) != 0
            for (index in 15 downTo 0) {
                val carry = if (index > 0) (v[index - 1].toInt() and 1) shl 7 else 0
                v[index] = ((v[index].toInt() and 0xff) ushr 1 or carry).toByte()
            }
            if (leastBitSet) {
                for (index in 0 until 16) v[index] = (v[index].toInt() xor GHASH_R[index].toInt()).toByte()
            }
        }
        v.fill(0)
        return z
    }

    private fun incrementCounter(counter: ByteArray) {
        for (index in 15 downTo 12) {
            counter[index] = (counter[index] + 1).toByte()
            if (counter[index].toInt() != 0) break
        }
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

    private fun skipExact(input: InputStream, length: Long) {
        var remaining = length
        while (remaining > 0L) {
            val skipped = input.skip(remaining)
            if (skipped > 0L) {
                remaining -= skipped
            } else {
                if (input.read() < 0) throw IllegalArgumentException("Encrypted progress database is truncated.")
                remaining--
            }
        }
    }
}
