package com.destinovacall.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceServiceTest {
    private val starts = ServiceStarts()
    private val heard = mutableListOf<String>()
    private fun ask(name: String, coming: Boolean = true) =
        starts.asked(coming) { heard += "$name ${it?.message ?: "started"}" }

    @Test fun aStartIsAnsweredOnceItIsInTheForeground() {
        ask("one")
        assertTrue(heard.isEmpty())
        assertFalse(starts.arrived(null))
        starts.answer(Exception("too late"))
        assertEquals(listOf("one started"), heard)
        assertTrue(starts.mayStop())
    }

    @Test fun theAppHearsWhyAndroidRefused() {
        ask("one")
        assertFalse(starts.arrived(Exception("in the background")))
        assertEquals(listOf("one in the background"), heard)
        ask("two")
        starts.arrived(null)
        assertEquals("two started", heard.last())
    }

    // Stopping it before it's in the foreground would crash the app.
    @Test fun hangingUpWaitsForAStartThatTookTooLong() {
        ask("one")
        starts.answer(Exception("too late"))
        assertFalse(starts.mayStop())
        assertTrue(starts.arrived(null))
        assertEquals(listOf("one too late"), heard)
        assertTrue(starts.mayStop())
    }

    @Test fun theNextCallIsNotStoppedWithALateOne() {
        ask("one")
        starts.answer(Exception("too late"))
        assertFalse(starts.mayStop())
        ask("two")
        assertFalse(starts.arrived(null))
        assertFalse(starts.mayStop())
        assertTrue(starts.arrived(null))
        assertEquals(listOf("one too late", "two started"), heard)
    }

    // Android can leave a start out without an error. Waiting for it would keep the next call's service on for good.
    @Test fun aStartAndroidLeavesOutIsNotWaitedFor() {
        ask("one", coming = false)
        assertEquals(listOf("one Android didn't start the voice service"), heard)
        assertTrue(starts.mayStop())
        ask("two")
        assertFalse(starts.arrived(null))
        assertTrue(starts.mayStop())
    }
}
