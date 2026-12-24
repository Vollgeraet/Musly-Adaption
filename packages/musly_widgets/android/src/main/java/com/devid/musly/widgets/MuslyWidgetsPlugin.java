package com.devid.musly.widgets;

import android.app.Activity;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.media.browse.MediaBrowser;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Musly-Adaption 1.33.0: Verbindung zwischen der App und den Homescreen-Widgets.
 *
 * <p>Laeuft Musly nicht, startet ein Tipp auf das Widget den Dienst von audio_service. Der bringt
 * die App ohne Oberflaeche hoch, genau wie bei einem Druck auf die Kopfhoerertaste.
 */
public final class MuslyWidgetsPlugin
        implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private static final String TAG = "MuslyWidgets";
    private static final String AUDIO_SERVICE = "com.ryanheise.audioservice.AudioService";
    /** Android laesst einem Tastendruck hoechstens zehn Sekunden. */
    private static final long LIMIT_MS = 9000;

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static final ExecutorService worker = Executors.newSingleThreadExecutor();

    /** Nur vom Haupt-Thread. */
    private static MethodChannel channel;
    private static boolean ready;
    private static final List<Action> waiting = new ArrayList<>();
    private static MediaBrowser starter;
    private static String page;

    private Context context;
    private MethodChannel ownChannel;
    /** Fehlt, wenn Musly ohne Oberflaeche laeuft. */
    private Activity activity;

    /** Ein Tastendruck, der genau einmal abgeschlossen wird. */
    private static final class Action {
        final String name;
        final int index;
        private Runnable done;

        Action(String name, int index, Runnable done) {
            this.name = name;
            this.index = index;
            this.done = done;
        }

        void finish() {
            if (done == null) return;
            done.run();
            done = null;
        }
    }

    // -- Von den Widgets --------------------------------------------------------------------------

    static void dispatch(Context context, String name, int index, Runnable done) {
        final Action action = new Action(name, index, done);
        main.postDelayed(new Runnable() {
            @Override
            public void run() {
                waiting.remove(action);
                action.finish();
                if (waiting.isEmpty()) stopStarter();
            }
        }, LIMIT_MS);
        if (channel != null && ready) {
            send(action);
            return;
        }
        waiting.add(action);
        if (channel == null) startApp(context);
    }

    private static void send(final Action action) {
        Map<String, Object> args = new HashMap<>();
        args.put("name", action.name);
        args.put("index", action.index);
        channel.invokeMethod("action", args, new MethodChannel.Result() {
            @Override
            public void success(Object result) {
                action.finish();
            }

            @Override
            public void error(String code, String message, Object details) {
                Log.w(TAG, action.name + ": " + message);
                action.finish();
            }

            @Override
            public void notImplemented() {
                action.finish();
            }
        });
    }

    private static void startApp(Context context) {
        if (starter != null) return;
        try {
            starter = new MediaBrowser(context, new ComponentName(context, AUDIO_SERVICE),
                new MediaBrowser.ConnectionCallback(), null);
            starter.connect();
        } catch (RuntimeException e) {
            Log.w(TAG, "Start: " + e);
            starter = null;
        }
    }

    private static void stopStarter() {
        if (starter == null) return;
        try {
            starter.disconnect();
        } catch (RuntimeException e) {
            Log.w(TAG, "Start: " + e);
        }
        starter = null;
    }

    static void openPage(String name) {
        page = name;
        if (channel != null && ready) channel.invokeMethod("page", null);
    }

    /** Ein Widget kam dazu: Dart soll Cover und Titel schicken. */
    static void widgetsChanged() {
        if (channel != null && ready) channel.invokeMethod("widgetsChanged", null);
    }

    // -- Von Dart ---------------------------------------------------------------------------------

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        ownChannel = new MethodChannel(binding.getBinaryMessenger(), "com.devid.musly/widgets");
        ownChannel.setMethodCallHandler(this);
        channel = ownChannel;
        ready = false;
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        ownChannel.setMethodCallHandler(null);
        if (channel != ownChannel) return;
        channel = null;
        ready = false;
        // Musly wurde beendet, also spielt auch nichts mehr.
        WidgetStore.prefs(context).edit().putBoolean("playing", false).apply();
        WidgetRenderer.updateAll(context, false);
    }

    @Override
    public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding.getActivity();
    }

    @Override
    public void onDetachedFromActivity() {
        activity = null;
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        activity = binding.getActivity();
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        activity = null;
    }

    @Override
    public void onMethodCall(MethodCall call, final MethodChannel.Result result) {
        switch (call.method) {
            case "ready":
                channel = ownChannel;
                ready = true;
                for (Action action : new ArrayList<>(waiting)) send(action);
                waiting.clear();
                result.success(null);
                break;
            case "state":
                WidgetStore.put(context, (Map<?, ?>) call.arguments);
                WidgetRenderer.updateAll(context, false);
                result.success(null);
                break;
            case "queue":
                final List<?> rows = (List<?>) call.arguments;
                background(result, new Runnable() {
                    @Override
                    public void run() {
                        WidgetStore.saveQueue(context, rows);
                    }
                }, true);
                break;
            case "cover":
                final String path = (String) call.arguments;
                background(result, new Runnable() {
                    @Override
                    public void run() {
                        WidgetStore.saveCover(context, path);
                    }
                }, WidgetStore.prefs(context).getInt("theme", WidgetStore.THEME_SYSTEM)
                    == WidgetStore.THEME_COVER);
                break;
            case "count":
                result.success(WidgetRenderer.count(context));
                break;
            case "openSettings":
                // Aus der Activity gestartet, damit "Zurueck" wieder in Musly landet.
                if (activity != null) {
                    activity.startActivity(new Intent(activity, WidgetConfigActivity.class)
                        .putExtra(WidgetConfigActivity.FROM_APP, true));
                }
                result.success(null);
                break;
            case "takePage":
                result.success(page);
                page = null;
                break;
            default:
                result.notImplemented();
        }
    }

    /** Dateien auf einem eigenen Thread schreiben, danach neu zeichnen. */
    private void background(
            final MethodChannel.Result result, final Runnable work, final boolean listChanged) {
        worker.execute(new Runnable() {
            @Override
            public void run() {
                try {
                    work.run();
                } catch (RuntimeException e) {
                    Log.w(TAG, "" + e);
                }
                main.post(new Runnable() {
                    @Override
                    public void run() {
                        WidgetRenderer.updateAll(context, listChanged);
                        result.success(null);
                    }
                });
            }
        });
    }

    /** Fragt den Startbildschirm, ob er das Widget ablegen darf. */
    static boolean pin(Context context, String kind) {
        if (Build.VERSION.SDK_INT < 26) return false;
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        try {
            return manager != null && manager.isRequestPinAppWidgetSupported()
                && manager.requestPinAppWidget(
                    new ComponentName(context, WidgetRenderer.provider(kind)), null, null);
        } catch (RuntimeException e) {
            Log.w(TAG, "pin: " + e);
            return false;
        }
    }
}
