package io.wowgallery.wowgallery

import org.junit.Assert.*
import org.junit.Test

class SourceTextValidationTest {
    @Test fun weightedTextUsesOfficialParser() {
        assertEquals(280, SourceTextValidation.validate("汉".repeat(140))["length"])
        assertEquals(false, SourceTextValidation.validate("汉".repeat(141))["valid"])
        assertEquals(23, SourceTextValidation.validate("https://example.com/a-long-path")["length"])
        assertEquals(2, SourceTextValidation.validate("👩‍👩‍👧‍👦")["length"])
        assertEquals(2, SourceTextValidation.validate("🇨🇳")["length"])
        assertEquals(1, SourceTextValidation.validate("e\u0301")["length"])
        assertEquals(false, SourceTextValidation.validate("")["valid"])
    }
}
