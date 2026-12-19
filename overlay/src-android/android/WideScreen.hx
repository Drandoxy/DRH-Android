package android;

#if android
import flash.display.DisplayObject;
import flash.display.DisplayObjectContainer;
import flash.geom.Point;

/**
	Screens drawn for 1920 x 1080 on screens of another shape (wide phones, 16:10 and 4:3 tablets): their
	full-screen backgrounds (a dim, a sunburst) are stretched over the whole view, the rest stays centred.
**/
class WideScreen {
	/** What was stretched, and the size it was given: a timeline that puts its own size back is noticed. **/
	static var sApplied = new haxe.ds.ObjectMap<DisplayObject, Array<Float>>();

	/**
		Stretches `background` (laid out to cover the 1920 x 1080 design) over the whole view of `facade`.
		Cheap when nothing changed; call it again when the view changes or the timeline may have moved it.
	**/
	public static function cover(background:DisplayObject, facade:brain.facade.Facade):Void {
		if (background == null || background.parent == null || facade.scalingRoot == null)
			return;
		var applied = sApplied.get(background);
		var key = facade.viewWidth * 10000 + facade.viewHeight;
		if (applied != null && applied[0] == background.scaleX && applied[1] == background.scaleY && applied[2] == background.x
			&& applied[3] == background.y && applied[4] == key)
			return;
		var parent = background.parent;
		var root = facade.scalingRoot;
		// The design area and the whole view, both in the background's parent space
		var topLeft = parent.globalToLocal(root.localToGlobal(new Point(0, 0)));
		var bottomRight = parent.globalToLocal(root.localToGlobal(new Point(facade.viewWidth, facade.viewHeight)));
		var bounds = background.getBounds(parent);
		if (bounds.width <= 0 || bounds.height <= 0)
			return;
		var kx = (bottomRight.x - topLeft.x) / bounds.width * 1.01;
		var ky = (bottomRight.y - topLeft.y) / bounds.height * 1.01;
		if (kx < 1) kx = 1;
		if (ky < 1) ky = 1;
		var cx = (topLeft.x + bottomRight.x) / 2;
		var cy = (topLeft.y + bottomRight.y) / 2;
		var bx = bounds.x + bounds.width / 2;
		var by = bounds.y + bounds.height / 2;
		// Scaled about its own origin, then moved so its centre is the view's centre
		background.scaleX *= kx;
		background.scaleY *= ky;
		background.x = cx - (bx - background.x) * kx;
		background.y = cy - (by - background.y) * ky;
		sApplied.set(background, [background.scaleX, background.scaleY, background.x, background.y, key]);
	}

	/**
		A two-door gate (the dungeon loading screen) on a screen wider than its picture (21:9 phones): the outer
		strip of each door is copied once, mirrored, into the empty side behind it, so the wood and the spiked
		bar carry on to the screen's edges. The doors are the two direct children of `screen` about half its
		width; its timeline rebuilds them every frame, so they are not changed. Returns the side pictures
		(added behind `screen`, to remove with the screen), or null when there is nothing to fill yet.
	**/
	public static function gateWings(screen:DisplayObjectContainer, facade:brain.facade.Facade):Array<flash.display.Bitmap> {
		if (screen == null || screen.parent == null || facade.scalingRoot == null)
			return null;
		var doors:Array<DisplayObject> = [];
		for (i in 0...screen.numChildren) {
			var child = screen.getChildAt(i);
			var w = child.getBounds(screen).width;
			// A door is about half the gate; the full-width text layer is not one
			if (child.visible && w >= 800 && w <= 1600)
				doors.push(child);
		}
		// The two that meet in the middle (one ends where the other starts); a text layer of similar width does not
		var pair:Array<DisplayObject> = null;
		for (i in 0...doors.length)
			for (j in 0...doors.length) {
				if (i == j || pair != null)
					continue;
				var l = doors[i].getBounds(screen);
				var r = doors[j].getBounds(screen);
				if (l.x < r.x && Math.abs(l.x + l.width - r.x) < 40)
					pair = [doors[i], doors[j]];
			}
		if (pair == null)
			return null;
		doors = pair;
		var root = facade.scalingRoot;
		var topLeft = screen.globalToLocal(root.localToGlobal(new Point(0, 0)));
		var bottomRight = screen.globalToLocal(root.localToGlobal(new Point(facade.viewWidth, facade.viewHeight)));
		var a = doors[0].getBounds(screen);
		var b = doors[1].getBounds(screen);
		var gateLeft = Math.min(a.x, b.x);
		var gateRight = Math.max(a.x + a.width, b.x + b.width);
		var overlap = 12.0;
		var wings:Array<flash.display.Bitmap> = [];
		var parent = screen.parent;
		var index = parent.getChildIndex(screen);
		for (side in 0...2) {
			var gap = side == 0 ? gateLeft - topLeft.x : bottomRight.x - gateRight;
			if (gap <= 2)
				continue;
			var width = Math.ceil(gap + overlap * 2);
			var height = Math.ceil(bottomRight.y - topLeft.y);
			// The strip just inside the door's outer edge, drawn at the screen's own scale
			var sourceX = side == 0 ? gateLeft + overlap : gateRight - overlap - width;
			var data = new flash.display.BitmapData(width, height, true, 0);
			var m = new flash.geom.Matrix();
			m.translate(-sourceX, -topLeft.y);
			data.draw(screen, m, null, null, null, true);
			var wing = new flash.display.Bitmap(data, flash.display.PixelSnapping.NEVER, true);
			// Mirrored about the door's outer edge (scaleX -1 draws leftwards from x)
			wing.scaleX = -screen.scaleX;
			wing.scaleY = screen.scaleY;
			var mirrorX = side == 0 ? gateLeft + overlap : gateRight - overlap + width;
			var p = parent.globalToLocal(screen.localToGlobal(new Point(mirrorX, topLeft.y)));
			wing.x = p.x;
			wing.y = p.y;
			parent.addChildAt(wing, index);
			wings.push(wing);
		}
		return wings;
	}

	public static function removeWings(wings:Array<flash.display.Bitmap>):Void {
		if (wings == null)
			return;
		for (wing in wings) {
			if (wing.parent != null)
				wing.parent.removeChild(wing);
			if (wing.bitmapData != null)
				wing.bitmapData.dispose();
		}
	}

	/**
		Stretches the direct children of `screen` that cover at least the whole 1920 x 1080 design (its
		backgrounds); smaller ones (logos, text) are left alone.
	**/
	public static function coverBackgrounds(screen:DisplayObjectContainer, facade:brain.facade.Facade):Void {
		if (screen == null || screen.parent == null || !screen.visible)
			return;
		var root = facade.scalingRoot;
		for (i in 0...screen.numChildren) {
			var child = screen.getChildAt(i);
			if (sApplied.exists(child)) {
				cover(child, facade);
				continue;
			}
			var b = child.getBounds(root);
			if (b.width >= 1900 && b.height >= 1060)
				cover(child, facade);
		}
	}

	/** A screen closed: what it stretched is let go. **/
	public static function clear():Void {
		sApplied = new haxe.ds.ObjectMap();
	}

	public static function forget(o:DisplayObject):Void {
		if (o != null)
			sApplied.remove(o);
	}
}
#end
