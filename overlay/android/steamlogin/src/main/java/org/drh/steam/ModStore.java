package org.drh.steam;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * The phone's side of DRH-Launcher's Mods page (docs/modding.md): the catalog from the mods index,
 * installs into <mods>/<id>/ after checking size and SHA-256, dependencies (api included),
 * enabled.json in the player's load order, and last-run.json from the game.
 * Network and disk calls block: call them off the UI thread.
 */
final class ModStore {
	static final String INDEX_URL = "https://tutez64.github.io/DRH-Mods-Index/index.json";
	/** The DRH release this build is made from (project-android.xml drh_tag). */
	static final int GAME_TAG = 20;

	private static final Pattern ID = Pattern.compile("^[a-z][a-z0-9_]{1,62}[a-z0-9]$");
	private static final Set<String> NOT_IDS = new HashSet<>(Arrays.asList("abstract", "break", "case", "cast",
			"catch", "class", "continue", "default", "dynamic", "else", "enum", "extends", "extern", "false", "final",
			"for", "function", "implements", "import", "inline", "interface", "macro", "new", "null", "operator",
			"overload", "override", "package", "private", "public", "return", "static", "switch", "this", "throw",
			"true", "try", "typedef", "untyped", "using", "var", "while", "data", "con", "prn", "aux", "nul"));

	/** One index entry, or an installed mod.json (no url, size, sha256). */
	static final class Entry {
		String id = "", name = "", version = "0.0.0", author = "", description = "", longDescription = "";
		String api = "", drh = "", url = "", sha256 = "", source = "", yanked = "", published = "";
		long size;
		int downloads;
		boolean usesExtends;
		/** A zip the player picked on the phone (not downloaded), and the folder inside it holding mod.json. */
		byte[] localZip;
		String zipFolder = "";
		Map<String, String> dependencies = new LinkedHashMap<>();

		static Entry of(JSONObject o) {
			Entry e = new Entry();
			e.id = o.optString("id", "");
			e.name = o.optString("name", e.id);
			e.version = o.optString("version", "0.0.0");
			e.author = o.optString("author", "");
			e.description = o.optString("description", "");
			e.longDescription = o.optString("longDescription", "");
			e.api = o.optString("api", "");
			e.drh = o.optString("drh", "");
			e.url = o.optString("url", "");
			e.sha256 = o.optString("sha256", "").toLowerCase(Locale.ROOT);
			e.source = o.optString("source", "");
			e.yanked = o.optString("yanked", "");
			e.published = o.optString("published", "");
			e.size = o.optLong("size", -1);
			e.downloads = o.optInt("downloads", 0);
			JSONArray uses = o.optJSONArray("uses");
			if (uses != null)
				for (int i = 0; i < uses.length(); i++)
					if ("extends".equals(uses.optString(i))) e.usesExtends = true;
			JSONObject deps = o.optJSONObject("dependencies");
			if (deps != null) {
				JSONArray names = deps.names();
				if (names != null)
					for (int i = 0; i < names.length(); i++) {
						String d = names.optString(i);
						e.dependencies.put(d, deps.optString(d, ""));
					}
			}
			return e;
		}

		/** What this one needs, api first. */
		Map<String, String> needs() {
			Map<String, String> all = new LinkedHashMap<>();
			if (!api.isEmpty() && !"api".equals(id)) all.put("api", api);
			all.putAll(dependencies);
			return all;
		}

		/** No drh, or drh names this build's tag. */
		boolean fitsGame() {
			if (drh.isEmpty()) return true;
			for (String part : drh.split(",")) {
				part = part.trim();
				int dash = part.indexOf('-');
				try {
					if (dash < 0) {
						if (Integer.parseInt(part) == GAME_TAG) return true;
					} else {
						int lo = Integer.parseInt(part.substring(0, dash).trim());
						int hi = Integer.parseInt(part.substring(dash + 1).trim());
						if (GAME_TAG >= lo && GAME_TAG <= hi) return true;
					}
				} catch (NumberFormatException ignored) {
					// a malformed tag never matches
				}
			}
			return false;
		}
	}

	/** One mod's state in last-run.json. */
	static final class RunResult {
		String status = "", mode = "", error = "";
	}

	final File root;
	/** Every indexed version, by id, oldest first. */
	final Map<String, List<Entry>> index = new TreeMap<>();

	ModStore(File root) {
		this.root = root;
	}

	static boolean validId(String id) {
		return id != null && ID.matcher(id).matches() && !NOT_IDS.contains(id)
				&& !id.matches("^(com|lpt)[1-9]$");
	}

	// ---- versions

	static int[] parse(String v) {
		int[] out = new int[3];
		String[] parts = v.trim().split("\\.");
		for (int i = 0; i < 3 && i < parts.length; i++) {
			try {
				out[i] = Integer.parseInt(parts[i]);
			} catch (NumberFormatException e) {
				out[i] = 0;
			}
		}
		return out;
	}

	static int compare(String a, String b) {
		int[] x = parse(a), y = parse(b);
		for (int i = 0; i < 3; i++)
			if (x[i] != y[i]) return Integer.compare(x[i], y[i]);
		return 0;
	}

	/** "x.y" / "x.y.z": same major, not older; with major 0 the minor is the major. */
	static boolean satisfies(String version, String spec) {
		if (spec == null || spec.isEmpty()) return true;
		int[] v = parse(version), s = parse(spec);
		if (v[0] != s[0]) return false;
		if (s[0] == 0 && v[1] != s[1]) return false;
		return compare(version, spec) >= 0;
	}

	// ---- index

	void loadIndex() throws Exception {
		JSONObject doc = new JSONObject(new String(download(INDEX_URL, 8 << 20), StandardCharsets.UTF_8));
		if (doc.optInt("format", 0) != 1) throw new IOException("The mods list has a newer format: update the app.");
		index.clear();
		JSONArray entries = doc.optJSONArray("entries");
		if (entries == null) return;
		for (int i = 0; i < entries.length(); i++) {
			JSONObject o = entries.optJSONObject(i);
			if (o == null) continue;
			Entry e = Entry.of(o);
			if (!validId(e.id)) continue;
			List<Entry> list = index.get(e.id);
			if (list == null) index.put(e.id, list = new ArrayList<>());
			list.add(e);
		}
		for (List<Entry> list : index.values()) list.sort((a, b) -> compare(a.version, b.version));
	}

	/** The version to offer: highest not yanked meeting spec, one made for this game first. */
	Entry best(String id, String spec) {
		List<Entry> list = index.get(id);
		if (list == null) return null;
		Entry any = null;
		for (int i = list.size() - 1; i >= 0; i--) {
			Entry e = list.get(i);
			if (!e.yanked.isEmpty() || !satisfies(e.version, spec)) continue;
			if (e.fitsGame()) return e;
			if (any == null) any = e;
		}
		return any;
	}

	int totalDownloads(String id) {
		int n = 0;
		List<Entry> list = index.get(id);
		if (list != null) for (Entry e : list) n += e.downloads;
		return n;
	}

	/** Why an installed version was withdrawn, or "". */
	String yankedReason(String id, String version) {
		List<Entry> list = index.get(id);
		if (list != null)
			for (Entry e : list)
				if (e.version.equals(version)) return e.yanked;
		return "";
	}

	// ---- installed

	Map<String, Entry> installed() {
		Map<String, Entry> out = new TreeMap<>();
		File[] dirs = root.listFiles();
		if (dirs == null) return out;
		for (File d : dirs) {
			if (!d.isDirectory() || "data".equals(d.getName())) continue;
			File manifest = new File(d, "mod.json");
			if (!manifest.isFile()) continue;
			try {
				Entry e = Entry.of(new JSONObject(readText(manifest)));
				if (validId(e.id) && e.id.equals(d.getName())) out.put(e.id, e);
			} catch (Exception ignored) {
				// not a mod
			}
		}
		return out;
	}

	List<String> enabledIds() {
		List<String> out = new ArrayList<>();
		File f = new File(root, "enabled.json");
		if (!f.isFile()) return out;
		try {
			JSONArray mods = new JSONObject(readText(f)).optJSONArray("mods");
			if (mods != null)
				for (int i = 0; i < mods.length(); i++) {
					JSONObject o = mods.optJSONObject(i);
					String id = o == null ? null : o.optString("id", null);
					if (id != null && !out.contains(id)) out.add(id);
				}
		} catch (Exception ignored) {
			// unreadable: nothing enabled
		}
		return out;
	}

	void writeEnabled(List<String> ids) throws IOException {
		JSONArray mods = new JSONArray();
		try {
			for (String id : ids) mods.put(new JSONObject().put("id", id));
			writeText(new File(root, "enabled.json"), new JSONObject().put("mods", mods).toString(2));
		} catch (org.json.JSONException e) {
			throw new IOException(e);
		}
	}

	Map<String, RunResult> lastRun() {
		Map<String, RunResult> out = new LinkedHashMap<>();
		File f = new File(root, "last-run.json");
		if (!f.isFile()) return out;
		try {
			JSONArray mods = new JSONObject(readText(f)).optJSONArray("mods");
			if (mods != null)
				for (int i = 0; i < mods.length(); i++) {
					JSONObject o = mods.optJSONObject(i);
					if (o == null) continue;
					RunResult r = new RunResult();
					r.status = o.optString("status", "");
					r.mode = o.optString("mode", "");
					r.error = o.optString("error", "");
					out.put(o.optString("id", ""), r);
				}
		} catch (Exception ignored) {
			// cut by a crash: no report
		}
		return out;
	}

	// ---- install / remove

	/**
	 * Installs entry and what it needs (versions the index offers), then enables them all,
	 * dependencies before it. Returns notes for the player (warnings), never null.
	 */
	List<String> install(Entry entry, List<String> enabled) throws Exception {
		List<String> notes = new ArrayList<>();
		installTree(entry, enabled, notes, new HashSet<>());
		writeEnabled(enabled);
		return notes;
	}

	private void installTree(Entry entry, List<String> enabled, List<String> notes, Set<String> seen) throws Exception {
		if (!seen.add(entry.id)) return;
		Map<String, Entry> have = installed();
		for (Map.Entry<String, String> need : entry.needs().entrySet()) {
			String id = need.getKey();
			Entry current = have.get(id);
			if (current != null && satisfies(current.version, need.getValue())) {
				if (!enabled.contains(id)) enabled.add(id);
				installTree(current, enabled, notes, seen);
				continue;
			}
			Entry dep = best(id, need.getValue());
			if (dep == null) {
				notes.add(entry.name + " needs " + id + " " + need.getValue() + ", which the mods list does not have.");
				continue;
			}
			installTree(dep, enabled, notes, seen);
		}
		Entry current = have.get(entry.id);
		if (current == null || !current.version.equals(entry.version)) extract(entry);
		if (!entry.fitsGame()) notes.add(entry.name + " " + entry.version + " was made for DRH " + entry.drh + ", this is " + GAME_TAG + ".");
		if (!enabled.contains(entry.id)) enabled.add(entry.id);
	}

	/** Downloads, checks size and SHA-256, and replaces <mods>/<id>/ (its data/ folder is elsewhere). */
	private void extract(Entry e) throws Exception {
		byte[] zip;
		if (e.localZip != null) {
			zip = e.localZip;
		} else {
			if (e.url.isEmpty()) throw new IOException(e.name + ": no download");
			zip = download(e.url, 64 << 20);
			if (e.size >= 0 && zip.length != e.size) throw new IOException(e.name + ": download has the wrong size");
			if (!e.sha256.isEmpty() && !e.sha256.equals(sha256(zip)))
				throw new IOException(e.name + ": download does not match the mods list (SHA-256)");
		}
		String prefix = e.zipFolder == null ? "" : e.zipFolder;
		File target = new File(root, e.id);
		File temp = new File(root, "." + e.id + ".new");
		deleteTree(temp);
		if (!temp.mkdirs()) throw new IOException("Cannot write " + temp);
		String base = temp.getCanonicalPath() + File.separator;
		try (ZipInputStream in = new ZipInputStream(new java.io.ByteArrayInputStream(zip))) {
			ZipEntry z;
			byte[] buf = new byte[16384];
			while ((z = in.getNextEntry()) != null) {
				String name = z.getName().replace('\\', '/');
				// A zip of the mod's folder: only that folder's contents, at the mod's root.
				if (!prefix.isEmpty()) {
					if (!name.startsWith(prefix)) continue;
					name = name.substring(prefix.length());
					if (name.isEmpty()) continue;
				}
				if (name.startsWith("/") || name.contains("../") || name.equals("..") || name.contains(":"))
					throw new IOException(e.name + ": unsafe path in zip: " + name);
				File out = new File(temp, name);
				if (!out.getCanonicalPath().startsWith(base)) throw new IOException(e.name + ": unsafe path in zip: " + name);
				if (z.isDirectory()) {
					out.mkdirs();
					continue;
				}
				out.getParentFile().mkdirs();
				try (OutputStream os = new FileOutputStream(out)) {
					int n;
					while ((n = in.read(buf)) > 0) os.write(buf, 0, n);
				}
			}
		}
		File manifest = new File(temp, "mod.json");
		if (!manifest.isFile()) {
			deleteTree(temp);
			throw new IOException(e.name + ": the zip has no mod.json");
		}
		String id = new JSONObject(readText(manifest)).optString("id", "");
		if (!id.equals(e.id)) {
			deleteTree(temp);
			throw new IOException(e.name + ": mod.json says " + id + ", the list says " + e.id);
		}
		deleteTree(target);
		if (!temp.renameTo(target)) throw new IOException("Cannot install " + e.id);
	}

	void remove(String id, List<String> enabled) throws IOException {
		if (!validId(id)) return;
		deleteTree(new File(root, id));
		enabled.remove(id);
		writeEnabled(enabled);
	}

	/** Installed mods that need id (so it should not be removed or disabled alone). */
	List<String> dependents(String id, Map<String, Entry> have, List<String> enabled) {
		List<String> out = new ArrayList<>();
		for (Entry e : have.values())
			if (enabled.contains(e.id) && e.needs().containsKey(id)) out.add(e.name);
		return out;
	}

	// ---- sideload: a GitHub repository link installs its latest release's zip

	Entry fromRepository(String link) throws Exception {
		String s = link.trim().replaceAll("\\.git$", "").replaceAll("/+$", "");
		java.util.regex.Matcher m = Pattern.compile("github\\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)").matcher(s);
		if (!m.find()) throw new IOException("Not a GitHub repository link");
		String api = "https://api.github.com/repos/" + m.group(1) + "/" + m.group(2) + "/releases/latest";
		JSONObject release = new JSONObject(new String(download(api, 4 << 20), StandardCharsets.UTF_8));
		JSONArray assets = release.optJSONArray("assets");
		if (assets != null)
			for (int i = 0; i < assets.length(); i++) {
				JSONObject a = assets.optJSONObject(i);
				String name = a == null ? "" : a.optString("name", "");
				if (!name.endsWith(".zip")) continue;
				Entry e = new Entry();
				e.url = a.optString("browser_download_url", "");
				e.size = a.optLong("size", -1);
				String digest = a.optString("digest", "");
				if (digest.startsWith("sha256:")) e.sha256 = digest.substring(7).toLowerCase(Locale.ROOT);
				// The id, name, version and needs come from the zip's own mod.json.
				byte[] zip = download(e.url, 64 << 20);
				try (ZipInputStream in = new ZipInputStream(new java.io.ByteArrayInputStream(zip))) {
					ZipEntry z;
					while ((z = in.getNextEntry()) != null) {
						if (!"mod.json".equals(z.getName())) continue;
						ByteArrayOutputStream bo = new ByteArrayOutputStream();
						byte[] buf = new byte[8192];
						int n;
						while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
						Entry info = Entry.of(new JSONObject(bo.toString("UTF-8")));
						info.url = e.url;
						info.size = zip.length;
						info.sha256 = e.sha256.isEmpty() ? sha256(zip) : e.sha256;
						info.source = "https://github.com/" + m.group(1) + "/" + m.group(2);
						if (!validId(info.id)) throw new IOException("mod.json has an invalid id");
						return info;
					}
				}
				throw new IOException(name + " has no mod.json at its root");
			}
		throw new IOException("The latest release has no mod zip");
	}

	// ---- sideload: a mod zip from the phone's storage

	/**
	 * A normal mod zip picked on the phone: mod.json at its root, or in the one folder the zip holds
	 * (a zipped mod folder). Checked like a download, then installed as the mods list's own.
	 */
	static Entry fromZip(byte[] zip, String fileName) throws Exception {
		String found = null;
		byte[] manifest = null;
		try (ZipInputStream in = new ZipInputStream(new java.io.ByteArrayInputStream(zip))) {
			ZipEntry z;
			while ((z = in.getNextEntry()) != null) {
				String name = z.getName().replace('\\', '/');
				if (z.isDirectory() || !(name.equals("mod.json") || name.endsWith("/mod.json"))) continue;
				if (name.startsWith("__MACOSX/")) continue;
				String folder = name.substring(0, name.length() - "mod.json".length());
				if (folder.chars().filter(c -> c == '/').count() > 1) continue; // deeper: not the mod's own
				if (found != null && found.length() <= folder.length()) continue; // the root one wins
				ByteArrayOutputStream bo = new ByteArrayOutputStream();
				byte[] buf = new byte[8192];
				int n;
				while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
				found = folder;
				manifest = bo.toByteArray();
			}
		} catch (java.util.zip.ZipException bad) {
			throw new IOException(fileName + " is not a zip file");
		}
		if (manifest == null) throw new IOException(fileName + " has no mod.json (at its root or in its one folder)");
		Entry info;
		try {
			info = Entry.of(new JSONObject(new String(manifest, StandardCharsets.UTF_8)));
		} catch (Exception e) {
			throw new IOException(fileName + ": mod.json is not valid JSON");
		}
		if (!validId(info.id)) throw new IOException(fileName + ": mod.json has an invalid id \"" + info.id + "\"");
		info.localZip = zip;
		info.zipFolder = found;
		info.size = zip.length;
		return info;
	}

	// ---- files and network

	static byte[] download(String url, int limit) throws IOException {
		for (int redirects = 0; redirects < 6; redirects++) {
			HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
			c.setConnectTimeout(15000);
			c.setReadTimeout(30000);
			c.setInstanceFollowRedirects(false);
			c.setRequestProperty("User-Agent", "DRH-Android");
			c.setRequestProperty("Accept-Encoding", "gzip");
			int code = c.getResponseCode();
			if (code >= 300 && code < 400) {
				String next = c.getHeaderField("Location");
				c.disconnect();
				if (next == null) throw new IOException("Redirect without a location");
				url = new URL(new URL(url), next).toString();
				continue;
			}
			if (code != 200) {
				c.disconnect();
				throw new IOException("HTTP " + code + " for " + url);
			}
			InputStream raw = c.getInputStream();
			if ("gzip".equalsIgnoreCase(c.getContentEncoding())) raw = new java.util.zip.GZIPInputStream(raw);
			try (InputStream in = raw) {
				ByteArrayOutputStream out = new ByteArrayOutputStream();
				byte[] buf = new byte[16384];
				int n;
				while ((n = in.read(buf)) > 0) {
					out.write(buf, 0, n);
					if (out.size() > limit) throw new IOException("Download too large");
				}
				return out.toByteArray();
			} finally {
				c.disconnect();
			}
		}
		throw new IOException("Too many redirects");
	}

	static String sha256(byte[] data) throws Exception {
		byte[] d = MessageDigest.getInstance("SHA-256").digest(data);
		StringBuilder sb = new StringBuilder();
		for (byte b : d) sb.append(String.format(Locale.ROOT, "%02x", b & 0xff));
		return sb.toString();
	}

	static String readText(File f) throws IOException {
		try (InputStream in = new FileInputStream(f)) {
			ByteArrayOutputStream out = new ByteArrayOutputStream();
			byte[] buf = new byte[8192];
			int n;
			while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
			return out.toString("UTF-8");
		}
	}

	void writeText(File f, String text) throws IOException {
		if (!root.isDirectory() && !root.mkdirs()) throw new IOException("Cannot create " + root);
		File temp = new File(f.getPath() + ".tmp");
		try (OutputStream out = new FileOutputStream(temp)) {
			out.write(text.getBytes(StandardCharsets.UTF_8));
		}
		if (!temp.renameTo(f)) throw new IOException("Cannot write " + f);
	}

	static void deleteTree(File f) {
		if (!f.exists()) return;
		File[] kids = f.isDirectory() ? f.listFiles() : null;
		if (kids != null) for (File k : kids) deleteTree(k);
		f.delete();
	}
}
