package io.wowgallery.wowgallery

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HostUpdateAbiTest {
    @Test fun splitCodesRoundTripForBothArmTargets() {
        for ((abi, installed) in listOf(HostUpdateAbi.ARM to 1007L, HostUpdateAbi.ARM64 to 2007L)) {
            assertEquals(7L, abi.baseCode(installed))
            assertEquals(installed + 1L, abi.upgradeCode(8, installed))
            assertNull(abi.upgradeCode(7, installed))
            assertNull(abi.upgradeCode(6, installed))
        }
    }

    @Test fun majorVersionCannotBeTruncatedIntoAnUpgrade() {
        val installed = (1L shl 32) + 2007
        assertNull(HostUpdateAbi.ARM64.upgradeCode(8, installed))
        assertEquals((1L shl 32) + 7, HostUpdateAbi.ARM64.baseCode(installed))
    }

    @Test fun invalidOrOversizedReleaseCodesAreRejectedBeforeApplyingOffset() {
        for (code in listOf(Int.MIN_VALUE, -1, 0, 2_100_000_001, Int.MAX_VALUE)) {
            assertNull(HostUpdateAbi.ARM.upgradeCode(code, 1007L))
        }
        assertEquals(2_100_002_000L, HostUpdateAbi.ARM64.upgradeCode(2_100_000_000, 2007L))
    }
}
