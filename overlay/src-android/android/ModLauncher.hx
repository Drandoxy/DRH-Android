package android;

import lime.system.JNI;

/**
	The phone's mod launcher (org.drh.steam.ModLauncher): signs in to Steam, shows the mods
	screen, and returns when the player taps Play. The game thread has nothing to draw before
	boot, so it waits here; Sys.sleep leaves the GC free while it does.
**/
class ModLauncher {
	public static function awaitPlay():Array<String> {
		var dir:String = null;
		try {
			var begin:Dynamic = JNI.createStaticMethod("org/drh/steam/ModLauncher", "begin", "()V");
			var poll:Dynamic = JNI.createStaticMethod("org/drh/steam/ModLauncher", "poll", "()Ljava/lang/String;");
			begin();
			dir = poll();
			while (dir == "-") {
				Sys.sleep(0.1);
				dir = poll();
			}
		} catch (e:Dynamic) {
			trace("ModLauncher: " + e);
		}
		return dir == null || dir == "" ? [] : ["--mods-dir", dir];
	}
}
