package io.wowgallery.wowgallery

import org.junit.Assert.assertEquals
import org.junit.Test

class DirectoryFileOrderTest {
    @Test fun sharedFilenameCasesHaveTheSameTotalOrderInBothDirections() {
        val lines = javaClass.getResourceAsStream("/natural_file_sort.tsv")!!.bufferedReader().readLines()
        val groups = lines.filter { !it.startsWith("#") && it.isNotEmpty() }
            .map { it.split('\t') }.groupBy { it[0] }
        for ((name, rows) in groups) {
            for (sort in listOf("natural", "natural_desc")) {
                val ordered = rows.reversed().sortedWith { a, b ->
                    DirectoryFileOrder.compare(a[2], a[1], b[2], b[1], sort)
                }
                val expected = if (sort == "natural") rows else rows.reversed()
                assertEquals("$name $sort", expected, ordered)
            }
        }
    }

    @Test fun oldFilenameOrderAndPagingArePreserved() {
        assertEquals(listOf("1.jpg", "10.jpg", "2.jpg"), listOf("2.jpg", "10.jpg", "1.jpg")
            .sortedWith { a, b -> DirectoryFileOrder.compare(a, a, b, b, "name") })
        val names = (1..125).map { "$it.jpg" }.reversed()
        val ordered = names.sortedWith { a, b -> DirectoryFileOrder.compare(a, a, b, b, "natural") }
        assertEquals((1..125).map { "$it.jpg" }, ordered.chunked(60).flatten())
        assertEquals(listOf("61.jpg", "62.jpg"), ordered.drop(60).take(2))
        assertEquals("125.jpg", ordered.last())
    }
}
