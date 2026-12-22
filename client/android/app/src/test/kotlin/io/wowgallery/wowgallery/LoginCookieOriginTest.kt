package io.wowgallery.wowgallery

import org.junit.Assert.*
import org.junit.Test

class LoginCookieOriginTest {
    @Test fun acceptsGrantedHttpsOriginsFromDifferentPlugins() {
        for (origin in listOf("https://first.example", "https://www.second.example", "https://www.third.example/", "https://example.test:443")) {
            assertEquals(origin, LoginCookieOrigin.parse(origin))
        }
    }

    @Test fun rejectsNonOriginAndInsecureInputs() {
        for (value in listOf(null, "", "http://first.example", "file:///tmp/cookies", "https://", "https://first.example:8443", "https://user@first.example", "https://first.example/path", "https://first.example?token=fixture", "https://first.example#fragment", "https://first.example\\@evil.test")) {
            assertNull(value, LoginCookieOrigin.parse(value))
        }
    }
}
