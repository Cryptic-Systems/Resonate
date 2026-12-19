package com.Aetherion.Resonate

import android.content.Context
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Stores the recovery passphrase only as AES-GCM ciphertext protected by an
 * Android Keystore key. The key is non-exportable and never enters backups.
 */
object BackupPassphraseVault {
    private const val KEY_ALIAS = "resonate_backup_passphrase_v1"
    private const val PREFS = "resonate_backup_vault"
    private const val VALUE_KEY = "encrypted_recovery_passphrase"

    @Synchronized
    private fun key(create: Boolean): SecretKey? {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = store.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null || !create) return existing
        val generator = KeyGenerator.getInstance("AES", "AndroidKeyStore")
        generator.init(
            android.security.keystore.KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                android.security.keystore.KeyProperties.PURPOSE_ENCRYPT or
                    android.security.keystore.KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(android.security.keystore.KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(android.security.keystore.KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        return generator.generateKey()
    }

    @Synchronized
    fun save(context: Context, passphrase: String) {
        require(passphrase.trim().length >= 12) {
            "Use a recovery passphrase of at least 12 characters."
        }
        val secret = key(create = true) ?: error("Android Keystore key is unavailable.")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secret)
        val ciphertext = cipher.doFinal(passphrase.toByteArray(Charsets.UTF_8))
        val packed = cipher.iv + ciphertext
        val saved = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(VALUE_KEY, Base64.encodeToString(packed, Base64.NO_WRAP))
            .commit()
        check(saved) { "Could not persist the encrypted recovery passphrase." }
    }

    @Synchronized
    fun load(context: Context): String? {
        val packedValue = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(VALUE_KEY, null) ?: return null
        val packed = Base64.decode(packedValue, Base64.NO_WRAP)
        require(packed.size > 12) { "Stored recovery passphrase is corrupt." }
        val secret = key(create = false) ?: return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            secret,
            GCMParameterSpec(128, packed.copyOfRange(0, 12)),
        )
        return cipher.doFinal(packed.copyOfRange(12, packed.size)).toString(Charsets.UTF_8)
    }

    @Synchronized
    fun clear(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(VALUE_KEY)
            .commit()
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (store.containsAlias(KEY_ALIAS)) store.deleteEntry(KEY_ALIAS)
    }
}
