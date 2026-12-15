package android;

/**
 * Test switches read once at start from files/dev.json, e.g. {"batch": false}, so a change can be compared
 * on and off by restarting the game, without a new build. Missing file or key = the normal behaviour.
 *   batch: GPU batching of the display list (openfl Context3DBatch), default on.
 *   gpuShapes: simple vector shapes drawn as GPU triangles, one draw each (default on); off = rasterised and batched.
 *   shared: one rasterised bitmap shared by copies of the same vector shape (openfl SharedRaster), default on.
 */
class DevFlags {
	public static function load():Void {
		try {
			var path = lime.system.System.applicationStorageDirectory + "dev.json";
			if (!sys.FileSystem.exists(path))
				return;
			var flags:Dynamic = haxe.Json.parse(sys.io.File.getContent(path));
			if (Reflect.hasField(flags, "batch"))
				openfl.display._internal.Context3DBatch.enabled = Reflect.field(flags, "batch") == true;
			if (Reflect.hasField(flags, "gpuShapes"))
				openfl.display._internal.Context3DBatch.gpuShapes = Reflect.field(flags, "gpuShapes") == true;
			if (Reflect.hasField(flags, "shared"))
				openfl.display._internal.SharedRaster.enabled = Reflect.field(flags, "shared") == true;
			if (Reflect.hasField(flags, "buttonStyle"))
				TouchControls.style = Std.int(Reflect.field(flags, "buttonStyle"));
			brain.logger.Logger.info("dev flags: " + haxe.Json.stringify(flags));
		} catch (e:Dynamic) {
			brain.logger.Logger.info("dev flags unreadable: " + Std.string(e));
		}
	}
}
