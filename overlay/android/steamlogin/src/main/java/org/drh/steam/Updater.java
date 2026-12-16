package org.drh.steam;

import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInstaller;
import android.os.Build;
import android.util.Log;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;

/**
 * The app's own updates, from the GitHub repo's updates.json (written by build/Release-GitHub.sh):
 * {"stable": {"version": "21.001", "apk": "https://..."}, "dev": {...}}. Only "stable" counts, unless
 * the player turned on dev builds in the launcher's settings: then the newer of the two. The APK is
 * streamed straight into Android's installer (no copy on the phone first); Android asks the player to
 * confirm, then replaces the app (same signing key).
 */
public final class Updater {
	private static final String TAG = "DRHUpdater";
	static final String MANIFEST = "https://raw.githubusercontent.com/Drandoxy/DRH-Android/main/updates.json";
	private static final String PREFS = "drh";
	static final String KEY_AUTO_MODS = "autoUpdateMods";
	static final String KEY_DEV = "installDevBuilds";

	public static final class Release {
		public final String version;
		public final String apk;
		public final boolean dev;

		Release(String version, String apk, boolean dev) {
			this.version = version;
			this.apk = apk;
			this.dev = dev;
		}
	}

	public interface Progress {
		/** Bytes so far and in all (total -1 when unknown). */
		void update(long done, long total);
	}

	static SharedPreferences prefs(Context c) {
		return c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
	}

	static boolean autoUpdateMods(Context c) {
		return prefs(c).getBoolean(KEY_AUTO_MODS, false);
	}

	static boolean devBuilds(Context c) {
		return prefs(c).getBoolean(KEY_DEV, false);
	}

	/** The image resolution setting (1, 0.75, 0.5), kept in files/graphics.json, which the game reads. */
	static float imageScale(Context c) {
		try {
			String json = new String(java.nio.file.Files.readAllBytes(new java.io.File(c.getFilesDir(), "graphics.json").toPath()), "UTF-8");
			double v = new JSONObject(json).optDouble("imageScale", 1);
			return v >= 0.25 && v <= 1 ? (float) v : 1f;
		} catch (Exception e) {
			return 1f;
		}
	}

	static void setImageScale(Context c, float scale) {
		try {
			JSONObject o = new JSONObject();
			o.put("imageScale", (double) scale);
			java.nio.file.Files.write(new java.io.File(c.getFilesDir(), "graphics.json").toPath(), o.toString().getBytes("UTF-8"));
		} catch (Exception e) {
			Log.w(TAG, "Could not save the image resolution", e);
		}
	}

	/** This app's version, e.g. "21.000". */
	static String current(Context c) {
		try {
			return c.getPackageManager().getPackageInfo(c.getPackageName(), 0).versionName;
		} catch (Exception e) {
			return "0.000";
		}
	}

	/** 21.004 -> 21004; anything else (old "1.0.0" builds) -> 0. */
	static long number(String version) {
		if (version == null) return 0;
		String[] parts = version.trim().replaceFirst("^v", "").split("\\.");
		if (parts.length != 2) return 0;
		try {
			return Long.parseLong(parts[0]) * 1000 + Long.parseLong(parts[1]);
		} catch (NumberFormatException e) {
			return 0;
		}
	}

	/** The update this player should get, or null (none, offline). Network: call off the UI thread. */
	static Release check(Context c) {
		try {
			JSONObject all = new JSONObject(new String(fetch(MANIFEST + "?t=" + System.currentTimeMillis() / 60000), "UTF-8"));
			Release best = read(all.optJSONObject("stable"), false);
			if (devBuilds(c)) {
				Release dev = read(all.optJSONObject("dev"), true);
				if (dev != null && (best == null || number(dev.version) > number(best.version))) best = dev;
			}
			if (best != null && number(best.version) > number(current(c))) return best;
		} catch (Exception e) {
			Log.w(TAG, "Update check failed", e);
		}
		return null;
	}

	private static Release read(JSONObject o, boolean dev) {
		if (o == null) return null;
		String v = o.optString("version", ""), apk = o.optString("apk", "");
		return number(v) > 0 && apk.startsWith("https://") ? new Release(v, apk, dev) : null;
	}

	private static byte[] fetch(String url) throws Exception {
		HttpURLConnection http = open(url);
		try (InputStream in = http.getInputStream()) {
			ByteArrayOutputStream out = new ByteArrayOutputStream();
			byte[] buf = new byte[8192];
			for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
			return out.toByteArray();
		} finally {
			http.disconnect();
		}
	}

	/** GitHub release downloads redirect to another host: followed by hand, https only. */
	private static HttpURLConnection open(String url) throws Exception {
		for (int hop = 0; hop < 6; hop++) {
			HttpURLConnection http = (HttpURLConnection) new URL(url).openConnection();
			http.setInstanceFollowRedirects(false);
			http.setConnectTimeout(15000);
			http.setReadTimeout(30000);
			http.setRequestProperty("User-Agent", "DRH-Android");
			int code = http.getResponseCode();
			if (code >= 300 && code < 400) {
				String next = http.getHeaderField("Location");
				http.disconnect();
				if (next == null || !next.startsWith("https://")) throw new Exception("Bad download redirect");
				url = next;
				continue;
			}
			if (code != 200) {
				http.disconnect();
				throw new Exception("Download failed (HTTP " + code + ")");
			}
			return http;
		}
		throw new Exception("Too many download redirects");
	}

	/** Android 8+: the player must allow this app to install apps once. */
	static boolean mayInstall(Context c) {
		return Build.VERSION.SDK_INT < 26 || c.getPackageManager().canRequestPackageInstalls();
	}

	static Intent allowInstallsScreen(Context c) {
		return new Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
				android.net.Uri.parse("package:" + c.getPackageName()));
	}

	/**
	 * Downloads the release into an install session and commits it; Android then shows its confirm
	 * screen (UpdateReceiver). Blocking: call off the UI thread. cancelled() is checked while copying.
	 */
	static void install(Context c, Release r, Progress progress, java.util.function.BooleanSupplier cancelled) throws Exception {
		PackageInstaller installer = c.getPackageManager().getPackageInstaller();
		PackageInstaller.SessionParams params = new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
		params.setAppPackageName(c.getPackageName());
		HttpURLConnection http = open(r.apk);
		long total = http.getContentLengthLong();
		if (total > 0) params.setSize(total);
		int id = installer.createSession(params);
		boolean committed = false;
		try (PackageInstaller.Session session = installer.openSession(id)) {
			try (InputStream in = http.getInputStream(); OutputStream out = session.openWrite("base.apk", 0, total)) {
				byte[] buf = new byte[1 << 16];
				long done = 0, shown = 0;
				for (int n; (n = in.read(buf)) > 0; ) {
					if (cancelled.getAsBoolean()) throw new InterruptedException("Update cancelled");
					out.write(buf, 0, n);
					done += n;
					if (done - shown > (1 << 20)) {
						shown = done;
						progress.update(done, total);
					}
				}
				if (total > 0 && done != total) throw new Exception("Download incomplete");
				progress.update(done, total);
				session.fsync(out);
			}
			Intent result = new Intent(c, UpdateReceiver.class);
			int flags = PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0);
			session.commit(PendingIntent.getBroadcast(c, id, result, flags).getIntentSender());
			committed = true;
		} finally {
			http.disconnect();
			if (!committed) {
				try {
					installer.abandonSession(id);
				} catch (Exception ignored) {
					// already gone
				}
			}
		}
	}

	/** The installer's answer: its confirm screen to show, or the outcome. */
	public static final class UpdateReceiver extends BroadcastReceiver {
		@Override
		public void onReceive(Context context, Intent intent) {
			int status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
			if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
				Intent confirm = intent.getParcelableExtra(Intent.EXTRA_INTENT);
				if (confirm != null) {
					confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
					context.startActivity(confirm);
				}
			} else if (status != PackageInstaller.STATUS_SUCCESS) {
				String why = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE);
				Log.w(TAG, "Update not installed: " + status + " " + why);
				android.widget.Toast.makeText(context, "Update not installed" + (why == null ? "" : ": " + why),
						android.widget.Toast.LENGTH_LONG).show();
			}
		}
	}
}
