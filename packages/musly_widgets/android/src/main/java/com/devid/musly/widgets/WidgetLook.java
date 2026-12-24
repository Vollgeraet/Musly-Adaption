package com.devid.musly.widgets;

import android.app.WallpaperColors;
import android.app.WallpaperManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Color;
import android.os.Build;
import android.widget.RemoteViews;

/** Farben eines Widgets, je einmal fuer das helle und das dunkle Systemdesign. */
final class WidgetLook {
    private static final int LIGHT = 0xFFFFFFFF, DARK = 0xFF1E1E1E;

    private final int backLight, backDark;
    private final boolean night;
    /** Deckkraft des Hintergrunds, 0 bis 255. */
    final int alpha;

    private WidgetLook(int backLight, int backDark, int alpha, boolean night) {
        this.backLight = backLight;
        this.backDark = backDark;
        this.alpha = alpha;
        this.night = night;
    }

    static WidgetLook of(Context context) {
        SharedPreferences p = WidgetStore.prefs(context);
        int transparency = Math.max(0, Math.min(100, p.getInt("transparency", 0)));
        int alpha = Math.round(255 * (100 - transparency) / 100f);
        boolean night = (context.getResources().getConfiguration().uiMode
            & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        switch (p.getInt("theme", WidgetStore.THEME_SYSTEM)) {
            case WidgetStore.THEME_LIGHT:
                return new WidgetLook(LIGHT, LIGHT, alpha, night);
            case WidgetStore.THEME_DARK:
                return new WidgetLook(DARK, DARK, alpha, night);
            case WidgetStore.THEME_COVER:
                int cover = p.getInt("coverColor", DARK);
                return new WidgetLook(cover, cover, alpha, night);
            case WidgetStore.THEME_WALLPAPER:
                int wall = wallpaperColor(context);
                return new WidgetLook(wall, wall, alpha, night);
            default:
                return new WidgetLook(LIGHT, DARK, alpha, night);
        }
    }

    static int wallpaperColor(Context context) {
        if (Build.VERSION.SDK_INT >= 27) {
            try {
                WallpaperColors colors = WallpaperManager.getInstance(context)
                    .getWallpaperColors(WallpaperManager.FLAG_SYSTEM);
                if (colors != null) return colors.getPrimaryColor().toArgb() | 0xFF000000;
            } catch (RuntimeException e) {
                // Manche Hersteller erlauben das nicht.
            }
        }
        return DARK;
    }

    /** Schwarz auf hellem, Weiss auf dunklem Grund. */
    static int textOn(int back) {
        return Color.luminance(back) > 0.4f ? 0xFF000000 : 0xFFFFFFFF;
    }

    void background(RemoteViews views, int id) {
        paint(views, id, "setColorFilter", backLight, backDark);
        views.setInt(id, "setImageAlpha", alpha);
    }

    void icon(RemoteViews views, int id, int opacity) {
        paint(views, id, "setColorFilter", textOn(backLight), textOn(backDark));
        views.setInt(id, "setImageAlpha", opacity);
    }

    void text(RemoteViews views, int id, int opacity) {
        paint(views, id, "setTextColor", withAlpha(textOn(backLight), opacity),
            withAlpha(textOn(backDark), opacity));
    }

    private static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | alpha << 24;
    }

    /** Ab Android 12 wechselt das Widget beim Umschalten des Systemdesigns von selbst mit. */
    private void paint(RemoteViews views, int id, String method, int light, int dark) {
        if (light != dark && Build.VERSION.SDK_INT >= 31) {
            views.setColorInt(id, method, light, dark);
        } else {
            views.setInt(id, method, night ? dark : light);
        }
    }
}
