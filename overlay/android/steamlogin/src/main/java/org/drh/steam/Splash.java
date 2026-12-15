package org.drh.steam;

import android.app.Activity;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;

/**
 * What the app shows from its start until the login or mods screen is up (ModLauncher), instead of
 * the empty game surface: the app icon and a small spinner on the launcher's dark background.
 */
public final class Splash {
	private static View view;

	private Splash() {}

	/** MainActivity.onCreate, after the game's own view is set. */
	public static void show(Activity activity) {
		try {
			float d = activity.getResources().getDisplayMetrics().density;
			FrameLayout root = new FrameLayout(activity);
			root.setBackgroundColor(Color.rgb(0x0f, 0x10, 0x14));
			root.setClickable(true);
			LinearLayout column = new LinearLayout(activity);
			column.setOrientation(LinearLayout.VERTICAL);
			column.setGravity(Gravity.CENTER_HORIZONTAL);
			ImageView icon = new ImageView(activity);
			icon.setImageDrawable(activity.getPackageManager().getApplicationIcon(activity.getPackageName()));
			column.addView(icon, new LinearLayout.LayoutParams((int) (96 * d), (int) (96 * d)));
			ProgressBar spin = new ProgressBar(activity);
			spin.setIndeterminate(true);
			spin.setIndeterminateTintList(ColorStateList.valueOf(Color.rgb(0xf0, 0x7a, 0x37)));
			LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams((int) (32 * d), (int) (32 * d));
			lp.topMargin = (int) (24 * d);
			column.addView(spin, lp);
			root.addView(column, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
					ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));
			activity.addContentView(root, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
					ViewGroup.LayoutParams.MATCH_PARENT));
			view = root;
		} catch (Exception ignored) {
			// the plain game surface, as before
		}
	}

	/**
	 * The login and mods screens: portrait, unless auto-rotate is on, then they turn with the phone.
	 * Follows the auto-rotate switch while the screen is open.
	 */
	public static void orient(Activity activity) {
		apply(activity);
		android.database.ContentObserver watch = new android.database.ContentObserver(new android.os.Handler(android.os.Looper.getMainLooper())) {
			@Override
			public void onChange(boolean self) {
				if (!activity.isFinishing()) apply(activity);
			}
		};
		activity.getContentResolver().registerContentObserver(
				android.provider.Settings.System.getUriFor(android.provider.Settings.System.ACCELEROMETER_ROTATION), false, watch);
		activity.getApplication().registerActivityLifecycleCallbacks(new android.app.Application.ActivityLifecycleCallbacks() {
			@Override public void onActivityDestroyed(Activity a) {
				if (a != activity) return;
				activity.getContentResolver().unregisterContentObserver(watch);
				activity.getApplication().unregisterActivityLifecycleCallbacks(this);
			}
			@Override public void onActivityCreated(Activity a, android.os.Bundle b) {}
			@Override public void onActivityStarted(Activity a) {}
			@Override public void onActivityResumed(Activity a) {}
			@Override public void onActivityPaused(Activity a) {}
			@Override public void onActivityStopped(Activity a) {}
			@Override public void onActivitySaveInstanceState(Activity a, android.os.Bundle b) {}
		});
	}

	private static void apply(Activity activity) {
		boolean auto = android.provider.Settings.System.getInt(activity.getContentResolver(),
				android.provider.Settings.System.ACCELEROMETER_ROTATION, 0) == 1;
		activity.setRequestedOrientation(auto ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
				: android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
	}

	/** The player pressed Play (or a reload went straight in): the game's own loading screen follows. */
	public static void hide() {
		final View v = view;
		if (v == null) return;
		view = null;
		v.post(() -> {
			if (v.getParent() instanceof ViewGroup) ((ViewGroup) v.getParent()).removeView(v);
		});
	}
}
