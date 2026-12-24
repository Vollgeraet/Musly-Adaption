package com.devid.musly.widgets;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Eine Taste oder Zeile wurde angetippt. */
public final class WidgetActionReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String name = intent.getAction();
        if (name == null) return;
        final PendingResult result = goAsync();
        MuslyWidgetsPlugin.dispatch(context.getApplicationContext(), name,
            intent.getIntExtra("index", -1), new Runnable() {
                @Override
                public void run() {
                    result.finish();
                }
            });
    }
}
