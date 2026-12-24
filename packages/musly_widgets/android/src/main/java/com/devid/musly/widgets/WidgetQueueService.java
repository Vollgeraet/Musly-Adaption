package com.devid.musly.widgets;

import android.content.Context;
import android.content.Intent;
import android.view.View;
import android.widget.RemoteViews;
import android.widget.RemoteViewsService;

/** Liefert die Zeilen der Warteschlange. */
public final class WidgetQueueService extends RemoteViewsService {
    @Override
    public RemoteViewsFactory onGetViewFactory(Intent intent) {
        return new Rows(getApplicationContext());
    }

    private static final class Rows implements RemoteViewsFactory {
        private final Context context;
        private String[] rows = new String[0];
        private int current;
        private WidgetLook look;

        Rows(Context context) {
            this.context = context;
        }

        @Override
        public void onCreate() {}

        @Override
        public void onDataSetChanged() {
            rows = WidgetStore.loadQueue(context);
            current = WidgetStore.prefs(context).getInt("index", -1);
            look = WidgetLook.of(context);
        }

        @Override
        public void onDestroy() {}

        @Override
        public int getCount() {
            return rows.length / 2;
        }

        @Override
        public RemoteViews getViewAt(int i) {
            // Android fragt manchmal noch nach Zeilen, die es nicht mehr gibt.
            if (look == null || i < 0 || i >= getCount()) return getLoadingView();
            boolean playing = i == current;
            RemoteViews v = new RemoteViews(context.getPackageName(), R.layout.musly_widget_row);
            v.setTextViewText(R.id.row_title, rows[2 * i]);
            v.setTextViewText(R.id.row_artist, rows[2 * i + 1]);
            v.setTextViewText(R.id.row_number, String.valueOf(i + 1));
            v.setViewVisibility(R.id.row_number, playing ? View.GONE : View.VISIBLE);
            v.setViewVisibility(R.id.row_playing, playing ? View.VISIBLE : View.GONE);
            look.text(v, R.id.row_title, playing ? 255 : 210);
            look.text(v, R.id.row_artist, playing ? 210 : 150);
            look.text(v, R.id.row_number, 150);
            look.icon(v, R.id.row_playing, 255);
            v.setOnClickFillInIntent(R.id.row, new Intent().putExtra("index", i));
            return v;
        }

        @Override
        public RemoteViews getLoadingView() {
            RemoteViews v = new RemoteViews(context.getPackageName(), R.layout.musly_widget_row);
            v.setTextViewText(R.id.row_title, "");
            v.setTextViewText(R.id.row_artist, "");
            v.setViewVisibility(R.id.row_playing, View.GONE);
            return v;
        }

        @Override
        public int getViewTypeCount() {
            return 1;
        }

        @Override
        public long getItemId(int i) {
            return i;
        }

        @Override
        public boolean hasStableIds() {
            return false;
        }
    }
}
