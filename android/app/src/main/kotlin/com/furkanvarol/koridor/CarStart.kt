package com.furkanvarol.koridor

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/// Araca bağlanınca takibin kendiliğinden başlaması.
///
/// Kullanıcının seçtiği Bluetooth cihazı (araç) bağlanınca [CarReceiver]
/// uyanır ve [CarService]'i başlatır. Servis, ekran açılmadan bir Flutter
/// motoru çalıştırır; takip kodu (Dart) aynen orada işler. Uygulama sonra
/// açılırsa ekran aynı motora bağlanır, ölçüm kesilmez. Android Auto da telefonu
/// araca Bluetooth ile eşleştirdiği için ayrıca bir şey gerekmez.
object Car {
    const val ENGINE_ID = "koridor"
    const val CHANNEL = "koridor/car"
    const val START_NOTIF_ID = 4244
    private const val PREFS = "koridor_car"
    private const val KEY = "devices"

    /// Takibin çalıştığı motor: ekranınki ya da servisin açtığı.
    var engine: FlutterEngine? = null

    fun selected(context: Context): Set<String> =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getStringSet(KEY, emptySet())!!.toSet()

    fun select(context: Context, address: String, on: Boolean) {
        val s = selected(context).toMutableSet()
        if (on) s.add(address) else s.remove(address)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putStringSet(KEY, s).apply()
    }

    fun has(context: Context, permission: String) =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    fun canConnect(context: Context) =
        Build.VERSION.SDK_INT < 31 || has(context, "android.permission.BLUETOOTH_CONNECT")

    fun canBackground(context: Context) =
        Build.VERSION.SDK_INT < 29 || has(context, "android.permission.ACCESS_BACKGROUND_LOCATION")

    fun batteryOk(context: Context) =
        (context.getSystemService(Context.POWER_SERVICE) as PowerManager)
            .isIgnoringBatteryOptimizations(context.packageName)

    /// Telefonla eşleşmiş Bluetooth cihazları.
    fun devices(context: Context): List<Map<String, Any>> {
        if (!canConnect(context)) return emptyList()
        val sel = selected(context)
        return try {
            val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            (adapter?.bondedDevices ?: emptySet()).map {
                mapOf(
                    "name" to (it.name ?: it.address),
                    "address" to it.address,
                    "selected" to (it.address in sel),
                    "car" to (it.bluetoothClass?.deviceClass in CAR_CLASSES),
                )
            }
        } catch (e: SecurityException) {
            emptyList()
        }
    }

    private val CAR_CLASSES = setOf(
        android.bluetooth.BluetoothClass.Device.AUDIO_VIDEO_CAR_AUDIO,
        android.bluetooth.BluetoothClass.Device.AUDIO_VIDEO_HANDSFREE,
    )

    /// Ekran olmadan da çalışan kanalları motora bağlar.
    fun attachChannels(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "koridor/widget").setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    CorridorWidget.show(app, WidgetState.from(call))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        LiveNotifier(app, null).attach(messenger)
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                // Dart hazır: bağlantı motor açılmadan önce geldiyse öğrenir.
                "takePending" -> result.success(CarService.takePending())
                "release" -> {
                    CarService.instance?.finish()
                    result.success(null)
                }
                "startFailed" -> {
                    notifyTapToStart(app)
                    CarService.instance?.finish()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun send(method: String) {
        val e = engine ?: return
        MethodChannel(e.dartExecutor.binaryMessenger, CHANNEL).invokeMethod(method, null)
    }

    fun channel(context: Context): String {
        val id = "koridor_car"
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(id) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(id, "Araçla kendiliğinden başlama", NotificationManager.IMPORTANCE_DEFAULT)
                        .apply { setSound(null, null) }
                )
            }
        }
        return id
    }

    fun notification(context: Context, title: String, text: String, start: Boolean): Notification {
        val open = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(MainActivity.EXTRA_START, start)
        val pi = PendingIntent.getActivity(
            context, if (start) 1 else 2, open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val b = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, channel(context))
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        return b.setSmallIcon(R.drawable.ic_stat_koridor)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(pi)
            .setAutoCancel(start)
            .setOngoing(!start)
            .build()
    }

    /// Android arka planda başlatmaya izin vermedi: tek dokunuşla başlatılsın.
    fun notifyTapToStart(context: Context) {
        try {
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(
                START_NOTIF_ID,
                notification(context, "Araca bağlandın", "Koridor takibini başlatmak için dokun", true)
            )
        } catch (e: SecurityException) {
            // Bildirim izni yok.
        }
    }
}

class CarReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        @Suppress("DEPRECATION")
        val device = intent.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE) ?: return
        if (device.address !in Car.selected(context)) return
        when (intent.action) {
            BluetoothDevice.ACTION_ACL_CONNECTED -> {
                if (!Car.canBackground(context) && Car.engine == null) {
                    Car.notifyTapToStart(context)
                    return
                }
                try {
                    val i = Intent(context, CarService::class.java)
                    if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
                } catch (e: Exception) {
                    Car.notifyTapToStart(context)
                }
            }
            BluetoothDevice.ACTION_ACL_DISCONNECTED -> {
                (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                    .cancel(Car.START_NOTIF_ID)
                CarService.instance?.disconnected()
            }
        }
    }
}

/// Araçla başlayan takip sürerken uygulamayı ayakta tutan servis.
class CarService : Service() {
    companion object {
        private const val NOTIF_ID = 4243
        var instance: CarService? = null
            private set
        private var pending = false

        fun takePending(): Boolean = pending.also { pending = false }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var finished = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        finished = false
        val n = Car.notification(this, "Koridor aktif", "Araca bağlısın, koridorlar izleniyor", false)
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIF_ID, n)
            }
        } catch (e: Exception) {
            Car.notifyTapToStart(this)
            finish()
            return START_NOT_STICKY
        }
        if (wakeLock == null) {
            wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "koridor:car")
                .apply { acquire(12 * 60 * 60 * 1000L) }
        }
        if (Car.engine != null) {
            // Dart henüz açılıyorsa takePending ile, açıksa bu mesajla öğrenir.
            pending = true
            Car.send("connected")
        } else {
            pending = true
            val e = FlutterEngine(applicationContext)
            Car.engine = e
            FlutterEngineCache.getInstance().put(Car.ENGINE_ID, e)
            Car.attachChannels(e, applicationContext)
            e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
        return START_NOT_STICKY
    }

    fun disconnected() {
        pending = false
        Car.send("disconnected")
    }

    /// Takip bitti ya da başlayamadı.
    fun finish() {
        if (finished) return
        finished = true
        pending = false
        stopForeground(true)
        stopSelf()
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        if (instance === this) instance = null
        // Ekran açık değilse servisin açtığı motora artık gerek yok.
        if (!MainActivity.attached) {
            FlutterEngineCache.getInstance().get(Car.ENGINE_ID)?.let {
                FlutterEngineCache.getInstance().remove(Car.ENGINE_ID)
                if (Car.engine === it) Car.engine = null
                CorridorWidget.show(applicationContext, null)
                it.destroy()
            }
        }
        super.onDestroy()
    }
}
