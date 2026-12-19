package org.drh.steam;

import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.PerformanceHintManager;
import android.util.Log;

/**
 * Android's performance hints (ADPF, Android 12+): tells the CPU governor how long a frame may take
 * and how long the game thread really worked, so it gets the fast cores and clocks it needs, instead of
 * ramping up only after frames were already late. Called by the game thread (android.boost.Booster).
 */
public final class PerfHint {
	private static volatile Object session;
	// The report is a call to the system, which now and then took over a millisecond: not on the game thread
	private static Handler handler;
	private static volatile long worked;
	private static final Runnable send = new Runnable() {
		@Override public void run() {
			Object current = session;
			if (Build.VERSION.SDK_INT < 31 || current == null) return;
			try {
				((PerformanceHintManager.Session) current).reportActualWorkDuration(worked);
			} catch (RuntimeException e) {
				session = null;
			}
		}
	};

	/** Opens the session for the calling thread (the game thread). False where not supported. */
	public static boolean start(int targetFps) {
		if (Build.VERSION.SDK_INT < 31 || targetFps <= 0) return false;
		try {
			Context context = org.haxe.extension.Extension.mainActivity;
			if (context == null) return false;
			PerformanceHintManager manager = (PerformanceHintManager) context.getSystemService(Context.PERFORMANCE_HINT_SERVICE);
			if (manager == null) return false;
			int[] tids = threads();
			PerformanceHintManager.Session s = manager.createHintSession(tids, 1_000_000_000L / targetFps);
			if (s != null) {
				HandlerThread thread = new HandlerThread("PerfHint");
				thread.start();
				handler = new Handler(thread.getLooper());
			}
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
		if (session == null || handler == null || micros <= 0) return;
		worked = micros * 1000L;
		handler.removeCallbacks(send);
		handler.post(send);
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

	/** The calling thread and the one that runs the OpenGL calls (lime's GLThread), when it has started. */
	private static int[] threads() {
		int own = android.os.Process.myTid();
		java.io.File[] tasks = new java.io.File("/proc/self/task").listFiles();
		int gl = 0;
		if (tasks != null) for (java.io.File task : tasks) {
			try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.FileReader(new java.io.File(task, "comm")))) {
				int tid = Integer.parseInt(task.getName());
				// the driver's own threads, started by it, carry its name too: it is the first
				if ("GLThread".equals(reader.readLine()) && (gl == 0 || tid < gl)) gl = tid;
			} catch (java.io.IOException | NumberFormatException e) {
				// a thread that has just ended
			}
		}
		return gl != 0 ? new int[] { own, gl } : new int[] { own };
	}

	private PerfHint() {}
}
