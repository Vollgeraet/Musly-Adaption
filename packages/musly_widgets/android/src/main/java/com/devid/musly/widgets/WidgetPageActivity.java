package com.devid.musly.widgets;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;

/**
 * Unsichtbarer Zwischenschritt: merkt sich die gewuenschte Seite und holt Musly dann genauso nach
 * vorn wie ein Tipp auf das App-Symbol.
 */
public final class WidgetPageActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Uri data = getIntent().getData();
        MuslyWidgetsPlugin.openPage(data == null ? "player" : data.getSchemeSpecificPart());
        Intent launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
        if (launch != null) startActivity(launch.setPackage(null));
        finish();
    }
}
