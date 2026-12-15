package org.drh.steam;

import android.content.Context;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.util.Log;

/**
 * Keeps Wi-Fi out of power-save while the game is in front. In power-save the phone's Wi-Fi sleeps
 * between beacons and holds incoming packets, which shows as 100-300 ms lag spikes in fights.
 * Android 10+ gets the low-latency lock (only active while the app is in front with the screen on);
 * older versions the high-performance one. Released when the game goes to the background.
 */
final class NetBoost {
	private static WifiManager.WifiLock lock;

	static synchronized void hold(Context context, boolean on) {
		try {
			if (lock == null) {
				WifiManager wifi = (WifiManager) context.getApplicationContext().getSystemService(Context.WIFI_SERVICE);
				if (wifi == null) return;
				int mode = Build.VERSION.SDK_INT >= 29 ? WifiManager.WIFI_MODE_FULL_LOW_LATENCY : WifiManager.WIFI_MODE_FULL_HIGH_PERF;
				lock = wifi.createWifiLock(mode, "DRH:game");
				lock.setReferenceCounted(false);
			}
			if (on && !lock.isHeld()) {
				lock.acquire();
				Log.i("DRHNet", "Wi-Fi low-latency lock on");
			} else if (!on && lock.isHeld()) {
				lock.release();
				Log.i("DRHNet", "Wi-Fi low-latency lock off");
			}
		} catch (RuntimeException e) {
			Log.w("DRHNet", "Wi-Fi lock not available: " + e);
		}
	}

	private NetBoost() {}
}
