package com.destinovacall.app

import com.google.protobuf.ByteString
import com.google.protobuf.CodedInputStream
import com.google.protobuf.WireFormat
import java.io.IOException
import java.io.InputStream

// ApplicationExitInfo on Android 12+. Field numbers from AOSP system/core/debuggerd/proto/tombstone.proto.
// Keep the faulting thread, not printable fragments of memory, logs or other threads.
internal object NativeCrash {
    private const val MAX_BYTES = 4 * 1024 * 1024

    fun read(stream: InputStream): String? {
        val input = CodedInputStream.newInstance(stream).apply { setSizeLimit(MAX_BYTES) }
        var tid = 0
        var signal = ""
        var abort = ""
        var cause = ""
        val threads = mutableMapOf<Int, ByteString>()
        try {
            input.fields { field ->
                when (field) {
                    6 -> tid = readUInt32()
                    10 -> signal = signalName(readBytes())
                    14 -> abort = readString().take(1024)
                    15 -> readBytes().newCodedInput().fields { n ->
                        if (n == 1) cause = readString().take(512) else return@fields false
                        true
                    }
                    16 -> {
                        // Map entries can come before tid and in any thread order.
                        var key = 0
                        var thread: ByteString? = null
                        readBytes().newCodedInput().fields { n ->
                            when (n) {
                                1 -> key = readUInt32()
                                2 -> thread = readBytes()
                                else -> return@fields false
                            }
                            true
                        }
                        if (key > 0 && (tid == 0 || key == tid)) thread?.let { threads[key] = it }
                    }
                    else -> return@fields false
                }
                true
            }
        } catch (_: IOException) {
            // A truncated or oversized record can still have a signal and a complete stack.
        }
        return buildString {
            if (signal.isNotBlank()) appendLine(signal)
            if (abort.isNotBlank()) appendLine("Abort: $abort")
            if (cause.isNotBlank()) appendLine("Cause: $cause")
            val thread = threads[tid] ?: return@buildString
            var name = ""
            val frames = mutableListOf<String>()
            try {
                thread.newCodedInput().fields { field ->
                    when (field) {
                        2 -> name = readString().take(128)
                        4 -> if (frames.size < 48) frames.add(frame(readBytes())) else return@fields false
                        else -> return@fields false
                    }
                    true
                }
            } catch (_: IOException) {
                // Keep any complete frames.
            }
            appendLine("Thread $tid $name")
            frames.forEachIndexed { index, text -> appendLine("#$index $text") }
        }.trim().ifEmpty { null }
    }

    private fun signalName(data: ByteString): String {
        var number = 0
        var name = ""
        var code = ""
        data.newCodedInput().fields { field ->
            when (field) {
                1 -> number = readInt32()
                2 -> name = readString().take(64)
                4 -> code = readString().take(64)
                else -> return@fields false
            }
            true
        }
        return "Signal $number $name $code".trim()
    }

    private fun frame(data: ByteString): String {
        var pc = 0L
        var file = "?"
        var function = ""
        var offset = 0L
        var buildId = ""
        data.newCodedInput().fields { field ->
            when (field) {
                1 -> pc = readUInt64()
                4 -> function = readString().take(160)
                5 -> offset = readUInt64()
                6 -> file = readString().substringAfterLast('/').take(100)
                8 -> buildId = readString().take(64)
                else -> return@fields false
            }
            true
        }
        return buildString {
            append("pc ${pc.toString(16)} $file")
            if (function.isNotEmpty()) append(" ($function+$offset)")
            if (buildId.isNotEmpty()) append(" [$buildId]")
        }
    }

    private inline fun CodedInputStream.fields(consume: CodedInputStream.(Int) -> Boolean) {
        while (true) {
            val tag = readTag()
            if (tag == 0) return
            if (!consume(WireFormat.getTagFieldNumber(tag)) && !skipField(tag)) return
        }
    }
}
