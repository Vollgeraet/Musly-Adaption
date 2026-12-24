package com.devid.musly.widgets;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.View;
import android.widget.RemoteViews;

/** Zeichnet die drei Widgets. */
final class WidgetRenderer {
    static final String SIMPLE = "simple", ADVANCED = "advanced", QUEUE = "queue";
    static final String[] KINDS = {SIMPLE, ADVANCED, QUEUE};

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static int scrolledTo = -1;

    /** Der offene Einstellungsbildschirm. Nur vom Haupt-Thread. */
    static Listener listener;

    interface Listener {
        void onWidgetsDrawn();
    }

    private WidgetRenderer() {}

    static Class<?> provider(String kind) {
        switch (kind) {
            case SIMPLE:
                return WidgetSimple.class;
            case ADVANCED:
                return WidgetAdvanced.class;
            default:
                return WidgetQueue.class;
        }
    }

    static int[] ids(Context context, String kind) {
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        // Fehlt auf Geraeten ohne Startbildschirm-Widgets.
        if (manager == null) return new int[0];
        return manager.getAppWidgetIds(new ComponentName(context, provider(kind)));
    }

    static int count(Context context) {
        int n = 0;
        for (String kind : KINDS) n += ids(context, kind).length;
        return n;
    }

    /** @param listChanged auch die Zeilen der Warteschlange neu laden */
    static void updateAll(Context context, boolean listChanged) {
        for (String kind : KINDS) update(context, kind, listChanged);
        if (listener != null) listener.onWidgetsDrawn();
    }

    static void update(final Context context, String kind, boolean listChanged) {
        final int[] ids = ids(context, kind);
        if (ids.length == 0) return;
        final AppWidgetManager manager = AppWidgetManager.getInstance(context);
        try {
            manager.updateAppWidget(ids, build(context, kind, false));
            if (!kind.equals(QUEUE)) return;
            final int index = WidgetStore.prefs(context).getInt("index", -1);
            boolean moved = index != scrolledTo;
            if (!listChanged && !moved) return;
            manager.notifyAppWidgetViewDataChanged(ids, R.id.list);
            if (!moved || index < 0) return;
            scrolledTo = index;
            // Erst wenn die Zeilen da sind, laesst sich zum laufenden Titel rollen.
            main.postDelayed(new Runnable() {
                @Override
                public void run() {
                    RemoteViews scroll =
                        new RemoteViews(context.getPackageName(), R.layout.musly_widget_queue);
                    scroll.setScrollPosition(R.id.list, index);
                    try {
                        manager.partiallyUpdateAppWidget(ids, scroll);
                    } catch (RuntimeException e) {
                        Log.w("MuslyWidgets", "scroll: " + e);
                    }
                }
            }, 700);
        } catch (RuntimeException e) {
            Log.w("MuslyWidgets", kind + ": " + e);
        }
    }

    /** "Einfach" hat keinen Platz fuer die Tasten zum Spulen. */
    static boolean hasPart(String kind, String part) {
        return !part.equals("_seek") || !kind.equals(SIMPLE);
    }

    /** @param part _art, _favorite, _playlist oder _seek */
    static boolean shows(SharedPreferences p, String kind, String part) {
        boolean normal = part.equals("_art") || !part.equals("_seek") && !kind.equals(SIMPLE);
        return hasPart(kind, part) && p.getBoolean(kind + part, normal);
    }

    /** @param preview fuer die Einstellungen; dort fuellt die Liste sich nicht ueber Android */
    static RemoteViews build(Context context, String kind, boolean preview) {
        SharedPreferences p = WidgetStore.prefs(context);
        WidgetLook look = WidgetLook.of(context);
        boolean simple = kind.equals(SIMPLE);
        boolean queue = kind.equals(QUEUE);
        RemoteViews v = new RemoteViews(context.getPackageName(),
            simple ? R.layout.musly_widget_simple
                : queue ? R.layout.musly_widget_queue : R.layout.musly_widget_advanced);

        look.background(v, R.id.bg);
        look.text(v, R.id.title, 255);
        String title = p.getString("title", null);
        String artist = p.getString("artist", null);
        boolean empty = title == null;
        if (empty) {
            title = context.getString(R.string.musly_widget_nothing);
            artist = context.getString(R.string.musly_widget_tap);
        }
        boolean oneLine = kind.equals(ADVANCED);
        if (oneLine && !empty && artist != null && !artist.isEmpty()) title += " – " + artist;
        v.setTextViewText(R.id.title, title);
        if (!oneLine) {
            v.setTextViewText(R.id.artist, artist == null ? "" : artist);
            look.text(v, R.id.artist, 190);
        }

        // Cover
        boolean art = shows(p, kind, "_art");
        Bitmap cover = art && !empty ? WidgetStore.loadCover(context) : null;
        if (cover != null) v.setImageViewBitmap(R.id.cover, cover);
        else v.setImageViewResource(R.id.cover, R.drawable.musly_widget_cover_empty);
        if (simple) {
            // Hier liegt die Play-Taste auf dem Cover, ein Schleier haelt sie lesbar.
            v.setViewVisibility(R.id.cover, art ? View.VISIBLE : View.GONE);
            v.setViewVisibility(R.id.play_shade, cover != null ? View.VISIBLE : View.GONE);
            look.background(v, R.id.play_shade);
            v.setInt(R.id.play_shade, "setImageAlpha", 140);
        } else {
            v.setViewVisibility(R.id.cover, art ? View.VISIBLE : View.GONE);
        }

        // Tasten
        boolean playing = p.getBoolean("playing", false);
        v.setImageViewResource(R.id.play,
            playing ? R.drawable.musly_widget_ic_pause : R.drawable.musly_widget_ic_play);
        button(context, v, look, R.id.play, "playPause", 255);
        button(context, v, look, R.id.prev, "previous", 255);
        button(context, v, look, R.id.next, "next", 255);
        if (!simple) {
            int seek = shows(p, kind, "_seek") ? View.VISIBLE : View.GONE;
            v.setViewVisibility(R.id.rewind, seek);
            v.setViewVisibility(R.id.forward, seek);
            button(context, v, look, R.id.rewind, "rewind", 255);
            button(context, v, look, R.id.forward, "forward", 255);
        }
        int faint = simple ? 190 : 255;
        v.setViewVisibility(R.id.fav,
            shows(p, kind, "_favorite") ? View.VISIBLE : View.GONE);
        v.setImageViewResource(R.id.fav, p.getBoolean("starred", false)
            ? R.drawable.musly_widget_ic_favorite : R.drawable.musly_widget_ic_favorite_border);
        button(context, v, look, R.id.fav, "favorite", faint);
        v.setViewVisibility(R.id.playlist,
            shows(p, kind, "_playlist") ? View.VISIBLE : View.GONE);
        look.icon(v, R.id.playlist, faint);
        v.setOnClickPendingIntent(R.id.playlist, page(context, "playlist"));
        v.setOnClickPendingIntent(R.id.open, page(context, "player"));

        if (queue) {
            look.background(v, R.id.bg2);
            look.text(v, R.id.queue_title, 190);
            int total = p.getInt("total", 0);
            v.setTextViewText(R.id.queue_title, total == 0
                ? context.getString(R.string.musly_widget_queue)
                : context.getString(
                    R.string.musly_widget_queue_count, p.getInt("index", 0) + 1, total));
            v.setOnClickPendingIntent(R.id.queue_title, page(context, "queue"));
            if (preview) return v;
            v.setRemoteAdapter(R.id.list, new Intent(context, WidgetQueueService.class));
            v.setPendingIntentTemplate(R.id.list, PendingIntent.getBroadcast(context, 1,
                action(context, "jump"), PendingIntent.FLAG_UPDATE_CURRENT
                    | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0)));
        }
        return v;
    }

    private static void button(
            Context context, RemoteViews v, WidgetLook look, int id, String name, int opacity) {
        look.icon(v, id, opacity);
        v.setOnClickPendingIntent(id, PendingIntent.getBroadcast(context, 0, action(context, name),
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
    }

    private static Intent action(Context context, String name) {
        return new Intent(context, WidgetActionReceiver.class)
            .setAction(name)
            .addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
    }

    private static PendingIntent page(Context context, String name) {
        Intent intent = new Intent(context, WidgetPageActivity.class)
            .setData(Uri.parse("musly-widget:" + name))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION);
        return PendingIntent.getActivity(context, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }
}
