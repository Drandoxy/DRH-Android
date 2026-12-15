package android;

/** The Reload button: restarts the app straight back into the game (org.drh.steam.ModLauncher.reload). */
class Reload {
	/**
	 * A lost connection reloads the game by itself, once a minute at most (a server that is down
	 * would otherwise restart it forever): false when the error should be shown instead.
	 */
	public static function automatic():Bool {
		var mark = lime.system.System.applicationStorageDirectory + "last-auto-reload.txt";
		var time = Date.now().getTime();
		try {
			if (sys.FileSystem.exists(mark)) {
				var last = Std.parseFloat(sys.io.File.getContent(mark));
				if (!Math.isNaN(last) && time - last < 60000) return false;
			}
			sys.io.File.saveContent(mark, Std.string(time));
		} catch (e:Dynamic) {}
		trace("connection lost: reloading the game");
		// A moment for the log line and the screen to settle
		haxe.Timer.delay(Reload.now, 400);
		return true;
	}

	public static function now():Void {
		ModLog.flush();
		try {
			var reload:Dynamic = lime.system.JNI.createStaticMethod("org/drh/steam/ModLauncher", "reload", "()V");
			reload();
		} catch (e:Dynamic) {
			trace("reload failed: " + e);
		}
	}
}
