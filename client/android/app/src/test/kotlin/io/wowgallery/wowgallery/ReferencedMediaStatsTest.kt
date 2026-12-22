package io.wowgallery.wowgallery

import org.junit.Assert.assertEquals
import org.junit.Test

class ReferencedMediaStatsTest {
    @Test fun sourcesQueryOnlyTheirReferencesAndKeepUnknownSizes() {
        val reads = mutableListOf<String>()
        val sizes = mapOf("one" to 10L, "two" to 20L, "unrelated" to 99L)
        fun measure(uris: List<String>) = ReferencedMediaStats.measure(uris) { value ->
            reads.add(value)
            sizes[value]
        }
        assertEquals(10L, measure(listOf("one", "one"))["bytes"])
        assertEquals(20L, measure(listOf("two"))["bytes"])
        assertEquals(1, measure(listOf("missing"))["unknown"])
        assertEquals(listOf("one", "two", "missing"), reads)
    }
}
