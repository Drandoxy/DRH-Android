package org.drh.steam;

import android.content.Context;
import android.os.Build;
import android.os.PerformanceHintManager;
import android.util.Log;

/**
 * Android's performance hints (ADPF, Android 12+): tells the CPU governor how long a frame may take
 * and how long the game thread really worked, so it gets the fast cores and clocks it needs, instead of
 * ramping up only after frames were already late. Called by the game thread (android.boost.Booster).
 */
public final class PerfHint {
	private static Object session;

	/** Opens the session for the calling thread (the game thread). False where not supported. */
	public static boolean start(int targetFps) {
		if (Build.VERSION.SDK_INT < 31 || targetFps <= 0) return false;
		try {
			Context context = org.haxe.extension.Extension.mainActivity;
			if (context == null) return false;
			PerformanceHintManager manager = (PerformanceHintManager) context.getSystemService(Context.PERFORMANCE_HINT_SERVICE);
			if (manager == null) return false;
			int[] tids = { android.os.Process.myTid() };
			PerformanceHintManager.Session s = manager.createHintSession(tids, 1_000_000_000L / targetFps);
			session = s;
			Log.i("DRHPerf", "performance hints on, target " + targetFps + " fps");
			return s != null;
		} catch (RuntimeException e) {
			Log.w("DRHPerf", "performance hints not available: " + e);
			return false;
		}
	}

	/** The game thread's work in the last frame, in microseconds. */
	public static void report(int micros) {
		if (Build.VERSION.SDK_INT < 31 || session == null || micros <= 0) return;
		try {
			((PerformanceHintManager.Session) session).reportActualWorkDuration(micros * 1000L);
		} catch (RuntimeException e) {
			session = null;
		}
	}

	/** After the frame rate setting changes. */
	public static void target(int fps) {
		if (Build.VERSION.SDK_INT < 31 || session == null || fps <= 0) return;
		try {
			((PerformanceHintManager.Session) session).updateTargetWorkDuration(1_000_000_000L / fps);
		} catch (RuntimeException e) {
			session = null;
		}
	}

	private PerfHint() {}
}
