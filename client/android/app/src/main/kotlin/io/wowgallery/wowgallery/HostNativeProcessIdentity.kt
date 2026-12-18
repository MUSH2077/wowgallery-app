package io.wowgallery.wowgallery

import java.security.SecureRandom

/** Process-local comparison evidence, independent of Activity/engine/isolate owners. */
internal object HostNativeProcessIdentity {
    private val stamp = ByteArray(32).also { SecureRandom().nextBytes(it) }
        .joinToString("") { "%02x".format(it.toInt() and 255) }

    fun read(arguments: Any?): Map<String, Any> {
        require(arguments == null) { "Process identity accepts no arguments" }
        return mapOf("schema" to 1, "stamp" to stamp)
    }
}
