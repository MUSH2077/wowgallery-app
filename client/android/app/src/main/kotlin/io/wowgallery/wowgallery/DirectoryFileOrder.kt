package io.wowgallery.wowgallery

/** Matches collection 1.19.1 compareAsciiLowerCaseNatural (UTF-16, ASCII digits/case).
 * Numeric runs compare by significant length/digits, then leading-zero count.
 * No numeric parsing, locale collation, file reads, or directory recursion.
 */
object DirectoryFileOrder {
    fun compare(name: String, id: String, otherName: String, otherId: String, sort: String): Int {
        val order = if (sort == "natural" || sort == "natural_desc") natural(name, otherName)
            else name.compareTo(otherName)
        val stable = if (order != 0) order else id.compareTo(otherId)
        return if (sort == "natural_desc" || sort == "name_desc") -stable else stable
    }

    private fun digit(c: Char) = c in '0'..'9'
    private fun fold(c: Char) = if (c in 'A'..'Z') c + 32 else c

    private fun natural(a: String, b: String): Int {
        var i = 0
        var j = 0
        var caseTie = 0
        while (i < a.length && j < b.length) {
            if (digit(a[i]) && digit(b[j])) {
                val startA = i
                val startB = j
                while (i < a.length && a[i] == '0') i++
                while (j < b.length && b[j] == '0') j++
                val significantA = i
                val significantB = j
                while (i < a.length && digit(a[i])) i++
                while (j < b.length && digit(b[j])) j++
                val lengthOrder = (i - significantA).compareTo(j - significantB)
                if (lengthOrder != 0) return lengthOrder
                for (offset in 0 until i - significantA) {
                    val order = a[significantA + offset].compareTo(b[significantB + offset])
                    if (order != 0) return order
                }
                val zeroOrder = (significantA - startA).compareTo(significantB - startB)
                if (zeroOrder != 0) return zeroOrder
            } else {
                val order = fold(a[i]).compareTo(fold(b[j]))
                if (order != 0) return order
                if (caseTie == 0) caseTie = a[i].compareTo(b[j])
                i++
                j++
            }
        }
        return if (i < a.length) 1 else if (j < b.length) -1 else caseTie
    }
}
