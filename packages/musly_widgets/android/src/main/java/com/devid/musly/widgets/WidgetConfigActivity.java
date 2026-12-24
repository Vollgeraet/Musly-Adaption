package com.devid.musly.widgets;

import android.appwidget.AppWidgetManager;
import android.content.Intent;
import android.os.Bundle;

/** Vom Startbildschirm beim Hinzufuegen oder ueber "Widget-Einstellungen" geoeffnet. */
public final class WidgetConfigActivity extends WidgetPageActivity {
    @Override
    protected void onCreate(Bundle state) {
        int id = getIntent().getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID);
        // Ohne dieses OK verwirft der Startbildschirm das neue Widget wieder.
        setResult(RESULT_OK, new Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id));
        // Beim Hinzufuegen ueber diesen Weg schickt Android kein eigenes Update.
        WidgetRenderer.updateAll(getApplicationContext(), true);
        super.onCreate(state);
    }

    @Override
    String page() {
        return "widgets";
    }
}
