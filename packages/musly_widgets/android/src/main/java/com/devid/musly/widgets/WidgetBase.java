package com.devid.musly.widgets;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;

abstract class WidgetBase extends AppWidgetProvider {
    abstract String kind();

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        WidgetRenderer.update(context.getApplicationContext(), kind(), true);
        MuslyWidgetsPlugin.widgetsChanged();
    }
}
