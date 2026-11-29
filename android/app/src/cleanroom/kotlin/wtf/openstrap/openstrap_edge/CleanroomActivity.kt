package wtf.openstrap.openstrap_edge

import android.content.Context
import com.github.dart_lang.jni_flutter.JniFlutterPlugin
import com.lib.flutter_blue_plus.FlutterBluePlusPlugin
import com.mr.flutter.plugin.filepicker.FilePickerPlugin
import dev.fluttercommunity.plus.share.SharePlusPlugin
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin

class CleanroomActivity : FlutterFragmentActivity() {
    // Both the engine and the activity can invoke Flutter's generated registrant.
    // Cleanroom needs neither entry point because the full list starts unused services.
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        FlutterEngine(context.applicationContext, null, false)

    override fun shouldDestroyEngineWithHost(): Boolean = true

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        flutterEngine.plugins.apply {
            add(FlutterBluePlusPlugin())
            add(SharedPreferencesPlugin())
            add(FilePickerPlugin())
            add(SharePlusPlugin())
            add(JniFlutterPlugin()) // Supplies the cache directory for report export.
        }
        NativeChannels.registerBleName(flutterEngine, applicationContext)
        NativeChannels.registerScreenWake(flutterEngine, this)
    }
}
