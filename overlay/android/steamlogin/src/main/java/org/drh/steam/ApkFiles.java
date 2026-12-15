package org.drh.steam;

import android.content.Context;
import android.content.res.AssetManager;
import android.util.Log;

import org.haxe.extension.Extension;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Copies the APK assets the game reads through the file system (the preprocessed SWF bundles
 * in lib/ and the exported SWF fonts) to internal storage, once per installed build. The rest
 * of the assets stay in the APK: Lime reads relative paths from there.
 */
public final class ApkFiles {
	private static final String TAG = "DRHFiles";
	private static final String[] DIRS = {"lib", "Resources/ffdec_fonts"};
	private static String root;

	private ApkFiles() {
	}

	/** The folder that holds lib/ and Resources/ffdec_fonts/, or "" if the copy failed. */
	public static synchronized String extract() {
		if (root != null) return root;
		Context context = Extension.mainContext;
		File dir = new File(context.getFilesDir(), "apk");
		File marker = new File(dir, ".build");
		try {
			String build = String.valueOf(context.getPackageManager()
					.getPackageInfo(context.getPackageName(), 0).lastUpdateTime);
			if (!marker.exists() || !build.equals(new String(Files.readAllBytes(marker.toPath()), StandardCharsets.UTF_8))) {
				long start = System.currentTimeMillis();
				delete(dir);
				AssetManager assets = context.getAssets();
				for (String path : DIRS) copy(assets, path, new File(dir, path));
				Files.write(marker.toPath(), build.getBytes(StandardCharsets.UTF_8));
				Log.i(TAG, "Copied the game's bundles and fonts in " + (System.currentTimeMillis() - start) + " ms");
			}
			root = dir.getAbsolutePath();
		} catch (Exception e) {
			Log.e(TAG, "Could not copy the game's bundles and fonts", e);
			root = "";
		}
		return root;
	}

	private static final Map<String, String[]> listings = new ConcurrentHashMap<>();
	private static final String[] NONE = new String[0];

	private static String[] children(String path) {
		String[] cached = listings.get(path);
		if (cached != null) return cached;
		String[] names;
		try {
			names = Extension.mainContext.getAssets().list(path);
		} catch (IOException e) {
			names = null;
		}
		if (names == null) names = NONE;
		listings.put(path, names);
		return names;
	}

	/** An APK asset path (no leading slash): 0 missing, 1 file, 2 folder. For openfl.filesystem.File. */
	public static int kind(String path) {
		if (children(path).length > 0) return 2;
		try (InputStream in = Extension.mainContext.getAssets().open(path)) {
			return 1;
		} catch (IOException e) {
			return 0;
		}
	}

	/** The names in an APK asset folder, one per line. */
	public static String list(String path) {
		return String.join("\n", children(path));
	}

	/** A copy of an APK asset on disk (cache folder), for code that opens files by path; "" if missing. */
	public static String cached(String path) {
		Context context = Extension.mainContext;
		try {
			File target = new File(context.getCacheDir(), "apk/" + path);
			String build = String.valueOf(context.getPackageManager().getPackageInfo(context.getPackageName(), 0).lastUpdateTime);
			File stamp = new File(target.getPath() + ".build");
			if (!target.exists() || !stamp.exists() || !build.equals(new String(Files.readAllBytes(stamp.toPath()), StandardCharsets.UTF_8))) {
				File parent = target.getParentFile();
				if (parent != null && !parent.isDirectory() && !parent.mkdirs()) throw new IOException("Cannot create " + parent);
				byte[] buffer = new byte[1 << 16];
				try (InputStream in = context.getAssets().open(path); OutputStream out = new FileOutputStream(target)) {
					int n;
					while ((n = in.read(buffer)) > 0) out.write(buffer, 0, n);
				}
				Files.write(stamp.toPath(), build.getBytes(StandardCharsets.UTF_8));
			}
			return target.getAbsolutePath();
		} catch (Exception e) {
			Log.w(TAG, "Could not copy " + path + ": " + e);
			return "";
		}
	}

	private static void copy(AssetManager assets, String path, File target) throws IOException {
		String[] children = assets.list(path);
		if (children != null && children.length > 0) {
			if (!target.isDirectory() && !target.mkdirs()) throw new IOException("Cannot create " + target);
			for (String child : children) copy(assets, path + "/" + child, new File(target, child));
			return;
		}
		byte[] buffer = new byte[1 << 16];
		try (InputStream in = assets.open(path); OutputStream out = new FileOutputStream(target)) {
			int n;
			while ((n = in.read(buffer)) > 0) out.write(buffer, 0, n);
		}
	}

	private static void delete(File file) {
		File[] children = file.listFiles();
		if (children != null) for (File child : children) delete(child);
		file.delete();
	}
}
