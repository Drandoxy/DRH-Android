package android;

/**
 * Test switches read once at start from files/dev.json, e.g. {"batch": false}, so a change can be compared
 * on and off by restarting the game, without a new build. Missing file or key = the normal behaviour.
 *   batch: GPU batching of the display list (openfl Context3DBatch), default on.
 *   gpuShapes: simple vector shapes drawn as GPU triangles, one draw each (default on); off = rasterised and batched.
 *   shapes: those GPU-drawn shapes join the batch instead of one draw each (default off: slower in dungeons).
 *   ring: batch flushes rotate through vertex buffers the GPU is not reading (default on).
 *   townShot: in town, only the town scene is drawn (no header, friends bar or overlays), for art captures.
 *   shared: one rasterised bitmap shared by copies of the same vector shape (openfl SharedRaster), default on.
 *   netBudget: milliseconds a frame spends on server packets (default 0 = no limit).
 *   rasterLog: logs every vector shape or text whose drawing on the CPU takes this many ms (default: off).
 *   cutscene: plays the Minotaur boss's intro video once, 30 s after the start, as that boss's floor does (default off).
 *   perfDetail: the perf log's profiling (listener times, profiled windows), default off.
 */
class DevFlags {
	static var cutscene = false;

	/** The video through the game's own player: the server only sends it on one boss floor. **/
	public static function test(game:facade.DBFacade, stage:openfl.display.Stage):Void {
		if (!cutscene)
			return;
		haxe.Timer.delay(function() {
			var path = facade.DBFacade.buildFullDownloadPath("Resources/Art2D/cutscene/db_cutscene_intro_minotaur_1920x1080.mp4");
			var video = new uI.CutsceneVideo(stage, new openfl.display.MovieClip(), 24, path, new openfl.media.SoundTransform(0.3));
			game.addRootDisplayObject(video.display);
			brain.logger.Logger.info("cutscene test: started");
			haxe.Timer.delay(function() {
				game.removeRootDisplayObject(video.display);
				video.destroy();
				brain.logger.Logger.info("cutscene test: ended");
			}, 20000);
		}, 30000);
	}

	public static function load():Void {
		try {
			var path = lime.system.System.applicationStorageDirectory + "dev.json";
			if (!sys.FileSystem.exists(path))
				return;
			var flags:Dynamic = haxe.Json.parse(sys.io.File.getContent(path));
			if (Reflect.hasField(flags, "batch"))
				openfl.display._internal.Context3DBatch.enabled = Reflect.field(flags, "batch") == true;
			if (Reflect.hasField(flags, "shapes"))
				openfl.display._internal.Context3DBatch.shapes = Reflect.field(flags, "shapes") == true;
			if (Reflect.hasField(flags, "gpuShapes"))
				openfl.display._internal.Context3DBatch.gpuShapes = Reflect.field(flags, "gpuShapes") == true;
			FpsCounter.townShot = Reflect.field(flags, "townShot") == true;
			if (Reflect.hasField(flags, "ring"))
				openfl.display._internal.Context3DBatch.ring = Reflect.field(flags, "ring") == true;
			if (Reflect.hasField(flags, "netBudget"))
				networkCode.DcSocket.frameBudget = Reflect.field(flags, "netBudget");
			if (Reflect.hasField(flags, "shared"))
				openfl.display._internal.SharedRaster.enabled = Reflect.field(flags, "shared") == true;
			if (Reflect.hasField(flags, "rasterLog")) {
				openfl.display._internal.RenderStats.slowRasterMs = Reflect.field(flags, "rasterLog");
				openfl.display._internal.RenderStats.onSlowRaster = text -> brain.logger.Logger.info(text);
			}
			cutscene = Reflect.field(flags, "cutscene") == true;
			android.boost.PerfLog.detail = Reflect.field(flags, "perfDetail") == true;
			if (Reflect.hasField(flags, "buttonStyle"))
				TouchControls.style = Std.int(Reflect.field(flags, "buttonStyle"));
			brain.logger.Logger.info("dev flags: " + haxe.Json.stringify(flags));
		} catch (e:Dynamic) {
			brain.logger.Logger.info("dev flags unreadable: " + Std.string(e));
		}
	}
}
