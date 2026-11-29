package wtf.openstrap.openstrap_edge

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class CleanroomActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NativeChannels.registerBleName(flutterEngine, applicationContext)
        NativeChannels.registerScreenWake(flutterEngine, this)
    }
}
