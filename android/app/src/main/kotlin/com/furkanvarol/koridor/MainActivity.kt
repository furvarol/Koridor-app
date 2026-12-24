package com.furkanvarol.koridor

import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/// Resim içinde resim (PiP): takip açıkken uygulamadan çıkınca hız küçük
/// pencerede görünmeye devam eder. Flutter tarafı "koridor/pip" kanalını kullanır.
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var autoEnter = false

    companion object {
        const val EXTRA_START = "koridor.start"
        /// Ekran şu an var mı (servis kapanırken motoru yok etmesin).
        var attached = false
            private set
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "koridor/pip").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "setAutoEnter" -> {
                        autoEnter = call.arguments as? Boolean ?: false
                        updateParams()
                        result.success(null)
                    }
                    "enter" -> result.success(enterPip())
                    "isSupported" -> result.success(isPipSupported())
                    else -> result.notImplemented()
                }
            }
        }
        Car.engine = flutterEngine
        Car.attachChannels(flutterEngine, applicationContext)
        LiveNotifier(applicationContext, this).attach(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "koridor/carSettings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "state" -> result.success(
                        mapOf(
                            "connect" to Car.canConnect(this),
                            "background" to Car.canBackground(this),
                            "battery" to Car.batteryOk(this),
                            "devices" to Car.devices(this),
                        )
                    )
                    "select" -> {
                        Car.select(this, call.argument<String>("address")!!, call.argument<Boolean>("on")!!)
                        result.success(null)
                    }
                    "requestConnect" -> {
                        if (Build.VERSION.SDK_INT >= 31) {
                            requestPermissions(arrayOf("android.permission.BLUETOOTH_CONNECT"), 7302)
                        }
                        result.success(null)
                    }
                    "requestBackground" -> {
                        if (Build.VERSION.SDK_INT >= 29) {
                            requestPermissions(arrayOf("android.permission.ACCESS_BACKGROUND_LOCATION"), 7303)
                        }
                        result.success(null)
                    }
                    "requestBattery" -> {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                    Uri.parse("package:$packageName")
                                )
                            )
                        } catch (e: ActivityNotFoundException) {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                        }
                        result.success(null)
                    }
                    // "Araca bağlandın" bildirimine dokunularak mı açıldı.
                    "takeStart" -> {
                        result.success(intent?.getBooleanExtra(EXTRA_START, false) == true)
                        intent?.removeExtra(EXTRA_START)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Takip araçla ekransız başladıysa aynı motora bağlan; ölçüm sürsün.
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get(Car.ENGINE_ID)

    override fun onCreate(savedInstanceState: Bundle?) {
        attached = true
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
        if (CarService.instance != null && isShared(flutterEngine)) {
            // Takip ekransız sürüyor: ekrana bağlı kanalları ekransız hallerine döndür.
            for (ch in listOf("koridor/pip", "koridor/carSettings")) {
                MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ch).setMethodCallHandler(null)
            }
            Car.attachChannels(flutterEngine, applicationContext)
            return
        }
        // Takip bu motorda çalışır; motor kapanınca widget eski hızı göstermesin.
        CorridorWidget.show(applicationContext, null)
        if (Car.engine === flutterEngine) Car.engine = null
        CarService.instance?.finish()
    }

    override fun onDestroy() {
        val e = flutterEngine
        super.onDestroy()
        attached = false
        if (e != null && isShared(e) && CarService.instance == null) {
            FlutterEngineCache.getInstance().remove(Car.ENGINE_ID)
            e.destroy()
        }
    }

    private fun isShared(e: FlutterEngine) = FlutterEngineCache.getInstance().get(Car.ENGINE_ID) === e

    private fun isPipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature("android.software.picture_in_picture")

    private fun buildParams(): PictureInPictureParams? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val b = PictureInPictureParams.Builder().setAspectRatio(Rational(1, 1))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setAutoEnterEnabled(autoEnter)
            b.setSeamlessResizeEnabled(false)
        }
        return b.build()
    }

    private fun updateParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !isPipSupported()) return
        val p = buildParams() ?: return
        setPictureInPictureParams(p)
    }

    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !isPipSupported()) return false
        val p = buildParams() ?: return false
        return try {
            enterPictureInPictureMode(p)
        } catch (e: IllegalStateException) {
            false
        }
    }

    // Android 12 öncesinde otomatik giriş yok; ana ekrana basınca elle gir.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoEnter && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) enterPip()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("pipChanged", isInPictureInPictureMode)
    }
}
