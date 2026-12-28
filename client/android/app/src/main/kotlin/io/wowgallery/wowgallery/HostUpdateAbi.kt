package io.wowgallery.wowgallery

/** Public metadata uses a base code. Android compares ABI-specific split codes.
 * Keep the full installed code so a nonzero versionCodeMajor cannot be lost. */
internal enum class HostUpdateAbi(val label: String, private val offset: Long) {
    ARM("armeabi-v7a", 1000L),
    ARM64("arm64-v8a", 2000L);

    fun baseCode(installed: Long): Long = installed - offset

    fun upgradeCode(code: Int, installed: Long): Long? {
        if (code !in 1..2_100_000_000) return null
        return (code + offset).takeIf { it > installed }
    }
}
