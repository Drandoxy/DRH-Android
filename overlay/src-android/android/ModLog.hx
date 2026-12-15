package android;

import sys.FileSystem;
import sys.io.File;

/**
 * The mods' log as a file on the phone: <app files>/logs/mods.log (the last run's is mods.previous.log).
 * Without it mod lines went only to Android's shared system log, which keeps a few minutes of every
 * app's lines and loses the rest. Lines are kept in memory and written in one go: every 10 s, at once
 * for a warning, and when the game goes to the background or reloads, so a mod logging often costs
 * no file write per line. The Mods screen shows the file (Log).
 */
class ModLog {
	static inline final FLUSH_MS = 10000;
	static inline final MAX_BYTES = 2 * 1024 * 1024;

	static var path:String;
	static var buffer = new StringBuf();
	static var buffered = 0;
	static var written = 0;
	static var timer:haxe.Timer;
	static var failed = false;

	/** Called once, with the mods folder (<app files>/mods): the log folder sits beside it. */
	public static function start(modsRoot:String):Void {
		if (path != null || modsRoot == null || modsRoot == "")
			return;
		try {
			var dir = haxe.io.Path.directory(haxe.io.Path.removeTrailingSlashes(modsRoot)) + "/logs";
			if (!FileSystem.exists(dir))
				FileSystem.createDirectory(dir);
			path = dir + "/mods.log";
			if (FileSystem.exists(path)) {
				var previous = dir + "/mods.previous.log";
				if (FileSystem.exists(previous))
					FileSystem.deleteFile(previous);
				FileSystem.rename(path, previous);
			}
			File.saveContent(path, "");
		} catch (e:Dynamic) {
			failed = true;
			trace("modding: mod log file unavailable: " + Std.string(e));
		}
	}

	public static function add(level:String, text:String):Void {
		if (path == null || failed)
			return;
		var d = Date.now();
		buffer.add(DateTools.format(d, "%H:%M:%S"));
		buffer.add(level == "warn" ? " WARN " : " ");
		buffer.add(text);
		buffer.add("\n");
		buffered++;
		if (level == "warn") {
			flush();
			return;
		}
		if (timer == null) {
			timer = new haxe.Timer(FLUSH_MS);
			timer.run = flush;
		}
	}

	/** Writes what is buffered (one append). Safe to call any time. */
	public static function flush():Void {
		if (buffered == 0 || path == null || failed)
			return;
		var text = buffer.toString();
		buffer = new StringBuf();
		buffered = 0;
		try {
			// A runaway mod cannot fill the phone: past 2 MB this run's log starts over.
			if (written + text.length > MAX_BYTES) {
				File.saveContent(path, "(log restarted: over 2 MB this run)\n");
				written = 0;
			}
			var out = File.append(path, false);
			out.writeString(text);
			out.close();
			written += text.length;
		} catch (e:Dynamic) {
			failed = true;
			trace("modding: mod log write failed: " + Std.string(e));
		}
	}
}
