package openfl.display._internal;

import openfl.display.BlendMode;
import openfl.display.DisplayObject;
import openfl.display.DisplayObjectContainer;

/**
	DRH phone build: groups of display objects that stopped changing are drawn once into a GPU texture
	(hardware cacheAsBitmap) and then shown as one picture, instead of every object being drawn again each
	frame. Town and the world map are mostly such groups (buildings, signs, frames, friend bar) around a
	few animations; the animations keep their groups live.

	A group is cached after CLEAN_FRAMES frames without a change; a cached group that keeps changing is
	drawn live again and left alone for a while (longer each time). Groups with blend modes are not cached
	(they blend with what is behind them), nor groups too big for one texture. All cached textures
	together stay under MAX_PIXELS.
**/
@:access(openfl.display.DisplayObject)
@:access(openfl.display.DisplayObjectContainer)
@:access(openfl.display.Stage)
class AutoCache
{
	public static var enabled = true;

	static inline final CLEAN_FRAMES = 40;
	static inline final MIN_OBJECTS = 6;
	static inline final MAX_OBJECTS = 3000;
	static inline final MAX_SIDE = 4096;
	static inline final MAX_PIXELS = 12 * 1024 * 1024;

	static var cached:Array<DisplayObjectContainer> = [];
	static var pixels:Float = 0;
	static var frame = 0;

	/** Statistics for the perf log: groups cached now, cached and dropped since the last read. */
	public static var made = 0;
	public static var dropped = 0;

	/** "N cached (M MP), +made -dropped" since the last call. */
	public static function summary():String
	{
		var out = cached.length + " groups cached (" + Math.round(pixels / 100000) / 10 + " MP), +" + made + " -" + dropped;
		made = dropped = 0;
		return out;
	}

	/** Called before a container is drawn. */
	public static function check(c:DisplayObjectContainer, renderer:openfl.display.DisplayObjectRenderer):Void
	{
		if (!enabled || c.stage == null || c == c.stage || renderer != c.stage.__renderer) return;
		if (c.__autoCached)
		{
			if (c.__renderDirty)
			{
				// Grace frames right after caching count down from below zero
				c.__autoDirty++;
				if (c.__autoDirty > 2) drop(c, true);
			}
			return;
		}
		if (c.__cacheAsBitmap || c.__isMask || c.scale9Grid != null || c.__filters != null) return;
		if (c.__autoBan > 0)
		{
			c.__autoBan--;
			return;
		}
		if (c.__renderDirty)
		{
			c.__autoCleanFrames = 0;
			return;
		}
		c.__autoCleanFrames++;
		if (c.__autoCleanFrames < CLEAN_FRAMES) return;
		c.__autoCleanFrames = 0;
		var area = worth(c);
		if (area <= 0)
		{
			// Not worth it or not possible: look again much later
			c.__autoBan = 600;
			return;
		}
		if (pixels + area > MAX_PIXELS) return;
		pixels += area;
		c.__autoArea = area;
		c.__autoCached = true;
		c.__autoDirty = -2;
		c.cacheAsBitmap = true;
		cached.push(c);
		made++;
	}

	/** Once per frame (Stage render): drops caches of groups that left the stage. */
	public static function frameDone():Void
	{
		frame++;
		if (frame % 120 != 0) return;
		var i = cached.length;
		while (i-- > 0)
		{
			var c = cached[i];
			if (c.stage == null || !c.__autoCached) drop(c, false);
			else if (c.__autoDirty > 0) c.__autoDirty--;
		}
	}

	static function drop(c:DisplayObjectContainer, changing:Bool):Void
	{
		cached.remove(c);
		if (!c.__autoCached) return;
		c.__autoCached = false;
		c.cacheAsBitmap = false;
		c.__autoCleanFrames = 0;
		// Frees the GPU texture now rather than whenever the object is collected
		var data = c.__cacheBitmapData;
		c.__cacheBitmap = null;
		c.__cacheBitmapBounds = null;
		c.__cacheBitmapData = null;
		c.__cacheBitmapRenderer = null;
		if (data != null) data.dispose();
		pixels = Math.max(0, pixels - c.__autoArea);
		c.__autoArea = 0;
		if (changing)
		{
			// Animated after all: leave it live, longer each time (10 s, 20 s, ... up to 2 min at 60 fps)
			c.__autoStrikes++;
			c.__autoBan = Std.int(Math.min(7200, 600 * c.__autoStrikes));
		}
		dropped++;
	}

	/** The group's size in screen pixels if caching it pays and is safe, else 0. */
	static function worth(c:DisplayObjectContainer):Float
	{
		var count = 0;
		var stack:Array<DisplayObject> = [c];
		while (stack.length > 0)
		{
			var o = stack.pop();
			if (o != c && o.__blendMode != null && o.__blendMode != NORMAL && o.__blendMode != LAYER) return 0;
			if (o != c && o.__cacheAsBitmap && !o.__autoCached) return 0;
			if (Std.isOfType(o, openfl.media.Video)) return 0;
			count++;
			if (count > MAX_OBJECTS) return 0;
			var children = o.__children;
			if (children != null) for (child in children) if (child.__visible) stack.push(child);
		}
		if (count < MIN_OBJECTS) return 0;
		var r = c.getBounds(c.stage);
		if (r.width <= 0 || r.height <= 0 || r.width > MAX_SIDE || r.height > MAX_SIDE) return 0;
		// Screen-sized layers change too often (scrolling worlds, fades) and cost a lot to cache
		if (r.width * r.height > c.stage.stageWidth * c.stage.stageHeight / 3) return 0;
		return r.width * r.height;
	}
}
