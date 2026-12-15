package openfl.display._internal;

#if android
import openfl.display.BitmapData;
import openfl.display.Graphics;

/**
 * DRH phone build: Flash animations make a new Shape for each piece every time a clip is built (a town
 * screen opens, a timeline restarts), copying the drawing of one shared master shape (copyFrom). Each new
 * Shape used to rasterise that same vector drawing again with Cairo and upload it to the GPU again: most of
 * the freeze when a town screen opens. Pieces copied from the same master, still unchanged and drawn at
 * the same size, now share the first one's bitmap (and so its GPU texture).
 *
 * A Graphics that is drawn into after the copy, or cleared, stops sharing (its command count no longer
 * matches); masks and 9-slice shapes never share. A shared bitmap is never drawn into again: a Graphics
 * that needs to redraw makes its own (renderUntimed creates a new bitmap when it has no Cairo context).
 * The sub-pixel position offset is not part of the key: a shared piece can sit up to half a pixel off.
 */
@:access(openfl.display.Graphics)
@:access(openfl.display.DisplayObject)
@:cppFileCode('#include <unistd.h>')
class SharedRaster
{
	/** The thread that renders the stage. Starling bakes HUD art with Cairo on worker threads, and this
		cache (plain maps) is only used on the main one. **/
	static var mainThread = -1;

	public static function setMainThread():Void
	{
		if (mainThread < 0) mainThread = untyped __cpp__("(int)gettid()");
	}

	static function onMainThread():Bool
	{
		return mainThread >= 0 && (untyped __cpp__("(int)gettid()") : Int) == mainThread;
	}

	static inline final MAX_PIXELS = 8000000; // about 32 MB of bitmaps, then the cache starts over

	static var cache = new haxe.ds.ObjectMap<Graphics, Array<Entry>>();
	static var pixels = 0;

	public static var hits = 0;

	/** Off: every Graphics rasterises its own bitmap, as in stock OpenFL. **/
	public static var enabled = true;

	/** True while the GPU renderer has a Graphics rasterised (Context3DGraphics): only that path draws from
		`__bitmap`. The software path (BitmapData.draw, CairoShape) needs the Graphics' own Cairo surface. **/
	public static var glPath = false;

	static inline function eligible(graphics:Graphics):Bool
	{
		return enabled
			&& glPath
			&& graphics.__shareSource != null
			&& onMainThread()
			&& graphics.__commands.length == graphics.__shareLength
			&& graphics.__shareSource.__commands.length == graphics.__shareLength
			&& graphics.__owner != null
			&& !graphics.__owner.__isMask
			&& graphics.__owner.__worldScale9Grid == null
			&& graphics.__visible
			&& graphics.__renderTransform != null
			&& graphics.__renderWidth >= 1
			&& graphics.__renderHeight >= 1;
	}

	static function find(graphics:Graphics, alpha:Float):Entry
	{
		var list = cache.get(graphics.__shareSource);
		if (list == null) return null;
		var a = graphics.__renderTransform.a;
		var d = graphics.__renderTransform.d;
		for (entry in list)
		{
			if (entry.width == graphics.__renderWidth && entry.height == graphics.__renderHeight && Math.abs(entry.a - a) < 0.0001
				&& Math.abs(entry.d - d) < 0.0001 && Math.abs(entry.alpha - alpha) < 0.002)
				return entry;
		}
		return null;
	}

	/** A bitmap of the same drawing at the same size already exists: use it instead of rasterising. */
	public static function reuse(graphics:Graphics, alpha:Float):Bool
	{
		if (!eligible(graphics)) return false;
		var entry = find(graphics, alpha);
		if (entry == null || entry.bitmap == graphics.__bitmap && graphics.__cairo != null) return false;
		if (graphics.__sharedBitmap != null) graphics.__sharedBitmap.__shareCount--;
		graphics.__bitmap = entry.bitmap;
		graphics.__sharedBitmap = entry.bitmap;
		entry.bitmap.__shareCount++;
		graphics.__cairo = null;
		graphics.__softwareDirty = false;
		hits++;
		return true;
	}

	/** Just rasterised: remember the bitmap for the next copies of the same drawing. */
	public static function keep(graphics:Graphics, alpha:Float):Void
	{
		if (graphics.__bitmap == null || !eligible(graphics)) return;
		var list = cache.get(graphics.__shareSource);
		if (list != null)
		{
			// This graphics redrew its own bitmap (another size or scale): its old entry is out of date.
			for (old in list.copy())
				if (old.bitmap == graphics.__bitmap && old.bitmap.__shareCount == 0)
				{
					list.remove(old);
					pixels -= old.width * old.height;
				}
		}
		if (find(graphics, alpha) != null) return;
		if (pixels > MAX_PIXELS)
		{
			cache = new haxe.ds.ObjectMap();
			pixels = 0;
		}
		list = cache.get(graphics.__shareSource);
		if (list == null)
		{
			list = [];
			cache.set(graphics.__shareSource, list);
		}
		list.push(new Entry(graphics.__bitmap, graphics.__renderWidth, graphics.__renderHeight, graphics.__renderTransform.a,
			graphics.__renderTransform.d, alpha));
		pixels += graphics.__renderWidth * graphics.__renderHeight;
	}

	/** Before a graphics draws into its bitmap again: if others show that bitmap, it gets a new one. */
	public static inline function detach(graphics:Graphics):Void
	{
		if (graphics.__bitmap != null && graphics.__bitmap.__shareCount > 0 && graphics.__bitmap != graphics.__sharedBitmap)
			graphics.__cairo = null;
		if (graphics.__sharedBitmap != null && graphics.__sharedBitmap == graphics.__bitmap)
		{
			graphics.__sharedBitmap.__shareCount--;
			graphics.__sharedBitmap = null;
			graphics.__cairo = null;
		}
	}
}

private class Entry
{
	public var bitmap:BitmapData;
	public var width:Int;
	public var height:Int;
	public var a:Float;
	public var d:Float;
	public var alpha:Float;

	public function new(bitmap:BitmapData, width:Int, height:Int, a:Float, d:Float, alpha:Float)
	{
		this.bitmap = bitmap;
		this.width = width;
		this.height = height;
		this.a = a;
		this.d = d;
		this.alpha = alpha;
	}
}
#end
