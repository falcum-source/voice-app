package com.destinovacall.app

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
}
