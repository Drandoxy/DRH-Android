package org.drh.steam;

import android.app.Activity;
import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;

import java.io.File;

import org.haxe.extension.Extension;

/**
 * Called by the game (android.ModLauncher.hx) before it boots: signs in to Steam first, then shows
 * LauncherActivity, the mods screen, and returns when the player taps Play. Returns the mods
 * folder (the game's --mods-dir), or "" to play without mods.
 *
 * The game thread polls (sleeping, so the GC never waits on it); the screens run on Android's UI thread.
 */
public final class ModLauncher {
	private static final String TAG = "DRHMods";

	static volatile boolean played;
	static volatile boolean launcherOpen;
	private static volatile boolean watching;

	private ModLauncher() {}

	/** The mods folder: <app files>/mods, kept through app updates. */
	static File modsDir(Context context) {
		return new File(context.getFilesDir(), "mods");
	}

	private static volatile String result;
	private static volatile boolean begun;

	/** Starts the login, then the mods screen, on a thread of its own; poll() gives the outcome. */
	public static synchronized void begin() {
		if (begun) return;
		begun = true;
		Thread t = new Thread(() -> {
			String r = awaitPlay();
			Splash.hide();
			result = r;
		}, "DRH mod launcher");
		t.setDaemon(true);
		t.start();
	}

	/** "-" while the player is still on the login or mods screen, then the mods folder or "". */
	public static String poll() {
		String r = result;
		return r == null ? "-" : r;
	}

	static String awaitPlay() {
		Context context = Extension.mainContext;
		if (context == null) return "";
		final Context app = context.getApplicationContext();
		try {
			SteamSession session = SteamSession.get(app);
			// Emulator tests: a file only adb run-as can make (debug builds) skips the login.
			boolean testNoLogin = (app.getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
					&& new File(modsDir(app), ".test-no-login").exists();
			if (!testNoLogin) session.start();
			// Signed in first, as before; the login screen comes back after a failed attempt.
			while (!testNoLogin && session.state != SteamSession.STATE_LOGGED_ON) {
				if (session.state == SteamSession.STATE_FAILED && !session.loginScreenOpen) {
					Thread.sleep(800);
					if (session.state == SteamSession.STATE_FAILED && !session.loginScreenOpen) {
						session.showLogin(session.cancelledByUser ? null : session.lastError);
					}
				}
				Thread.sleep(200);
			}
			watch(app);
			File dir = modsDir(app);
			// A reload (lost connection) goes straight back in, with the mods of the last Play.
			File reload = new File(dir, RELOAD_MARK);
			boolean reloading = reload.isFile() && System.currentTimeMillis() - reload.lastModified() < 120_000;
			reload.delete();
			if (reloading) {
				played = true;
			} else {
				played = false;
				show(app);
			}
			while (!played) Thread.sleep(100);
			ModStore store = new ModStore(dir);
			if (store.enabledIds().isEmpty()) return "";
			// A file present after this run is this run's (docs/modding.md, Last-run report).
			new File(dir, "last-run.json").delete();
			return dir.getAbsolutePath();
		} catch (InterruptedException e) {
			Thread.currentThread().interrupt();
			return "";
		} catch (Exception e) {
			Log.w(TAG, "Mod launcher failed, playing without mods", e);
			return "";
		}
	}

	private static final String RELOAD_MARK = ".reload";

	/**
	 * The Reload button after a lost connection (SocketErrorState): restarts the app, which signs in
	 * again with the saved token and skips the mods screen. Does not return.
	 */
	public static void reload() {
		Context context = Extension.mainContext;
		if (context == null) return;
		try {
			File dir = modsDir(context);
			dir.mkdirs();
			new java.io.FileOutputStream(new File(dir, RELOAD_MARK)).close();
			Intent restart = new Intent(context, RestartActivity.class);
			restart.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
			restart.putExtra(RestartActivity.EXTRA_PID, android.os.Process.myPid());
			context.startActivity(restart);
		} catch (Exception e) {
			Log.w(TAG, "Reload failed", e);
		}
	}

	/** Restarts the app to the mods screen (an account switch). Does not return. */
	static void restart() {
		Context context = Extension.mainContext;
		if (context == null) return;
		Intent restart = new Intent(context, RestartActivity.class);
		restart.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
		restart.putExtra(RestartActivity.EXTRA_PID, android.os.Process.myPid());
		context.startActivity(restart);
	}

	static void show(Context context) {
		launcherOpen = true;
		Intent intent = new Intent(context, LauncherActivity.class);
		intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
		context.startActivity(intent);
	}

	/** The mods screens that exist, and whether one of the game's own activities is in front. */
	private static int screens;
	private static boolean gameInFront;
	private static final android.os.Handler MAIN = new android.os.Handler(android.os.Looper.getMainLooper());

	/** The game coming to the front (app icon, recents) before Play brings the mods screen back. */
	private static void watch(Context context) {
		if (watching || !(context instanceof Application)) return;
		watching = true;
		((Application) context).registerActivityLifecycleCallbacks(new Application.ActivityLifecycleCallbacks() {
			@Override
			public void onActivityResumed(Activity activity) {
				if (activity instanceof LauncherActivity || activity instanceof LoginActivity) return;
				gameInFront = true;
				final Context app = activity.getApplicationContext();
				if (!played && !launcherOpen) show(app);
				// Leaving the app just as the mods screen opens can cancel it: the splash would wait forever
				else if (!played) MAIN.postDelayed(() -> {
					if (!played && gameInFront && screens == 0) show(app);
				}, 2000);
			}

			@Override public void onActivityCreated(Activity a, Bundle b) {
				if (a instanceof LauncherActivity) screens++;
			}
			@Override public void onActivityStarted(Activity a) {}
			@Override public void onActivityPaused(Activity a) {
				if (!(a instanceof LauncherActivity || a instanceof LoginActivity)) gameInFront = false;
			}
			@Override public void onActivityStopped(Activity a) {}
			@Override public void onActivitySaveInstanceState(Activity a, Bundle b) {}
			@Override public void onActivityDestroyed(Activity a) {
				if (a instanceof LauncherActivity) screens--;
			}
		});
	}
}
