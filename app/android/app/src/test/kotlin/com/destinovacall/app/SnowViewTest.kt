package com.destinovacall.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SnowViewTest {
    // A phone of 1080 by 2340 pixels at 2.625: 411.4 by 891.4 dp, which Dart rounds up.
    private fun covered(vararg shields: Float) = snowCovered(shields, 2.625f, 1080f, 2340f)

    @Test fun aStreamThatFillsTheScreenKeepsAllSnowOff() {
        assertTrue(covered(0f, 0f, 412f, 892f))
        assertTrue(covered(10f, 100f, 200f, 300f, 0f, 0f, 412f, 892f))
    }

    @Test fun theSnowStaysWhereItCanBeSeen() {
        assertFalse(covered())
        assertFalse(covered(0f, 0f, 412f, 891f))
        assertFalse(covered(0f, 1f, 412f, 892f))
        // Turned: Dart hasn't told where the stream is now.
        assertFalse(covered(0f, 0f, 892f, 412f))
        // Two that cover it only between them.
        assertFalse(covered(0f, 0f, 412f, 446f, 0f, 446f, 412f, 892f))
    }

    @Test fun mediumSnowComesThirtyTimesASecondOnEveryScreen() {
        for ((hz, refreshes) in listOf(60 to 2, 90 to 3, 120 to 4, 144 to 5)) {
            val refresh = 1000.0 / hz
            // Drawn between half a millisecond and 12 after the refresh, by a clock that only knows whole ones, and asked
            // for up to 1.5 after the wait.
            for (drawn in listOf(.5, 1.0, 3.0, 6.0, 9.0, 12.0)) for (over in listOf(0.0, .7, 1.5)) for (n in 0..50) {
                val at = n * refresh
                val now = Math.floor(at + drawn).toLong()
                val asked = Math.max(at + drawn, now + snowWait(now - Math.floor(at).toLong()) + over)
                val next = Math.floor(asked / refresh).toInt() + 1
                assertEquals("$hz Hz, drawn $drawn ms after the refresh, asked $over late", refreshes, next - n)
            }
        }
    }

    @Test fun aLateDrawingNeverAsksAtOnce() {
        assertEquals(16, snowWait(200))
        assertEquals(29, snowWait(-3))
    }
}
