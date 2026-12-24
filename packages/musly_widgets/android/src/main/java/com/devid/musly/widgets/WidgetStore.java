package com.devid.musly.widgets;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.util.Log;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONException;

/**
 * Alles, was die Widgets anzeigen. Liegt auf dem Speicher, weil Android die Widgets auch dann neu
 * zeichnet, wenn Musly gar nicht laeuft.
 */
final class WidgetStore {
    static final int THEME_LIGHT = 0, THEME_DARK = 1, THEME_SYSTEM = 2, THEME_COVER = 3,
        THEME_WALLPAPER = 4;

    private static final int COVER_PX = 220;
    private static final String QUEUE_FILE = "musly_widget_queue.json";
    private static final String COVER_FILE = "musly_widget_cover.png";

    private WidgetStore() {}

    static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences("musly_widgets", Context.MODE_PRIVATE);
    }

    /** Uebernimmt einfache Werte aus Dart. */
    static void put(Context context, Map<?, ?> values) {
        SharedPreferences.Editor e = prefs(context).edit();
        for (Map.Entry<?, ?> entry : values.entrySet()) {
            String key = (String) entry.getKey();
            Object v = entry.getValue();
            if (v == null) e.remove(key);
            else if (v instanceof Boolean) e.putBoolean(key, (Boolean) v);
            else if (v instanceof Number) e.putInt(key, ((Number) v).intValue());
            else e.putString(key, v.toString());
        }
        e.apply();
    }

    // -- Warteschlange ----------------------------------------------------------------------------

    /** Titel und Interpret abwechselnd. */
    static void saveQueue(Context context, List<?> titlesAndArtists) {
        write(new File(context.getFilesDir(), QUEUE_FILE),
            new JSONArray(titlesAndArtists).toString().getBytes(StandardCharsets.UTF_8));
    }

    static String[] loadQueue(Context context) {
        File file = new File(context.getFilesDir(), QUEUE_FILE);
        byte[] data = new byte[(int) file.length()];
        try (FileInputStream in = new FileInputStream(file)) {
            int n = 0;
            while (n < data.length) {
                int r = in.read(data, n, data.length - n);
                if (r < 0) break;
                n += r;
            }
            JSONArray a = new JSONArray(new String(data, 0, n, StandardCharsets.UTF_8));
            String[] out = new String[a.length() / 2 * 2];
            for (int i = 0; i < out.length; i++) out[i] = a.optString(i);
            return out;
        } catch (IOException | JSONException e) {
            return new String[0];
        }
    }

    // -- Cover ------------------------------------------------------------------------------------

    /** Verkleinert das Cover, rundet die Ecken und merkt sich die Hauptfarbe. */
    static void saveCover(Context context, String path) {
        File target = new File(context.getFilesDir(), COVER_FILE);
        Bitmap source = path == null ? null : decode(path);
        if (source == null) {
            target.delete();
            prefs(context).edit().remove("coverColor").apply();
            return;
        }
        int color = mainColor(source);
        int side = Math.min(source.getWidth(), source.getHeight());
        float scale = COVER_PX / (float) side;
        Matrix m = new Matrix();
        m.setTranslate(-(source.getWidth() - side) / 2f, -(source.getHeight() - side) / 2f);
        m.postScale(scale, scale);
        BitmapShader shader =
            new BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
        shader.setLocalMatrix(m);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        paint.setShader(shader);
        Bitmap out = Bitmap.createBitmap(COVER_PX, COVER_PX, Bitmap.Config.ARGB_8888);
        float r = COVER_PX * 0.09f;
        new Canvas(out).drawRoundRect(new RectF(0, 0, COVER_PX, COVER_PX), r, r, paint);
        File temp = new File(context.getFilesDir(), COVER_FILE + ".tmp");
        try (FileOutputStream o = new FileOutputStream(temp)) {
            out.compress(Bitmap.CompressFormat.PNG, 100, o);
        } catch (IOException e) {
            Log.w("MuslyWidgets", "Cover: " + e);
            return;
        }
        if (temp.renameTo(target)) prefs(context).edit().putInt("coverColor", color).apply();
    }

    static Bitmap loadCover(Context context) {
        return BitmapFactory.decodeFile(new File(context.getFilesDir(), COVER_FILE).getPath());
    }

    private static Bitmap decode(String path) {
        BitmapFactory.Options o = new BitmapFactory.Options();
        o.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(path, o);
        int side = Math.min(o.outWidth, o.outHeight);
        if (side <= 0) return null;
        o.inSampleSize = 1;
        while (side / (o.inSampleSize * 2) >= COVER_PX) o.inSampleSize *= 2;
        o.inJustDecodeBounds = false;
        try {
            return BitmapFactory.decodeFile(path, o);
        } catch (OutOfMemoryError e) {
            return null;
        }
    }

    /**
     * Haeufigste Farbe; kraeftige zaehlen mehr, damit nicht jedes Cover grau wird. Sehr helle und
     * sehr dunkle Farben werden etwas zur Mitte geholt.
     */
    static int mainColor(Bitmap source) {
        Bitmap small = Bitmap.createScaledBitmap(source, 32, 32, true);
        int[] px = new int[32 * 32];
        small.getPixels(px, 0, 32, 0, 0, 32, 32);
        // 12 Farbtoene mal 3 Helligkeiten, dazu 3 Graustufen
        double[] weight = new double[39], r = new double[39], g = new double[39], b = new double[39];
        float[] hsv = new float[3];
        for (int c : px) {
            Color.colorToHSV(c, hsv);
            int light = Math.min(2, (int) (hsv[2] * 3));
            boolean grey = hsv[1] < 0.18f || hsv[2] < 0.12f;
            int k = grey ? 36 + light : Math.min(11, (int) (hsv[0] / 30)) * 3 + light;
            double w = grey ? 0.35 : 0.5 + hsv[1] * hsv[2];
            weight[k] += w;
            r[k] += w * Color.red(c);
            g[k] += w * Color.green(c);
            b[k] += w * Color.blue(c);
        }
        int best = 0;
        for (int k = 1; k < 39; k++) if (weight[k] > weight[best]) best = k;
        double w = Math.max(weight[best], 1e-6);
        Color.RGBToHSV((int) (r[best] / w), (int) (g[best] / w), (int) (b[best] / w), hsv);
        hsv[2] = Math.max(0.16f, Math.min(0.88f, hsv[2]));
        return Color.HSVToColor(hsv);
    }

    private static void write(File file, byte[] data) {
        File temp = new File(file.getPath() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(temp)) {
            out.write(data);
        } catch (IOException e) {
            Log.w("MuslyWidgets", file.getName() + ": " + e);
            return;
        }
        temp.renameTo(file);
    }
}
