package openfl.display._internal;

/**
 * DRH phone build: running totals of the expensive first-draw work (vector art rasterised by
 * Cairo, text rasterised, images uploaded to the GPU), read by test tools to see what a freeze
 * when a screen opens is made of. Only counters; no behaviour change.
 */
@:keep
class RenderStats
{
	public static var vectorMs:Float = 0;
	public static var vectorCount:Int = 0;
	public static var textMs:Float = 0;
	public static var textCount:Int = 0;
	public static var uploadMs:Float = 0;
	public static var uploadCount:Int = 0;
	public static var uploadMegapixels:Float = 0;

	/** Per-frame split of Stage.__render (ms totals): display-list update, Stage3D (Starling), display list drawing. */
	public static var updateMs:Float = 0;
	public static var stage3DMs:Float = 0;
	public static var displayMs:Float = 0;
	public static var drawCalls:Int = 0;
	public static var frames:Int = 0;

	/** "update a, starling b, display c ms/frame, d GL draws/frame", then starts over. */
	public static function frameSplit():String
	{
		var n = frames > 0 ? frames : 1;
		var out = "update " + r(updateMs / n) + ", starling " + r(stage3DMs / n) + ", display list " + r(displayMs / n) + " ms/frame, "
			+ Math.round(drawCalls / n) + " GL draws/frame (" + Math.round(Context3DBatch.batchedQuads / n) + " objects batched, " + Context3DBatch.draws + " batch draws: " + Context3DBatch.topReasons() + "), raster " + r(vectorMs) + "+" + r(textMs) + " ms, upload " + r(uploadMs) + " ms";
		updateMs = stage3DMs = displayMs = 0;
		drawCalls = frames = 0;
		Context3DBatch.batchedQuads = 0;
		Context3DBatch.draws = 0;
		return out;
	}

	static inline function r(x:Float):Float
		return Math.round(x * 10) / 10;

	/** Uploads by size and source ("WxH kind" -> count), for finding what gets uploaded again and again. */
	public static var uploads:Map<String, Int> = new Map();

	public static function noteUpload(width:Int, height:Int, kind:String):Void
	{
		var key = width + "x" + height + " " + kind;
		uploads.set(key, (uploads.exists(key) ? uploads.get(key) : 0) + 1);
	}

	/** Vector rasterisations by source ("path WxH" -> [count, ms]), for finding what Cairo redraws again and again. */
	public static var rasters:Map<String, Array<Float>> = new Map();

	public static function noteRaster(owner:openfl.display.DisplayObject, width:Int, height:Int, ms:Float, prefix:String = ""):Void
	{
		var path = "";
		var o = owner;
		var depth = 0;
		while (o != null && depth < 3)
		{
			var n = o.name;
			if (n == null || StringTools.startsWith(n, "instance")) n = Type.getClassName(Type.getClass(o));
			if (n != null) n = n.substr(n.lastIndexOf(".") + 1);
			path = n + (path == "" ? "" : "/" + path);
			o = o.parent;
			depth++;
		}
		var key = prefix + path + " " + width + "x" + height;
		var e = rasters.get(key);
		if (e == null) rasters.set(key, [1, ms]);
		else
		{
			e[0]++;
			e[1] += ms;
		}
	}

	/** The costliest rasterisations since the last call, then forgets them. */
	public static function topRasters(n:Int):String
	{
		var list = [for (k in rasters.keys()) {key: k, e: rasters.get(k)}];
		list.sort((a, b) -> b.e[1] > a.e[1] ? 1 : (b.e[1] < a.e[1] ? -1 : 0));
		var out = [for (i in 0...Std.int(Math.min(n, list.length))) list[i].key + " *" + Std.int(list[i].e[0]) + " " + r(list[i].e[1]) + "ms"];
		rasters = new Map();
		return out.join(", ");
	}

	/** The biggest uploads since the last call (pixels x count), then forgets them. */
	public static function topUploads(n:Int):String
	{
		var list = [for (k in uploads.keys()) {key: k, px: Std.parseInt(k.split("x")[0]) * Std.parseInt(k.split("x")[1].split(" ")[0]) * uploads.get(k)}];
		list.sort((a, b) -> b.px - a.px);
		var out = [for (i in 0...Std.int(Math.min(n, list.length))) list[i].key + " *" + uploads.get(list[i].key)];
		uploads = new Map();
		return out.join(", ");
	}
}
