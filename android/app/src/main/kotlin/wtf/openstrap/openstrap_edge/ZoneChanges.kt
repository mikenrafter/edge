package wtf.openstrap.openstrap_edge

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import java.util.TimeZone

/**
 * Reports a change of the phone's time zone while Dart listens. Dart side:
 * lib/platform/zone_watch.dart. The receiver lives as long as the listener, so it
 * wakes nothing: a change made while the app is stopped is caught at the next open.
 *
 * [watch] starts watching and returns how to stop.
 */
internal class ZoneChanges(
    private val watch: (() -> Unit) -> (() -> Unit),
    private val sample: () -> Map<String, Any>,
) : EventChannel.StreamHandler {
    private var stop: (() -> Unit)? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        stop = watch { events.success(sample()) }
    }

    override fun onCancel(arguments: Any?) {
        val current = stop
        stop = null
        current?.invoke()
    }

    companion object {
        private const val CHANNEL = "openstrap/zone_changes"

        fun register(engine: FlutterEngine, app: Context) {
            EventChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setStreamHandler(
                ZoneChanges(
                    watch = { changed ->
                        val receiver = object : BroadcastReceiver() {
                            override fun onReceive(context: Context, intent: Intent) = changed()
                        }
                        // Only the system can send this action, so no export flag is needed.
                        app.registerReceiver(receiver, IntentFilter(Intent.ACTION_TIMEZONE_CHANGED))
                        ({ app.unregisterReceiver(receiver) })
                    },
                    sample = { sampleOf(TimeZone.getDefault(), System.currentTimeMillis()) },
                ),
            )
        }

        /** Id and offset of one zone object, so they cannot belong to different zones. */
        fun sampleOf(zone: TimeZone, atMs: Long): Map<String, Any> = mapOf(
            "zone" to zone.id,
            "offsetMin" to zone.getOffset(atMs) / 60_000,
            "atMs" to atMs,
        )
    }
}
