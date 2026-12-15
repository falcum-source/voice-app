package com.destinovacall.app

import com.google.protobuf.CodedOutputStream
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream

class NativeCrashTest {
    private fun proto(write: CodedOutputStream.() -> Unit): ByteArray {
        val bytes = ByteArrayOutputStream()
        CodedOutputStream.newInstance(bytes).apply(write).flush()
        return bytes.toByteArray()
    }

    private fun thread(tid: Int, name: String) = proto {
        writeUInt32(1, tid)
        writeByteArray(2, proto {
            writeString(2, name)
            writeByteArray(4, proto {
                writeUInt64(1, 0xabcdef)
                writeString(4, "render")
                writeUInt64(5, 37)
                writeString(6, "/data/app/some-install/lib/arm64/libexample.so")
                writeString(8, "ff11")
            })
            writeByteArray(5, proto { writeString(4, "private memory") })
        })
    }

    @Test fun findsFaultingThreadEvenWhenEntriesComeFirst() {
        val bytes = proto {
            writeString(2, "Redmi/blue_global")
            writeByteArray(16, thread(42, "unrelated"))
            writeByteArray(16, thread(97, "worker"))
            writeUInt32(6, 97)
            writeByteArray(10, proto {
                writeInt32(1, 11)
                writeString(2, "SIGSEGV")
                writeString(4, "SEGV_MAPERR")
            })
            writeByteArray(15, proto { writeString(1, "invalid address") })
            writeByteArray(18, proto { writeString(1, "private logs") })
        }
        assertEquals(
            "Signal 11 SIGSEGV SEGV_MAPERR\nCause: invalid address\nThread 97 worker\n#0 pc abcdef libexample.so (render+37) [ff11]",
            NativeCrash.read(bytes.inputStream())
        )
    }

    @Test fun preservesEvidenceFromTruncatedTrace() {
        val bytes = proto {
            writeUInt32(6, 9)
            writeString(14, "assertion failed")
            writeByteArray(16, thread(9, "worker"))
            writeByteArray(16, thread(10, "other"))
        }
        val trace = NativeCrash.read(bytes.copyOf(bytes.size - 8).inputStream())!!
        assertTrue(trace.startsWith("Abort: assertion failed\nThread 9 worker"))
        assertTrue(trace.contains("libexample.so"))
    }

    @Test fun skipsUnavailableOrInvalidData() {
        assertNull(NativeCrash.read(byteArrayOf().inputStream()))
        assertNull(NativeCrash.read(byteArrayOf(0x52, 0x7f, 0x01).inputStream()))
        assertNull(NativeCrash.read(proto { writeByteArray(16, thread(19, "other")) }.inputStream()))
    }

    @Test fun limitsOversizedInput() {
        val stream = proto {
            writeString(14, "assertion failed")
            writeByteArray(16, ByteArray(5 * 1024 * 1024))
        }.inputStream()
        assertEquals("Abort: assertion failed", NativeCrash.read(stream))
        assertTrue(stream.available() > 0)
    }
}
