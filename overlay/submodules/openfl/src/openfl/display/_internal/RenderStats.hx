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
