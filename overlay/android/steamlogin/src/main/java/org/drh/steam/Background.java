package org.drh.steam;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.util.Log;

/**
 * Keeps the game connected while it is in the background. SDL normally stops the game loop on
 * pause, so the game stops answering its server and the connection drops at once. Here:
 * - SDL_ANDROID_BLOCK_ON_PAUSE=0: the loop keeps running (android.BackgroundLoop.hx draws nothing
 *   and drops to 10 fps meanwhile);
 * - this foreground service, with its notification, keeps Android from freezing or closing the
 *   process; a partial wake lock keeps the CPU awake and a Wi-Fi lock keeps Wi-Fi from sleeping with
 *   the screen off, until the player comes back (KEEP_HOURS at most, so a forgotten game does not
 *   drain the battery for days). The game frees what memory it can on the way out (BackgroundLoop),
 *   so Android has less reason to pick it when memory runs short.
 * - The battery-optimisation exemption (asked once, LauncherActivity) stops Android and phone makers'
 *   battery savers from cutting the network or closing the app in the background.
 */
public final class Background extends Service {
	private static final String TAG = "DRHBackground";
	private static final String CHANNEL = "background";
	private static final int NOTIFICATION = 7301;
	static final int KEEP_HOURS = 8;

	private static volatile boolean inBackground;
	private PowerManager.WakeLock wakeLock;
	private android.net.wifi.WifiManager.WifiLock wifiLock;
	private final Handler handler = new Handler(Looper.getMainLooper());

	public static void beforeSdl() {
		try {
			android.system.Os.setenv("SDL_ANDROID_BLOCK_ON_PAUSE", "0", true);
		} catch (Exception e) {
			Log.w(TAG, "Could not keep the game loop running in the background", e);
		}
	}

	/** The game's activity paused: the login and mods screens over it do not count. */
	public static void paused(Activity activity) {
		if (!ModLauncher.played || activity.isFinishing()) return;
		inBackground = true;
		try {
			Intent intent = new Intent(activity, Background.class);
			if (Build.VERSION.SDK_INT >= 26) activity.startForegroundService(intent);
			else activity.startService(intent);
		} catch (Exception e) {
			// Android 12+ may refuse a start from the background: the game then pauses as before.
			Log.w(TAG, "Background service refused", e);
		}
	}

	public static void resumed(Activity activity) {
		DisplayRate.reapply(activity);
		if (!inBackground) return;
		inBackground = false;
		activity.stopService(new Intent(activity, Background.class));
	}

	@Override
	public int onStartCommand(Intent intent, int flags, int startId) {
		NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
		if (Build.VERSION.SDK_INT >= 26 && nm != null && nm.getNotificationChannel(CHANNEL) == null) {
			NotificationChannel channel = new NotificationChannel(CHANNEL, "Staying connected", NotificationManager.IMPORTANCE_LOW);
			channel.setShowBadge(false);
			nm.createNotificationChannel(channel);
		}
		Intent open = getPackageManager().getLaunchIntentForPackage(getPackageName());
		PendingIntent tap = open == null ? null
				: PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
		Notification.Builder b = Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(this, CHANNEL) : new Notification.Builder(this);
		b.setSmallIcon(getApplicationInfo().icon)
				.setContentTitle("Dungeon Rampage is still connected")
				.setContentText("Running in the background so you stay logged in. Tap to go back.")
				.setOngoing(true);
		if (tap != null) b.setContentIntent(tap);
		try {
			if (Build.VERSION.SDK_INT >= 34) {
				startForeground(NOTIFICATION, b.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
			} else {
				startForeground(NOTIFICATION, b.build());
			}
		} catch (Exception e) {
			Log.w(TAG, "Could not go foreground", e);
			stopSelf();
			return START_NOT_STICKY;
		}
		if (wakeLock == null) {
			PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
			wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "DRH:background");
			wakeLock.setReferenceCounted(false);
		}
		wakeLock.acquire(KEEP_HOURS * 3_600_000L);
		try {
			if (wifiLock == null) {
				android.net.wifi.WifiManager wm = (android.net.wifi.WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
				if (wm != null) {
					wifiLock = wm.createWifiLock(android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF, "DRH:background");
					wifiLock.setReferenceCounted(false);
				}
			}
			if (wifiLock != null) wifiLock.acquire();
		} catch (Exception e) {
			Log.w(TAG, "No Wi-Fi lock", e);
		}
		handler.removeCallbacksAndMessages(null);
		handler.postDelayed(this::stopSelf, KEEP_HOURS * 3_600_000L);
		Log.i(TAG, "Kept connected in the background (up to " + KEEP_HOURS + " h)");
		return START_NOT_STICKY;
	}

	@Override
	public void onDestroy() {
		handler.removeCallbacksAndMessages(null);
		if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
		if (wifiLock != null && wifiLock.isHeld()) wifiLock.release();
		Log.i(TAG, "Background keep-alive off");
		super.onDestroy();
	}

	@Override
	public IBinder onBind(Intent intent) {
		return null;
	}
}
