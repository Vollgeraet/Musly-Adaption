package com.devid.musly

import android.content.Context
import android.content.Intent
import android.database.ContentObserver
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.Virtualizer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import androidx.annotation.RequiresApi
import com.ryanheise.just_audio.MuslyOutput
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/**
 * Musly-Adaption 1.24.0: Android-Seite des Equalizers.
 *
 * - Frequenzbaender, Vorverstaerkung und Balance laufen ueber
 *   DynamicsProcessing (Android 9+), Surround ueber den Virtualizer.
 * - Meldet, ueber welches Geraet die Musik gerade ausgegeben wird.
 * - Liest den Mono-Schalter der Bedienungshilfen (1.24.1). Umlegen darf ihn
 *   nur das System, deshalb wird dafuer die Einstellungsseite geoeffnet.
 *
 * Bei bitgenauer Ausgabe ueber einen USB-DAC (1.26.0) sperrt Android solche
 * Effekte. Dann rechnet der Player dieselbe Kurve selbst ein, siehe
 * MuslyDspProcessor in packages/just_audio.
 *
 * Die Effekte haengen an der Audio-Session des Players und werden hier
 * gehalten, nicht in der Activity: Sie laufen weiter, wenn die App-Ansicht
 * geschlossen ist und nur noch die Wiedergabe laeuft.
 */
class EqualizerPlugin private constructor(private val context: Context) :
    MethodChannel.MethodCallHandler, MuslyOutput.Listener {

    companion object {
        private const val TAG = "MuslyEqualizer"
        private const val CHANNEL = "com.devid.musly/equalizer"
        private const val MONO_KEY = "master_mono"
        private var instance: EqualizerPlugin? = null

        /** Aus MainActivity.configureFlutterEngine aufrufen. */
        fun register(context: Context, messenger: BinaryMessenger) {
            val plugin = instance ?: EqualizerPlugin(context.applicationContext).also { instance = it }
            plugin.attach(messenger)
        }
    }

    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    /** Die bitgenaue Ausgabe meldet sich vom Wiedergabe-Thread. */
    private val effectLock = Any()

    private var sessionId = 0
    private var dsp: Dsp? = null
    private var virtualizer: Virtualizer? = null

    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = routeMayHaveChanged()
        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = routeMayHaveChanged()
    }

    private val sendRoute = Runnable { channel?.invokeMethod("routeChanged", currentRoute()) }

    init {
        audioManager.registerAudioDeviceCallback(deviceCallback, main)
        MuslyOutput.addListener(this)
        try {
            context.contentResolver.registerContentObserver(
                Settings.System.getUriFor(MONO_KEY), false,
                object : ContentObserver(main) {
                    override fun onChange(selfChange: Boolean) {
                        channel?.invokeMethod("monoChanged", systemMono())
                    }
                },
            )
        } catch (e: Exception) {
            Log.w(TAG, "Mono-Schalter beobachten: $e")
        }
    }

    private fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    /** Android schaltet erst kurz nach dem Verbinden um, deshalb mehrfach melden. */
    private fun routeMayHaveChanged() {
        main.removeCallbacks(sendRoute)
        for (delay in longArrayOf(0L, 700L, 2000L)) main.postDelayed(sendRoute, delay)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "supported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
            "route" -> result.success(currentRoute())
            "apply" -> result.success(apply(call))
            "mono" -> result.success(systemMono())
            "openMonoSettings" -> result.success(openMonoSettings())
            else -> result.notImplemented()
        }
    }

    // -- Effekte ------------------------------------------------------------

    override fun onDirectChanged(direct: Boolean) {
        if (direct) {
            // Muss vor dem Oeffnen des AudioTracks erledigt sein.
            synchronized(effectLock) {
                releaseDsp()
                releaseVirtualizer()
            }
        }
        // Die App schickt daraufhin die aktuellen Einstellungen noch einmal.
        main.post { channel?.invokeMethod("reapply", null) }
    }

    override fun onStateChanged() = Unit

    private fun apply(call: MethodCall): Map<String, Any> = synchronized(effectLock) {
        MuslyOutput.setEqualizer(
            call.argument<Boolean>("dsp") == true,
            call.argument<DoubleArray>("gains") ?: DoubleArray(0),
            call.argument<Double>("left") ?: 0.0,
            call.argument<Double>("right") ?: 0.0,
            call.argument<Boolean>("limiter") == true,
        )
        if (MuslyOutput.isDirect()) {
            releaseDsp()
            releaseVirtualizer()
            return mapOf("dsp" to true, "surround" to false)
        }
        val session = call.argument<Int>("session") ?: 0
        if (session != sessionId) {
            releaseDsp()
            releaseVirtualizer()
            sessionId = session
        }
        if (session == 0) return mapOf("dsp" to true, "surround" to true)
        return mapOf(
            "dsp" to applyDsp(session, call),
            "surround" to applySurround(session, call.argument<Int>("surround") ?: 0),
        )
    }

    private fun applyDsp(session: Int, call: MethodCall): Boolean {
        if (call.argument<Boolean>("dsp") != true) {
            releaseDsp()
            return true
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        val cutoffs = call.argument<DoubleArray>("cutoffs") ?: return false
        val gains = call.argument<DoubleArray>("gains") ?: return false
        val left = (call.argument<Double>("left") ?: 0.0).toFloat()
        val right = (call.argument<Double>("right") ?: 0.0).toFloat()
        val limiter = call.argument<Boolean>("limiter") == true

        // Zweiter Versuch mit neuem Effekt, falls der Audio-Dienst den alten
        // inzwischen verworfen hat.
        for (attempt in 0..1) {
            try {
                val d = dsp ?: Dsp(session, cutoffs).also { dsp = it }
                d.update(gains, left, right, limiter)
                return true
            } catch (e: Exception) {
                Log.w(TAG, "DynamicsProcessing, Versuch $attempt: $e")
                releaseDsp()
            }
        }
        return false
    }

    private fun applySurround(session: Int, strength: Int): Boolean {
        if (strength <= 0) {
            releaseVirtualizer()
            return true
        }
        try {
            val v = virtualizer ?: Virtualizer(0, session).also {
                virtualizer = it
                // Sonst schaltet sich der Effekt am Lautsprecher selbst ab.
                it.forceVirtualizationMode(Virtualizer.VIRTUALIZATION_MODE_BINAURAL)
            }
            v.setStrength(strength.coerceIn(0, 1000).toShort())
            if (!v.enabled) v.enabled = true
            return true
        } catch (e: Exception) {
            Log.w(TAG, "Virtualizer: $e")
            releaseVirtualizer()
            return false
        }
    }

    private fun releaseDsp() {
        val d = dsp ?: return
        dsp = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) d.release()
    }

    private fun releaseVirtualizer() {
        val v = virtualizer ?: return
        virtualizer = null
        try {
            v.release()
        } catch (e: Exception) {
            Log.w(TAG, "Virtualizer.release: $e")
        }
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private class Dsp(session: Int, private val cutoffs: DoubleArray) {
        private val effect: DynamicsProcessing = create(session, cutoffs.size)
        private val sentGains = FloatArray(cutoffs.size) { Float.NaN }
        private var sentLeft = Float.NaN
        private var sentRight = Float.NaN
        private var sentLimiter: Boolean? = null

        private fun create(session: Int, bands: Int): DynamicsProcessing {
            fun build(frameMs: Float) = DynamicsProcessing(
                0, session,
                DynamicsProcessing.Config.Builder(
                    DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                    2,
                    true, bands, // Equalizer
                    false, 0, // Multiband-Kompressor
                    false, 0, // zweiter Equalizer
                    true, // Limiter
                ).setPreferredFrameDuration(frameMs).build(),
            )
            // Lange Bloecke, damit die tiefen Baender getrennt bleiben.
            return try {
                build(85f)
            } catch (e: Exception) {
                build(10f)
            }
        }

        fun update(gains: DoubleArray, left: Float, right: Float, limiter: Boolean) {
            for (i in cutoffs.indices) {
                val g = gains.getOrElse(i) { 0.0 }.toFloat()
                if (abs(g - sentGains[i]) < 0.01f) continue
                effect.setPreEqBandAllChannelsTo(
                    i, DynamicsProcessing.EqBand(true, cutoffs[i].toFloat(), g),
                )
                sentGains[i] = g
            }
            if (left != sentLeft || right != sentRight) {
                for (ch in 0 until effect.channelCount) {
                    effect.setInputGainbyChannel(ch, if (ch % 2 == 0) left else right)
                }
                sentLeft = left
                sentRight = right
            }
            if (limiter != sentLimiter) {
                effect.setLimiterAllChannelsTo(
                    DynamicsProcessing.Limiter(true, limiter, 0, 1f, 60f, 10f, -1f, 0f),
                )
                sentLimiter = limiter
            }
            if (!effect.enabled) effect.enabled = true
        }

        fun release() {
            try {
                effect.release()
            } catch (e: Exception) {
                Log.w(TAG, "DynamicsProcessing.release: $e")
            }
        }
    }

    // -- Mono ---------------------------------------------------------------

    /** null = auf diesem Geraet nicht lesbar. */
    private fun systemMono(): Boolean? = try {
        Settings.System.getInt(context.contentResolver, MONO_KEY, 0) == 1
    } catch (e: Exception) {
        Log.w(TAG, "Mono-Schalter lesen: $e")
        null
    }

    private fun openMonoSettings(): Boolean = try {
        context.startActivity(
            Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        true
    } catch (e: Exception) {
        Log.w(TAG, "Bedienungshilfen oeffnen: $e")
        false
    }

    // -- Ausgabegeraet ------------------------------------------------------

    private fun currentRoute(): Map<String, Any?> {
        val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
        val active = routedDevice() ?: outputs
            .filter { kindOf(it.type) != null }
            .minByOrNull { PRIORITY.indexOf(kindOf(it.type)) }
        return mapOf(
            "active" to active?.let(::describe),
            "connected" to outputs.mapNotNull(::describe),
        )
    }

    /** Ab Android 13 sagt das System direkt, wohin Musik geht. */
    private fun routedDevice(): AudioDeviceInfo? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return null
        return try {
            audioManager.getAudioDevicesForAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            ).firstOrNull { kindOf(it.type) != null }
        } catch (e: Exception) {
            null
        }
    }

    private fun describe(d: AudioDeviceInfo): Map<String, Any?>? {
        val kind = kindOf(d.type) ?: return null
        return mapOf("kind" to kind, "name" to (d.productName?.toString() ?: ""))
    }

    private val PRIORITY = listOf("bluetooth", "usb", "headset", "headphones", "speaker")

    private fun kindOf(type: Int): String? = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "headset"
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_LINE_ANALOG -> "headphones"
        AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_ACCESSORY,
        AudioDeviceInfo.TYPE_USB_HEADSET -> "usb"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_HEARING_AID,
        AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER -> "bluetooth"
        else -> null
    }
}
