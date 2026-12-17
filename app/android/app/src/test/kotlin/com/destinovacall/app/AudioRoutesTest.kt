package com.destinovacall.app

import android.media.AudioDeviceInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioRoutesTest {
    @Test
    fun activeMediaRouteBeatsConnectedHeadsets() {
        val speaker = AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
        val buds = AudioDeviceInfo.TYPE_BLUETOOTH_A2DP
        val wired = AudioDeviceInfo.TYPE_WIRED_HEADPHONES
        val attached = listOf(buds, wired, speaker)
        assertEquals(speaker, mediaOutput(listOf(speaker), attached) { it })
        assertEquals(wired, mediaOutput(listOf(wired), attached) { it })
        assertEquals(speaker, mediaOutput(listOf(buds, speaker), attached) { it })
        assertEquals(buds, mediaOutput(emptyList(), attached) { it })
        assertEquals(wired, mediaOutput(emptyList(), listOf(AudioDeviceInfo.TYPE_BLUETOOTH_SCO, wired)) { it })
        assertNull(mediaOutput(emptyList(), listOf(speaker)) { it })
    }

    @Test
    fun bluetoothLoudspeakersNeedEchoProtection() {
        assertTrue(isHeadphoneOutput(AudioDeviceInfo.TYPE_BLE_HEADSET))
        assertTrue(isHeadphoneOutput(AudioDeviceInfo.TYPE_USB_HEADSET))
        assertFalse(isHeadphoneOutput(AudioDeviceInfo.TYPE_BLE_SPEAKER))
        assertFalse(isHeadphoneOutput(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER))
        assertFalse(isHeadphoneOutput(AudioDeviceInfo.TYPE_UNKNOWN))
    }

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
