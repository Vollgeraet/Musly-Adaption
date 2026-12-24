package com.devid.musly

import android.content.Context
import com.ryanheise.just_audio.MuslyOutput
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Musly-Adaption 1.26.0: Verbindung zwischen der App und der bitgenauen Ausgabe ueber einen USB-DAC.
 * Die eigentliche Arbeit machen MuslyOutput und MuslyAudioSink in packages/just_audio.
 */
object UsbDacPlugin : MethodChannel.MethodCallHandler, MuslyOutput.Listener {
    private var channel: MethodChannel? = null

    /** Aus MainActivity.configureFlutterEngine aufrufen. */
    fun register(context: Context, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "com.devid.musly/usb_dac").also { it.setMethodCallHandler(this) }
        MuslyOutput.init(context.applicationContext)
        MuslyOutput.addListener(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setMainPlayer" -> {
                MuslyOutput.setMainPlayer(call.argument<String>("id"))
                result.success(MuslyOutput.state())
            }
            "configure" -> {
                MuslyOutput.configure(
                    call.argument<Boolean>("enabled") == true,
                    call.argument<Boolean>("noProcessing") == true,
                    call.argument<Int>("volume") ?: MuslyOutput.VOLUME_SOFTWARE,
                    call.argument<Int>("bits") ?: 0,
                )
                result.success(MuslyOutput.state())
            }
            "refresh" -> {
                MuslyOutput.refresh()
                result.success(MuslyOutput.state())
            }
            else -> result.notImplemented()
        }
    }

    override fun onDirectChanged(direct: Boolean) = Unit

    override fun onStateChanged() {
        channel?.invokeMethod("stateChanged", MuslyOutput.state())
    }
}
