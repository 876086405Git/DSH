package io.github.ccch1mneyyy.dsh_app.phone

import java.security.MessageDigest

/** Order-independent identity of the current signer set, not its rotation history. */
internal fun currentSignerDigest(signers: List<ByteArray>): String? {
    if (signers.isEmpty() || signers.any { it.isEmpty() }) return null
    fun digest(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)
        .joinToString("") { "%02x".format(java.util.Locale.ROOT, it.toInt() and 255) }
    return digest(signers.map(::digest).distinct().sorted().joinToString(":").toByteArray(Charsets.UTF_8))
}
