package android;

#if android
import flash.display.BitmapData;
import flash.display.DisplayObjectContainer;
import flash.display.Shape;
import flash.geom.Matrix;

/**
	The world map's parchment ends a little above the bottom of the display (hidden behind the friends bar on 16:9,
	black beside it on wide phones and below it on tablets). This continues the paper downwards: a tile sampled from
	the map's own bottom edge, mirrored so it repeats without a seam, drawn under the map and scrolling with it.
**/
class MapFloor {
	/** The map's own big picture: the 10400 x 1110 strip, a shape about 9.4 times as wide as it is high. **/
	static function mapPicture(c:DisplayObjectContainer, depth:Int):flash.display.DisplayObject {
		for (i in 0...c.numChildren) {
			var o = c.getChildAt(i);
			if (Std.isOfType(o, Shape) || Std.isOfType(o, flash.display.Bitmap)) {
				var r = o.getBounds(c);
				if (r.width > 4000 && Math.abs(r.width / r.height - 10400 / 1110) < 0.15)
					return o;
			} else if (depth > 0 && Std.isOfType(o, DisplayObjectContainer)) {
				var found = mapPicture(cast o, depth - 1);
				if (found != null)
					return found;
			}
		}
		return null;
	}

	public static function extend(map:DisplayObjectContainer):Void {
		if (map == null || map.numChildren == 0 || map.getChildByName("android_map_floor") != null)
			return;
		try {
			var b = map.getBounds(map);
			if (b.width < 64 || b.height < 64)
				return;
			// The land painted further down (assets-android/ui/map-ext-0..2.jpg: rows 1065-1590 of the 10400 x 1110
			// map picture, ending in its torn border), over the picture's own border
			var art = mapPicture(map, 3);
			if (art != null && openfl.utils.Assets.exists("ui/map-ext-0.jpg")) {
				var ab = art.getBounds(map);
				var scale = ab.width / 10400;
				var holder = new flash.display.Sprite();
				holder.mouseEnabled = false;
				holder.mouseChildren = false;
				var x = 0.0;
				for (k in 0...3) {
					var piece = openfl.utils.Assets.getBitmapData("ui/map-ext-" + k + ".jpg", true);
					if (piece == null)
						break;
					var bitmap = new flash.display.Bitmap(piece, flash.display.PixelSnapping.NEVER, true);
					bitmap.scaleX = bitmap.scaleY = scale;
					bitmap.x = ab.x + x * scale;
					bitmap.y = ab.y + 1065 * scale;
					x += piece.width;
					holder.addChild(bitmap);
				}
				holder.name = "android_map_extension";
				// Right above the picture (or the part of the map holding it), so its old border is covered
				var top:flash.display.DisplayObject = art;
				while (top.parent != null && top.parent != map)
					top = top.parent;
				var at = top.parent == map ? map.getChildIndex(top) + 1 : map.numChildren;
				map.addChildAt(holder, at);
				// The paper carries on below the painted part
				b = new flash.geom.Rectangle(b.x, b.y, b.width, ab.y + 1590 * scale - b.y);
			}
			// The paper tile made for this (assets-android/ui/map-paper.jpg, seamless), else one sampled from the map
			var paper = openfl.utils.Assets.exists("ui/map-paper.jpg") ? openfl.utils.Assets.getBitmapData("ui/map-paper.jpg", true) : null;
			if (paper != null) {
				var floor = new Shape();
				// A little zoomed in: the map's own paper has slightly larger creases and blotches than the tile
				var zoom = new Matrix();
				zoom.scale(1.25, 1.25);
				floor.graphics.beginBitmapFill(paper, zoom, true, true);
				floor.graphics.drawRect(b.x - 2000, b.bottom - 8, b.width + 4000, 1600);
				floor.graphics.drawRect(b.x - 2000, b.y - 1600, b.width + 4000, 1600 + 8);
				floor.graphics.endFill();
				floor.name = "android_map_floor";
				map.addChildAt(floor, 0);
				return;
			}
			var w = 512;
			var h = 32;
			// From the middle of the bottom edge, a little above it (clear of the edge's own antialiasing)
			var strip = new BitmapData(w, h, false, 0);
			var m = new Matrix();
			m.translate(-(b.x + b.width * 0.5 - w * 0.5), -(b.bottom - h - 6));
			strip.draw(map, m, null, null, null, true);
			var tile = new BitmapData(w, h * 2, false, 0);
			tile.copyPixels(strip, strip.rect, new flash.geom.Point(0, 0));
			var flip = new Matrix(1, 0, 0, -1, 0, h * 2);
			tile.draw(strip, flip);
			strip.dispose();
			var floor = new Shape();
			var fm = new Matrix();
			fm.translate(0, b.bottom - 8);
			floor.graphics.beginBitmapFill(tile, fm, true, true);
			floor.graphics.drawRect(b.x - 2000, b.bottom - 8, b.width + 4000, 1600);
			floor.graphics.endFill();
			floor.name = "android_map_floor";
			map.addChildAt(floor, 0);
		} catch (e:Dynamic) {
			trace("map floor: " + Std.string(e));
		}
	}
}
#end
