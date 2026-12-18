package io.wowgallery.wowgallery

/** Only supplied references are queried. This does not enumerate app-owned media. */
object ReferencedMediaStats {
    fun measure(uris: List<String>, sizeOf: (String) -> Long?): Map<String, Any> {
        var bytes = 0L
        var unknown = 0
        val distinct = uris.distinct()
        for (uri in distinct) {
            try {
                val size = sizeOf(uri)
                if (size == null || size < 0) unknown++ else bytes = Math.addExact(bytes, size)
            } catch (_: Exception) { unknown++ }
        }
        return mapOf("bytes" to bytes, "unknown" to unknown, "files" to distinct.size)
    }
}
