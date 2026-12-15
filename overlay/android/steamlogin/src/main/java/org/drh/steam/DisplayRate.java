package org.drh.steam;

import android.app.Activity;
import android.os.Build;
import android.util.Log;
import android.view.Display;
import android.view.WindowManager;

import org.haxe.extension.Extension;

/**
 * Phones with 90/120/144 Hz screens run apps at 60 Hz unless the app asks for more. This picks the
 * screen mode with the highest refresh rate at the current resolution, so the game's FPS setting
 * can go above 60. Returns that refresh rate (0 when unknown).
 */
public final class DisplayRate {
	private static final String TAG = "DRHDisplay";
	private static volatile float highest;
	private static volatile int modeId = -1;

	public static float requestHighest() {
		final Activity activity = Extension.mainActivity;
		if (activity == null || Build.VERSION.SDK_INT < 23) return 0;
		try {
			Display display = activity.getWindowManager().getDefaultDisplay();
			Display.Mode current = display.getMode();
			Display.Mode best = current;
			for (Display.Mode m : display.getSupportedModes()) {
				if (m.getPhysicalWidth() == current.getPhysicalWidth() && m.getPhysicalHeight() == current.getPhysicalHeight()
						&& m.getRefreshRate() > best.getRefreshRate()) best = m;
			}
			modeId = best.getModeId();
			highest = best.getRefreshRate();
			activity.runOnUiThread(() -> apply(activity));
			Log.i(TAG, "Display " + current.getRefreshRate() + " Hz, asking for " + highest + " Hz");
			return highest;
		} catch (Exception e) {
			Log.w(TAG, "Display modes unavailable: " + e);
			return 0;
		}
	}

	/** Back from the background (or a dialog): some phones drop the window to 60 Hz meanwhile. */
	public static void reapply(Activity activity) {
		if (modeId >= 0) apply(activity);
	}

	private static void apply(Activity activity) {
		try {
			WindowManager.LayoutParams lp = activity.getWindow().getAttributes();
			lp.preferredDisplayModeId = modeId;
			lp.preferredRefreshRate = highest;
			activity.getWindow().setAttributes(lp);
		} catch (Exception e) {
			Log.w(TAG, "Could not set the display mode: " + e);
		}
	}
}
