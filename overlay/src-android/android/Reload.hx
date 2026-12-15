package android;

/** The Reload button: restarts the app straight back into the game (org.drh.steam.ModLauncher.reload). */
class Reload {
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
