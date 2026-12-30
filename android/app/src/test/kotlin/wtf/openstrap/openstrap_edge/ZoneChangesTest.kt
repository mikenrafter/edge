package wtf.openstrap.openstrap_edge

import io.flutter.plugin.common.EventChannel
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Test

/** One receiver per listener: a repeat replaces it, and cancelling removes it. */
class ZoneChangesTest {
    private val sent = mutableListOf<Any?>()
    private val sink = object : EventChannel.EventSink {
        override fun success(event: Any?) { sent.add(event) }
        override fun error(code: String?, message: String?, details: Any?) { sent.add(code) }
        override fun endOfStream() = Unit
    }

    @Test
    fun deliversToOneReceiverUntilCancelled() {
        val live = mutableListOf<() -> Unit>()
        var next = 0
        val changes = ZoneChanges(
            watch = { changed -> live.add(changed); { live.remove(changed) } },
            sample = { mapOf("n" to next++) },
        )
        changes.onListen(null, sink)
        changes.onListen(null, sink)
        assertEquals(1, live.size)
        live.single()()
        assertEquals(listOf<Any?>(mapOf("n" to 0)), sent)
        changes.onCancel(null)
        changes.onCancel(null)
        assertEquals(0, live.size)
    }

    @Test
    fun readsIdOffsetAndInstantTogether() {
        // 2026-10-25 01:00 UTC: Berlin goes back from UTC+2 to UTC+1.
        val change = 1792890000000L
        val berlin = TimeZone.getTimeZone("Europe/Berlin")
        for ((at, offset) in listOf(change - 1 to 120, change to 60)) {
            assertEquals(
                mapOf("zone" to "Europe/Berlin", "offsetMin" to offset, "atMs" to at),
                ZoneChanges.sampleOf(berlin, at),
            )
        }
    }
}
