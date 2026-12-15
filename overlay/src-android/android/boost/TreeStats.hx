package android.boost;

import openfl.display.DisplayObject;
import openfl.display.DisplayObjectContainer;

/** Counts what the OpenFL display tree holds, to find what makes it slow to draw. Logged once per place. **/
class TreeStats {
	public static function describe(root:DisplayObject):String {
		var c = {all: 0, shown: 0, filters: 0, cached: 0, shapes: 0, texts: 0, clips: 0, playing: 0, bitmaps: 0, masks: 0, blends: 0};
		var filterNames = new Map<String, Int>();
		function walk(o:DisplayObject, visible:Bool) {
			c.all++;
			var on = visible && o.visible && o.alpha > 0;
			if (!on) return;
			c.shown++;
			if (o.filters != null && o.filters.length > 0) {
				c.filters++;
				for (f in o.filters) {
					var n = Type.getClassName(Type.getClass(f));
					filterNames[n] = (filterNames.exists(n) ? filterNames[n] : 0) + 1;
				}
			}
			if (o.cacheAsBitmap) c.cached++;
			if (o.mask != null) c.masks++;
			if (o.blendMode != null && Std.string(o.blendMode) != "normal") c.blends++;
			if (Std.isOfType(o, openfl.display.Shape) || (Std.isOfType(o, openfl.display.Sprite) && @:privateAccess (cast o : openfl.display.Sprite).__graphics != null)) c.shapes++;
			if (Std.isOfType(o, openfl.text.TextField)) c.texts++;
			if (Std.isOfType(o, openfl.display.Bitmap)) c.bitmaps++;
			if (Std.isOfType(o, openfl.display.MovieClip)) {
				var m:openfl.display.MovieClip = cast o;
				if (m.totalFrames > 1) {
					c.clips++;
					if (m.isPlaying) c.playing++;
				}
			}
			if (Std.isOfType(o, DisplayObjectContainer)) {
				var d:DisplayObjectContainer = cast o;
				for (i in 0...d.numChildren) walk(d.getChildAt(i), on);
			}
		}
		walk(root, true);
		var f = [for (k in filterNames.keys()) k.split(".").pop() + " " + filterNames[k]].join(", ");
		return 'tree: ${c.all} objects, ${c.shown} shown, ${c.filters} with filters ($f), ${c.cached} cacheAsBitmap, ${c.shapes} vector, ${c.texts} text, ${c.bitmaps} bitmaps, ${c.clips} clips (${c.playing} playing), ${c.masks} masks, ${c.blends} blend modes';
	}
}
