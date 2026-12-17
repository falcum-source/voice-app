package com.destinovacall.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AudioRoutesTest {
    @Test
    fun hiddenBluetoothAddressesCannotPairUnrelatedPorts() {
        for (address in listOf(null, "", " ", "02:00:00:00:00:00", "00:00:00:00:00:00")) {
            assertNull(bluetoothAddress(address))
        }
    }

    @Test
    fun explicitHeadsetAddressSurvivesPortChanges() {
        val route = "02:00:00:00:00:12"
        assertEquals(route, bluetoothAddress(route))
    }
}
