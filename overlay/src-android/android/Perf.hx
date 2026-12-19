package android;

#if android
/**
	Timing probes for dev builds: steps slower than SLOW_MS go to logcat (tag "DRHPerf") with a running count,
	so a costly step shows up in `adb logcat -s DRHPerf`. Off in release builds (enabled by perf.txt in app storage).
**/
@:cppFileCode("#include <android/log.h>")
// A linker map of the game library for each build (to name the functions in simpleperf profiles; the library has no symbols)
class Perf {
	static inline final SLOW_MS = 4.0;

	static var sOn:Null<Bool> = null;

	static function on():Bool {
		if (sOn == null)
			sOn = sys.FileSystem.exists(lime.system.System.applicationStorageDirectory + "perf.txt");
		return sOn;
	}

	public static function time(what:String, start:Float):Void {
		if (!on())
			return;
		var ms = (haxe.Timer.stamp() - start) * 1000;
		if (ms >= SLOW_MS)
			log(what + " " + Math.round(ms * 10) / 10 + " ms");
	}

	public static function reply(name:String, chars:Int):Void {
		if (on() && chars > 20000)
			log("reply " + name + " " + Math.round(chars / 1024) + " KB");
	}

	/** GL draw calls (Context3D.drawTriangles), counted always (one add); logged with frame() when measuring. **/
	public static var glDraws:Int = 0;

	static var sFrames = 0;
	static var sStarling = 0;
	static var sStarlingMax = 0;
	static var sGl = 0;
	static var sSince = 0.0;

	/** Once a frame from Starling.render: every 5 s the average and highest draw counts. **/
	public static function frame(starlingDraws:Int):Void {
		var gl = glDraws;
		glDraws = 0;
		if (!on())
			return;
		sFrames++;
		sStarling += starlingDraws;
		if (starlingDraws > sStarlingMax)
			sStarlingMax = starlingDraws;
		sGl += gl;
		var now = haxe.Timer.stamp();
		if (sSince == 0)
			sSince = now;
		if (now - sSince >= 5) {
			log("draws/frame: starling " + Math.round(sStarling / sFrames) + " (max " + sStarlingMax + "), gl " + Math.round(sGl / sFrames)
				+ ", " + Math.round(sFrames / (now - sSince)) + " fps; textures: direct " + openfl.display3D.textures.Texture.statDirect + " ("
				+ Math.round(openfl.display3D.textures.Texture.statDirectBytes / 1048576) + " MB), decoded " + openfl.display3D.textures.Texture.statDecoded
				+ " (" + Math.round(openfl.display3D.textures.Texture.statDecodedBytes / 1048576) + " MB), gpu " + gpuMegabytes() + " MB");
			if (openfl.display._internal.Context3DBatch.measure)
				log("batch over " + sFrames + " frames: " + openfl.display._internal.Context3DBatch.topReasons());
			openfl.display._internal.Context3DBatch.measure = sys.FileSystem.exists(lime.system.System.applicationStorageDirectory + "perf-batch.txt");
			sFrames = sStarling = sStarlingMax = sGl = 0;
			sSince = now;
		}
	}

	static function gpuMegabytes():Int {
		var context = starling.core.Starling.context;
		if (context == null)
			return -1;
		return Math.round(context.totalGPUMemory / 1048576);
	}

	public static function log(line:String):Void {
		untyped __cpp__("__android_log_print(4, \"DRHPerf\", \"%s\", {0}.utf8_str())", line);
	}
}
#end
