package io.wowgallery.wowgallery

import org.junit.Assert.*
import org.junit.Test

class WorkStartupTest {
    private var unlocked = false
    private var registrations = 0
    private var removals = 0
    private var unlockDuringRegistration = false
    private lateinit var signal: () -> Unit
    private val applied = mutableListOf<Int>()
    private val startup = WorkStartup(
        unlocked = { unlocked },
        listen = { notify ->
            registrations++
            signal = notify
            if (unlockDuringRegistration) unlocked = true
            val stop: () -> Unit = { removals++ }
            stop
        },
        applyHours = { applied.add(it) },
    )

    @Test fun unlockedRequestsRunImmediatelyWithoutAReceiver() {
        unlocked = true
        startup.request(3)
        startup.request(0)
        assertEquals(listOf(3, 0), applied)
        assertEquals(0, registrations)
    }

    @Test fun lockedRequestsCannotStartWorkAndTheLastCancellationWins() {
        startup.request(1)
        startup.request(0)
        signal()
        assertTrue(applied.isEmpty())
        assertEquals(1, registrations)
        assertEquals(0, removals)
        unlocked = true
        signal()
        signal()
        assertEquals(listOf(0), applied)
        assertEquals(1, removals)
    }

    @Test fun unlockDuringRegistrationDoesNotLoseTheRequest() {
        unlockDuringRegistration = true
        startup.request(6)
        assertEquals(listOf(6), applied)
        assertEquals(1, removals)
        signal()
        assertEquals(listOf(6), applied)
    }

    @Test fun freshRequestBeforeDelayedUnlockBroadcastSupersedesTheOldOne() {
        startup.request(1)
        unlocked = true
        startup.request(12)
        signal()
        assertEquals(listOf(12), applied)
        assertEquals(1, removals)
    }
}
