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
			+ Math.round(drawCalls / n) + " GL draws/frame (" + Math.round(Context3DBatch.batchedQuads / n) + " objects batched, " + Context3DBatch.draws + " batch draws: " + Context3DBatch.topReasons() + "), raster " + r(vectorMs) + "+" + r(textMs) + " ms (" + vectorCount + "+" + textCount + "), upload " + r(uploadMs) + " ms (" + uploadCount + ")";
		updateMs = stage3DMs = displayMs = 0;
		vectorMs = textMs = uploadMs = 0;
		vectorCount = textCount = uploadCount = 0;
		uploadMegapixels = 0;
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

	/** Told of each rasterisation of `slowRasterMs` or more. Unset (the default): nothing is recorded, as building
		the names of every shape and text drawn is work of its own. **/
	public static var onSlowRaster:String->Void;

	public static var slowRasterMs:Float = 3;

	public static function noteRaster(owner:openfl.display.DisplayObject, width:Int, height:Int, ms:Float, prefix:String = ""):Void
	{
		if (onSlowRaster == null) return;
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
		// The nearest owner that is not a plain OpenFL class (TouchButton, a HUD class...): who drew it
		var who = owner;
		var up = 0;
		while (who != null && up < 10)
		{
			var c = Type.getClassName(Type.getClass(who));
			if (c != null && !StringTools.startsWith(c, "openfl.") && !StringTools.startsWith(c, "flash."))
			{
				path = c.substr(c.lastIndexOf(".") + 1) + ">" + path;
				break;
			}
			who = who.parent;
			up++;
		}
		var key = prefix + path + " " + width + "x" + height;
		if (ms >= slowRasterMs)
		{
			var kinds = new Map<String, Int>();
			var graphics = @:privateAccess owner.__graphics;
			if (graphics != null)
				for (type in @:privateAccess graphics.__commands.types)
				{
					var kind = Std.string(type);
					kinds.set(kind, kinds.exists(kind) ? kinds.get(kind) + 1 : 1);
				}
			onSlowRaster("slow raster " + Math.round(ms * 10) / 10 + " ms: " + key + " " + kinds);
		}
		var e = rasters.get(key);
		if (e == null) rasters.set(key, [1, ms]);
		else
		{
			e[0]++;
			e[1] += ms;
		}
	}

	/**
	 * Render time per display object (inclusive, the top PROFILE_DEPTH levels under the stage), while the
	 * perf log runs: finds what in a screen costs the frame. Also every object drawn, counted.
	 */
	public static var profile = false;

	public static inline final PROFILE_DEPTH = 12;

	/** Enter-frame listeners that took over 8 ms in one frame are written to the log (set by the perf log). */
	public static var timeListeners = false;

	static var slowLines = 0;
	static var slowWindow = 0.;

	public static function noteSlowListener(o:openfl.display.DisplayObject, ms:Float):Void
	{
		var now = haxe.Timer.stamp();
		if (now - slowWindow > 20)
		{
			slowWindow = now;
			slowLines = 0;
		}
		if (slowLines++ < 20) trace("perf slow listener: " + describe(o) + " " + Math.round(ms) + " ms");
	}

	/** Bytes allocated by enter-frame listeners, by object, while profiling. */
	public static var listeners = new Map<String, Float>();

	public static function noteListener(o:openfl.display.DisplayObject, bytes:Float):Void
	{
		var key = describe(o);
		listeners.set(key, (listeners.exists(key) ? listeners.get(key) : 0.) + bytes);
	}

	/** The listeners that allocated most since the last call, "object MB/s". */
	public static function topListeners(count:Int, seconds:Float):String
	{
		var list = [for (k in listeners.keys()) {key: k, v: listeners.get(k)}];
		list.sort((a, b) -> b.v > a.v ? 1 : (b.v < a.v ? -1 : 0));
		listeners = new Map();
		return [for (i in 0...Std.int(Math.min(count, list.length))) list[i].key + " " + Math.round(list[i].v / 1048576 / seconds * 10) / 10].join(", ");
	}

	/** Cache re-renders (cacheAsBitmap, filters) by object and reason, while profiling. */
	public static var caches = new Map<String, Int>();

	public static function noteCache(o:openfl.display.DisplayObject, why:String):Void
	{
		var key = describe(o) + " (" + why + ")";
		caches.set(key, (caches.exists(key) ? caches.get(key) : 0) + 1);
	}

	/** The most re-rendered caches since the last call, "object (reason) *count". */
	public static function topCaches(count:Int):String
	{
		var list = [for (k in caches.keys()) {key: k, n: caches.get(k)}];
		list.sort((a, b) -> b.n - a.n);
		caches = new Map();
		return [for (i in 0...Std.int(Math.min(count, list.length))) list[i].key + " *" + list[i].n].join(", ");
	}

	/** "Class>name/name" for an object: its nearest game class, then its last two names; texts with their text. */
	public static function describe(o:openfl.display.DisplayObject):String
	{
		var path = "";
		var p = o;
		var n = 0;
		while (p != null && n < 2)
		{
			var name = p.name;
			if (name == null || StringTools.startsWith(name, "instance")) name = Type.getClassName(Type.getClass(p));
			if (name != null) name = name.substr(name.lastIndexOf(".") + 1);
			path = name + (path == "" ? "" : "/" + path);
			p = p.parent;
			n++;
		}
		var who = o;
		var up = 0;
		while (who != null && up < 12)
		{
			var c = Type.getClassName(Type.getClass(who));
			if (c != null && !StringTools.startsWith(c, "openfl.") && !StringTools.startsWith(c, "flash."))
			{
				path = c.substr(c.lastIndexOf(".") + 1) + ">" + path;
				break;
			}
			who = who.parent;
			up++;
		}
		if (Std.isOfType(o, openfl.text.TextField))
		{
			var t = cast(o, openfl.text.TextField).text;
			if (t != null && t.length > 10) t = t.substr(0, 10);
			path += " '" + t + "'";
		}
		return path;
	}

	public static var depth = 0;

	public static var nodes = 0;

	public static var nodeTimes:Map<String, Array<Float>> = new Map();

	public static function noteNode(child:openfl.display.DisplayObject, level:Int, seconds:Float):Void
	{
		var path = "";
		var o = child;
		var n = 0;
		while (o != null && n < level)
		{
			var name = o.name;
			if (name == null || StringTools.startsWith(name, "instance")) name = Type.getClassName(Type.getClass(o));
			if (name != null) name = name.substr(name.lastIndexOf(".") + 1);
			path = name + (path == "" ? "" : "/" + path);
			o = o.parent;
			n++;
		}
		var key = "d" + level + " " + path;
		var e = nodeTimes.get(key);
		if (e == null) nodeTimes.set(key, [1, seconds * 1000]);
		else
		{
			e[0]++;
			e[1] += seconds * 1000;
		}
	}

	/** The costliest objects since the last call (ms per frame), and objects drawn per frame; then starts over. */
	public static function topNodes(count:Int, frames:Int):String
	{
		var f = frames > 0 ? frames : 1;
		// Self time: an object's time minus its profiled children's, so the costly leaves stand out
		var self = new Map<String, Float>();
		for (k in nodeTimes.keys()) self.set(k, nodeTimes.get(k)[1]);
		for (k in nodeTimes.keys())
		{
			var sp = k.indexOf(" ");
			var level = Std.parseInt(k.substr(1, sp - 1));
			var path = k.substr(sp + 1);
			var cut = path.lastIndexOf("/");
			if (level <= 1 || cut < 0) continue;
			var parentKey = "d" + (level - 1) + " " + path.substr(0, cut);
			if (self.exists(parentKey)) self.set(parentKey, self.get(parentKey) - nodeTimes.get(k)[1]);
		}
		var list = [for (k in self.keys()) {key: k, ms: self.get(k), n: nodeTimes.get(k)[0]}];
		list.sort((a, b) -> b.ms > a.ms ? 1 : (b.ms < a.ms ? -1 : 0));
		var out = [for (i in 0...Std.int(Math.min(count, list.length))) list[i].key + " self " + r(list[i].ms / f) + "ms x" + Math.round(list[i].n / f)];
		var drawn = Math.round(nodes / f);
		nodeTimes = new Map();
		nodes = 0;
		return drawn + " objects/frame; " + out.join(", ");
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
