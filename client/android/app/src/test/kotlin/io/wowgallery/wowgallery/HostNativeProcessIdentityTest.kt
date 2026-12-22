package io.wowgallery.wowgallery

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class HostNativeProcessIdentityTest {
    @Test(timeout = 10_000) fun processReadReturnsOnlyVersioned256BitLowercaseStamp() {
        val result = HostNativeProcessIdentity.read(null)
        assertEquals(setOf("schema", "stamp"), result.keys)
        assertEquals(1, result["schema"])
        assertTrue((result["stamp"] as String).matches(Regex("[0-9a-f]{64}")))
    }

    @Test(timeout = 10_000) fun repeatedReadsDoNotMintNewStamps() {
        val first = HostNativeProcessIdentity.read(null)["stamp"]
        repeat(100) { assertEquals(first, HostNativeProcessIdentity.read(null)["stamp"]) }
    }

    @Test(timeout = 10_000) fun concurrentReadersObserveOneProcessStamp() {
        val first = HostNativeProcessIdentity.read(null)["stamp"]
        val pool = Executors.newFixedThreadPool(8)
        try {
            val results = pool.invokeAll((1..64).map { Callable { HostNativeProcessIdentity.read(null)["stamp"] } }, 5, TimeUnit.SECONDS)
            for (result in results) assertEquals(first, result.get(5, TimeUnit.SECONDS))
        } finally {
            pool.shutdownNow()
            assertTrue(pool.awaitTermination(5, TimeUnit.SECONDS))
        }
    }

    @Test(expected = IllegalArgumentException::class, timeout = 10_000)
    fun requestsCannotSupplySeedsOrResetState() {
        HostNativeProcessIdentity.read(mapOf("reset" to true))
    }
}
