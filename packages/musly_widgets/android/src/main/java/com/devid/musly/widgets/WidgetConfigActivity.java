package com.devid.musly.widgets;

import android.animation.ValueAnimator;
import android.app.Activity;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.BaseAdapter;
import android.widget.CheckBox;
import android.widget.CompoundButton;
import android.widget.FrameLayout;
import android.widget.ListView;
import android.widget.RadioGroup;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

/**
 * Musly-Adaption 1.34.0: Einstellungen der Widgets vor dem Hintergrundbild (Vorbild Musicolet).
 *
 * <p>Wird aus Musly und vom Startbildschirm geoeffnet und kehrt immer dorthin zurueck, wo sie
 * geoeffnet wurde. Braucht die Flutter-Seite nicht, Musly muss dafuer also nicht laufen.
 */
public final class WidgetConfigActivity extends Activity implements WidgetRenderer.Listener {
    static final String FROM_APP = "fromApp";
    private static final String TAB = "tab";

    private static final int[] TABS = {R.id.tab_simple, R.id.tab_advanced, R.id.tab_queue};
    /** Gleiche Reihenfolge wie die THEME_-Werte in WidgetStore. */
    private static final int[] THEMES = {R.id.theme_light, R.id.theme_dark, R.id.theme_system,
        R.id.theme_cover, R.id.theme_wallpaper};
    private static final int[] PARTS =
        {R.id.part_art, R.id.part_playlist, R.id.part_favorite, R.id.part_seek};
    private static final String[] PART_KEYS = {"_art", "_playlist", "_favorite", "_seek"};
    /** Der Regler geht in Schritten von fuenf Prozent. */
    private static final int STEP = 5;

    private SharedPreferences prefs;
    private String kind = WidgetRenderer.SIMPLE;
    private FrameLayout stage;
    private int insetTop;
    /** 0 = Einstellungen unten, 1 = hochgezogen. */
    private float raised;
    /** Das Haekchen wird gerade von hier gesetzt, nicht vom Nutzer. */
    private boolean filling;
    private boolean pinning;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        int id = getIntent().getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID);
        // Ohne dieses OK verwirft der Startbildschirm ein neues Widget wieder. Es gilt auch fuer
        // "Zurueck", denn jede Aenderung ist sofort gespeichert.
        setResult(RESULT_OK, new Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id));
        prefs = WidgetStore.prefs(this);
        setContentView(R.layout.musly_widget_settings);
        stage = findViewById(R.id.stage);
        edgeToEdge();

        setUpThemes();
        setUpTransparency();
        setUpParts();
        for (int i = 0; i < TABS.length; i++) {
            final String tab = WidgetRenderer.KINDS[i];
            findViewById(TABS[i]).setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    select(tab);
                }
            });
        }
        findViewById(R.id.arrow).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                togglePanel();
            }
        });
        findViewById(R.id.done).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                finish();
            }
        });
        View add = findViewById(R.id.add);
        // Vom Startbildschirm aus liegt das Widget ja schon dort.
        add.setVisibility(getIntent().getBooleanExtra(FROM_APP, false) ? View.VISIBLE : View.GONE);
        add.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                addToHome();
            }
        });

        String saved = state == null ? null : state.getString(TAB);
        select(saved != null ? saved : kindOf(id));
        // Beim Hinzufuegen ueber diesen Weg schickt Android kein eigenes Update.
        WidgetRenderer.updateAll(getApplicationContext(), true);
        MuslyWidgetsPlugin.widgetsChanged();
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putString(TAB, kind);
    }

    @Override
    protected void onStart() {
        super.onStart();
        WidgetRenderer.listener = this;
        showPreview();
    }

    @Override
    protected void onResume() {
        super.onResume();
        pinning = false;
    }

    @Override
    protected void onStop() {
        if (WidgetRenderer.listener == this) WidgetRenderer.listener = null;
        super.onStop();
    }

    /** Home-Taste: sonst laege dieser Bildschirm beim naechsten Oeffnen noch ueber Musly. */
    @Override
    protected void onUserLeaveHint() {
        super.onUserLeaveHint();
        if (!pinning) finish();
    }

    /** Neuer Titel oder neues Cover. */
    @Override
    public void onWidgetsDrawn() {
        showPreview();
    }

    /** Das Widget, dessen Einstellungen der Startbildschirm geoeffnet hat. */
    private String kindOf(int id) {
        AppWidgetManager manager = AppWidgetManager.getInstance(this);
        AppWidgetProviderInfo info = manager == null || id == AppWidgetManager.INVALID_APPWIDGET_ID
            ? null : manager.getAppWidgetInfo(id);
        if (info != null) {
            for (String k : WidgetRenderer.KINDS) {
                if (WidgetRenderer.provider(k).getName().equals(info.provider.getClassName())) {
                    return k;
                }
            }
        }
        return WidgetRenderer.SIMPLE;
    }

    // -- Einstellungen ----------------------------------------------------------------------------

    private void setUpThemes() {
        RadioGroup group = findViewById(R.id.themes);
        int theme = prefs.getInt("theme", WidgetStore.THEME_SYSTEM);
        group.check(THEMES[Math.max(0, Math.min(THEMES.length - 1, theme))]);
        group.setOnCheckedChangeListener(new RadioGroup.OnCheckedChangeListener() {
            @Override
            public void onCheckedChanged(RadioGroup g, int checked) {
                for (int i = 0; i < THEMES.length; i++) {
                    if (THEMES[i] == checked) prefs.edit().putInt("theme", i).apply();
                }
                redraw();
            }
        });
    }

    private void setUpTransparency() {
        final TextView label = findViewById(R.id.percent);
        SeekBar bar = findViewById(R.id.transparency);
        int percent = prefs.getInt("transparency", 0);
        bar.setProgress(Math.round(percent / (float) STEP));
        label.setText(percent + "%");
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            private boolean dragging;

            @Override
            public void onProgressChanged(SeekBar b, int progress, boolean fromUser) {
                label.setText(progress * STEP + "%");
                if (!fromUser) return;
                prefs.edit().putInt("transparency", progress * STEP).apply();
                if (dragging) showPreview();
                else redraw();
            }

            @Override
            public void onStartTrackingTouch(SeekBar b) {
                dragging = true;
            }

            /** Die echten Widgets erst beim Loslassen, sonst ruckelt es. */
            @Override
            public void onStopTrackingTouch(SeekBar b) {
                dragging = false;
                redraw();
            }
        });
    }

    private void setUpParts() {
        for (int i = 0; i < PARTS.length; i++) {
            final String key = PART_KEYS[i];
            CheckBox box = findViewById(PARTS[i]);
            // Sonst setzt Android beim Drehen die Haekchen des vorigen Reiters.
            box.setSaveEnabled(false);
            box.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
                @Override
                public void onCheckedChanged(CompoundButton b, boolean on) {
                    if (filling) return;
                    prefs.edit().putBoolean(kind + key, on).apply();
                    redraw();
                }
            });
        }
    }

    private void select(String tab) {
        kind = tab;
        for (int i = 0; i < TABS.length; i++) {
            findViewById(TABS[i]).setSelected(WidgetRenderer.KINDS[i].equals(tab));
        }
        final View selected = findViewById(TABS[tab.equals(WidgetRenderer.SIMPLE) ? 0
            : tab.equals(WidgetRenderer.ADVANCED) ? 1 : 2]);
        final View scroller = findViewById(R.id.tabs);
        scroller.post(new Runnable() {
            @Override
            public void run() {
                int middle = selected.getLeft() - (scroller.getWidth() - selected.getWidth()) / 2;
                scroller.scrollTo(Math.max(0, middle), 0);
            }
        });
        filling = true;
        for (int i = 0; i < PARTS.length; i++) {
            CheckBox box = findViewById(PARTS[i]);
            box.setVisibility(WidgetRenderer.hasPart(kind, PART_KEYS[i]) ? View.VISIBLE : View.GONE);
            box.setChecked(WidgetRenderer.shows(prefs, kind, PART_KEYS[i]));
        }
        filling = false;
        layoutStage();
        showPreview();
    }

    private void addToHome() {
        pinning = MuslyWidgetsPlugin.pin(this, kind);
        if (!pinning) {
            Toast.makeText(this, R.string.musly_widget_no_pin, Toast.LENGTH_LONG).show();
        }
    }

    /** Alle echten Widgets; die Vorschau kommt ueber onWidgetsDrawn mit. */
    private void redraw() {
        WidgetRenderer.updateAll(getApplicationContext(), true);
    }

    // -- Vorschau ---------------------------------------------------------------------------------

    /** Dieselbe Zeichnung, die auch der Startbildschirm bekommt. */
    private void showPreview() {
        stage.removeAllViews();
        try {
            View view = WidgetRenderer.build(getApplicationContext(), kind, true)
                .apply(this, stage);
            if (kind.equals(WidgetRenderer.QUEUE)) {
                ListView list = view.findViewById(R.id.list);
                list.setAdapter(new Rows(getApplicationContext()));
                list.setSelection(Math.max(0, prefs.getInt("index", 0)));
            }
            int[] size = previewSize();
            stage.addView(view, new FrameLayout.LayoutParams(size[0], size[1], Gravity.CENTER));
        } catch (RuntimeException e) {
            Log.w("MuslyWidgets", "Vorschau: " + e);
        }
    }

    /** So gross wie das Widget auf dem Startbildschirm; liegt dort keines, die uebliche Groesse. */
    private int[] previewSize() {
        Configuration screen = getResources().getConfiguration();
        boolean queue = kind.equals(WidgetRenderer.QUEUE);
        int width = 360, height = queue ? 250 : 72;
        int[] ids = WidgetRenderer.ids(this, kind);
        if (ids.length > 0 && screen.orientation == Configuration.ORIENTATION_PORTRAIT) {
            Bundle o = AppWidgetManager.getInstance(this).getAppWidgetOptions(ids[0]);
            int w = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH);
            int h = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT);
            // Manche Startbildschirme melden hier Unsinn oder gar nichts.
            if (w >= 180) width = w;
            if (h >= (queue ? 150 : 56)) height = h;
        }
        return new int[] {
            px(Math.min(width, screen.screenWidthDp - 32)),
            px(Math.min(height, stageDp(0) - 24))
        };
    }

    /** Hoehe des Bereichs fuer die Vorschau. */
    private int stageDp(float raised) {
        int down = Math.min(360, getResources().getConfiguration().screenHeightDp * 43 / 100);
        int up = kind.equals(WidgetRenderer.QUEUE) ? down : Math.min(down, 104);
        return Math.round(down + (up - down) * raised);
    }

    private void layoutStage() {
        ViewGroup.LayoutParams p = stage.getLayoutParams();
        p.height = px(stageDp(raised)) + insetTop;
        stage.setPadding(0, insetTop, 0, 0);
        stage.setLayoutParams(p);
    }

    /** Der Pfeil holt die Einstellungen hoeher, das Widget bleibt sichtbar. */
    private void togglePanel() {
        ValueAnimator a = ValueAnimator.ofFloat(raised, raised < 0.5f ? 1 : 0);
        a.setDuration(220);
        a.addUpdateListener(new ValueAnimator.AnimatorUpdateListener() {
            @Override
            public void onAnimationUpdate(ValueAnimator animation) {
                raised = (Float) animation.getAnimatedValue();
                findViewById(R.id.arrow_icon).setRotation(180 * raised);
                layoutStage();
            }
        });
        a.start();
    }

    private int px(int dp) {
        return Math.round(dp * getResources().getDisplayMetrics().density);
    }

    // -- Systemleisten ----------------------------------------------------------------------------

    @SuppressWarnings("deprecation")
    private void edgeToEdge() {
        getWindow().setStatusBarColor(Color.TRANSPARENT);
        getWindow().setNavigationBarColor(Color.TRANSPARENT);
        if (Build.VERSION.SDK_INT >= 29) getWindow().setNavigationBarContrastEnforced(false);
        View root = findViewById(R.id.root);
        root.setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
            | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        root.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                insetTop = insets.getSystemWindowInsetTop();
                v.setPadding(insets.getSystemWindowInsetLeft(), 0,
                    insets.getSystemWindowInsetRight(), 0);
                findViewById(R.id.panel).setPadding(0, 0, 0, insets.getSystemWindowInsetBottom());
                layoutStage();
                return insets;
            }
        });
    }

    /** Die Zeilen der Warteschlange, gezeichnet wie auf dem Startbildschirm. */
    private static final class Rows extends BaseAdapter {
        private final Context context;
        private final WidgetQueueService.Rows rows;

        Rows(Context context) {
            this.context = context;
            rows = new WidgetQueueService.Rows(context);
            rows.onDataSetChanged();
        }

        @Override
        public int getCount() {
            return rows.getCount();
        }

        @Override
        public Object getItem(int i) {
            return null;
        }

        @Override
        public long getItemId(int i) {
            return i;
        }

        @Override
        public View getView(int i, View old, ViewGroup parent) {
            return rows.getViewAt(i).apply(context, parent);
        }
    }
}
