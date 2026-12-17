package com.destinovacall.app;

import android.app.Activity;
import android.os.Build;
import android.os.PowerManager;
import android.view.Display;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import androidx.annotation.RequiresApi;

/** Ask for a smooth display mode during gestures. Android still decides the actual rate. */
final class MobileDisplay {
    interface HeatListener { void changed(int level); }

    private final Window window;
    private final View view;
    private final PowerManager power;
    private final HeatListener listener;
    private final Runnable release = () -> request(0);
    private Runnable stopThermal;
    private int heat;
    private boolean boosted;
    private boolean closed;

    MobileDisplay(Activity activity, HeatListener listener) {
        window = activity.getWindow();
        view = window.getDecorView();
        power = (PowerManager) activity.getSystemService(Activity.POWER_SERVICE);
        this.listener = listener;
        if (Build.VERSION.SDK_INT >= 29) stopThermal = Thermal.watch(power, this::onHeat);
    }

    int heat() { return heat; }

    private void onHeat(int level) {
        if (closed || level == heat) return;
        heat = level;
        if (heat >= 3) pause();
        listener.changed(heat);
    }

    void touch(int action) {
        if (closed) return;
        if (action == MotionEvent.ACTION_DOWN) {
            view.removeCallbacks(release);
            if (heat >= 3 || power.isPowerSaveMode()) {
                request(0);
                return;
            }
            Display display = view.getDisplay();
            if (display == null) return;
            Display.Mode current = display.getMode();
            float best = 0;
            for (Display.Mode mode : display.getSupportedModes()) {
                float hz = mode.getRefreshRate();
                if (mode.getPhysicalWidth() == current.getPhysicalWidth()
                        && mode.getPhysicalHeight() == current.getPhysicalHeight()
                        && hz > 60.5f && hz <= 120.5f && hz > best) best = hz;
            }
            // Never request a downgrade on a phone already running above 120 Hz.
            request(current.getRefreshRate() > 120.5f ? 0 : best);
        } else if (boosted && (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL)) {
            // Leave time for the fling or page transition, then let idle refresh fall.
            view.postDelayed(release, 1500);
        }
    }

    private void request(float rate) {
        WindowManager.LayoutParams params = window.getAttributes();
        if (params.preferredRefreshRate != rate && (rate > 0 || boosted)) {
            params.preferredRefreshRate = rate;
            window.setAttributes(params);
        }
        boosted = rate > 0;
    }

    void pause() {
        view.removeCallbacks(release);
        request(0);
    }

    void close() {
        closed = true;
        pause();
        if (stopThermal != null) stopThermal.run();
    }

    // Isolate API 29-only classes from older Android versions.
    @RequiresApi(Build.VERSION_CODES.Q)
    private static class Thermal {
        static Runnable watch(PowerManager power, HeatListener listener) {
            PowerManager.OnThermalStatusChangedListener changed = listener::changed;
            power.addThermalStatusListener(changed);
            changed.onThermalStatusChanged(power.getCurrentThermalStatus());
            return () -> power.removeThermalStatusListener(changed);
        }
    }
}
