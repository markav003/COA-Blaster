package com.antomark.tiktok_wall_art

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "coa/screen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // 0.0 = backlight as low as it goes, -1 = back to the system setting
                    "setBrightness" -> {
                        val v = (call.argument<Double>("value") ?: -1.0).toFloat()
                        val lp = window.attributes
                        lp.screenBrightness = v
                        window.attributes = lp
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
