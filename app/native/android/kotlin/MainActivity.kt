package io.github.rajeev0007.beamx

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.input.InputManager
import android.net.wifi.WifiManager
import android.os.Bundle
import android.os.Handler
import android.media.AudioManager
import android.os.BatteryManager
import android.os.SystemClock
import android.provider.Settings
import android.view.KeyEvent
import android.view.MotionEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.flame_engine.gamepads_android.GamepadsCompatibleActivity

/** Connects the Dart remote-control code to BeamXAccessibilityService. */
class MainActivity : FlutterActivity(), GamepadsCompatibleActivity {
    private var multicastLock: WifiManager.MulticastLock? = null

    // Game controllers: the gamepads plugin reads their buttons and sticks
    // through these hooks.
    private var gamepadKeys: ((KeyEvent) -> Boolean)? = null
    private var gamepadMotion: ((MotionEvent) -> Boolean)? = null

    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        gamepadKeys?.invoke(event) == true || super.dispatchKeyEvent(event)

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean =
        gamepadMotion?.invoke(event) == true || super.dispatchGenericMotionEvent(event)

    override fun registerInputDeviceListener(
        listener: InputManager.InputDeviceListener, handler: Handler?
    ) {
        (getSystemService(INPUT_SERVICE) as InputManager)
            .registerInputDeviceListener(listener, handler)
    }

    override fun registerKeyEventHandler(handler: (KeyEvent) -> Boolean) {
        gamepadKeys = handler
    }

    override fun registerMotionEventHandler(handler: (MotionEvent) -> Boolean) {
        gamepadMotion = handler
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Many phones drop incoming broadcast packets unless an app holds
        // this lock, so nearby PCs never appeared in the device list.
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        multicastLock = wifi.createMulticastLock("beamx-discovery").apply {
            setReferenceCounted(false)
            acquire()
        }
        requestLocalNetworkAccess()
    }

    /**
     * Android 17 blocks the local network for apps that target it until the
     * user allows "Nearby devices". Without it, connections to devices on
     * the same Wi-Fi silently time out and discovery finds nothing.
     */
    private fun requestLocalNetworkAccess() {
        val permission = "android.permission.ACCESS_LOCAL_NETWORK"
        if (android.os.Build.VERSION.SDK_INT < 37) return
        if (applicationInfo.targetSdkVersion < 37) return
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return
        requestPermissions(arrayOf(permission), 4701)
    }

    override fun onDestroy() {
        multicastLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    /** SHA-1 of the certificate this app is signed with (lowercase hex). */
    @Suppress("DEPRECATION")
    private fun signingSha1(): String? = try {
        val sigs = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P) {
            val info = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            info.signingInfo?.apkContentsSigners
        } else {
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES).signatures
        }
        sigs?.firstOrNull()?.toByteArray()?.let { bytes ->
            java.security.MessageDigest.getInstance("SHA-1").digest(bytes)
                .joinToString("") { "%02x".format(it) }
        }
    } catch (e: Exception) {
        null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "beamx/input")
            .setMethodCallHandler { call, result ->
                val service = BeamXAccessibilityService.instance
                when (call.method) {
                    "isEnabled" -> result.success(service != null)
                    "signingSha1" -> result.success(signingSha1())
                    "openReleases" -> {
                        startActivity(Intent(Intent.ACTION_VIEW,
                            android.net.Uri.parse("https://github.com/Rajeev0007/BeamX/releases/latest"))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(null)
                    }
                    "openSettings" -> {
                        val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(null)
                    }
                    "gesture" -> {
                        val points = call.argument<List<Double>>("points") ?: emptyList()
                        val duration = (call.argument<Int>("duration") ?: 50).toLong()
                        result.success(service?.gesture(points, duration) ?: false)
                    }
                    "touchCancel" -> result.success(service?.touchCancel() ?: false)
                    "touchDown", "touchMove", "touchUp" -> {
                        val x = call.argument<Double>("x") ?: 0.0
                        val y = call.argument<Double>("y") ?: 0.0
                        result.success(when (call.method) {
                            "touchDown" -> service?.touchDown(x, y)
                            "touchMove" -> service?.touchMove(x, y)
                            else -> service?.touchUp(x, y)
                        } ?: false)
                    }
                    "global" -> result.success(
                        service?.global(call.argument<String>("action") ?: "") ?: false)
                    "text" -> result.success(
                        service?.typeText(call.argument<String>("text") ?: "") ?: false)
                    "key" -> result.success(
                        service?.key(call.argument<String>("key") ?: "") ?: false)
                    "media" -> result.success(media(call.argument<String>("key") ?: ""))
                    "battery" -> result.success(battery())
                    "captureServiceRunning" -> result.success(captureServiceRunning())
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * True once the screen-sharing foreground service is really running in
     * the foreground. Starting it is asynchronous, and Android refuses
     * screen capture until it is.
     */
    @Suppress("DEPRECATION")
    private fun captureServiceRunning(): Boolean = try {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
        am.getRunningServices(Int.MAX_VALUE).any {
            it.service.className == "de.julianassmann.flutter_background.IsolateHolderService" &&
                it.foreground
        }
    } catch (e: Exception) {
        false
    }

    /** Battery level (0-100) and whether it's charging, or null if unknown. */
    private fun battery(): Map<String, Any>? {
        // The sticky battery broadcast works on every Android version.
        val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?: return null
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level < 0 || scale <= 0) return null
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        return mapOf("level" to level * 100 / scale, "charging" to charging)
    }

    /** Media keys and volume work without the accessibility service. */
    private fun media(key: String): Boolean {
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        fun press(code: Int) {
            val t = SystemClock.uptimeMillis()
            audio.dispatchMediaKeyEvent(KeyEvent(t, t, KeyEvent.ACTION_DOWN, code, 0))
            audio.dispatchMediaKeyEvent(KeyEvent(t, t, KeyEvent.ACTION_UP, code, 0))
        }
        fun volume(direction: Int) = audio.adjustStreamVolume(
            AudioManager.STREAM_MUSIC, direction, AudioManager.FLAG_SHOW_UI)
        when (key) {
            "media_play" -> press(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
            "media_next" -> press(KeyEvent.KEYCODE_MEDIA_NEXT)
            "media_prev" -> press(KeyEvent.KEYCODE_MEDIA_PREVIOUS)
            "vol_up" -> volume(AudioManager.ADJUST_RAISE)
            "vol_down" -> volume(AudioManager.ADJUST_LOWER)
            "vol_mute" -> volume(AudioManager.ADJUST_TOGGLE_MUTE)
            else -> return false
        }
        return true
    }
}
