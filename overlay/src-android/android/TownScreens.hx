package android;

#if android
import flash.display.Bitmap;
import flash.display.DisplayObject;
import flash.display.MovieClip;
import flash.display.Sprite;

/**
	Every town screen over the whole display, whatever its shape (21:9 phones, 16:10 and 4:3 tablets). The screens
	are drawn for 16:9, so on entering one:
	- the dark frame and side pictures past the 16:9 view go away;
	- the header keeps to the top edge (ScreenAnchor);
	- the picture behind the screen reaches every edge: extended art where there is some (strips of the same picture
	  drawn past its edges, assets-android/ui/<art>-left/right/top/bottom.jpg at 1.5 x the 1920 x 1080 design, cut
	  from a 2560 x 1440 extension), else the screen's own background scaled up to cover the display.
**/
class TownScreens {
	static inline final STRIP_SCALE = 1 / 1.5;

	/** Bars drawn along the bottom of the town screens (Storage, Shop, Training). **/
	static final BOTTOM_BARS = ["weapon_picker", "stuff_picker", "potion_picker", "pet_picker", "hero_picker"];

	/** The first object called `name` in `o`'s tree, `depth` levels down at most. **/
	static function named(o:DisplayObject, name:String, depth:Int):DisplayObject {
		if (o.name == name)
			return o;
		if (depth > 0 && Std.isOfType(o, flash.display.DisplayObjectContainer)) {
			var c:flash.display.DisplayObjectContainer = cast o;
			for (i in 0...c.numChildren) {
				var found = named(c.getChildAt(i), name, depth - 1);
				if (found != null)
					return found;
			}
		}
		return null;
	}

	static var sStrips = new haxe.ds.ObjectMap<Sprite, Sprite>();
	static var sCovered:DisplayObject;
	static var sCoveredMatrix:flash.geom.Matrix;
	static var sFacade:facade.DBFacade;

	/** `art`: the extended picture's asset prefix, or null to cover with the screen's own background. **/
	public static function enter(facade:facade.DBFacade, root:Sprite, clip:MovieClip, header:DisplayObject, art:String):Void {
		sFacade = facade;
		// A screen entered again without leaving starts from its own layout (no zoom on top of zoom)
		stopSearch();
		restoreCover();
		// Pins from a screen entered before without leaving it would add their edge offset a second time
		ScreenAnchor.unpinAll();
		var stage = facade.stageRef;
		if (stage == null || root == null)
			return;
		if (header != null)
			ScreenAnchor.pin(facade, () -> header, 0, -1);
		// The bars along the bottom of the screens (hero and item pickers) keep to the bottom edge. Some load a
		// moment later (Storage), so they are looked for over the first seconds.
		var until = haxe.Timer.stamp() + 6;
		for (name in BOTTOM_BARS) {
			// A tree search a few times a second, not every frame
			var next = 0.0;
			ScreenAnchor.pin(facade, () -> {
				var now = haxe.Timer.stamp();
				if (now > until || now < next || facade.scalingRoot == null)
					return null;
				next = now + 0.25;
				return named(facade.scalingRoot, name, 8);
			}, 0, 1);
		}
		var shape = stage.stageWidth / Math.max(1, stage.stageHeight);
		if (Math.abs(shape - 16 / 9) < 0.01)
			return;
		facade.showSideArt(false);
		var stripped = art != null && strips(facade, root, art, shape > 16 / 9);
		if (stripped)
			return;
		// No extended art: cover with the screen's background. Screens add theirs as they load (Storage puts its
		// own over the town's), so the topmost one is looked for over the first seconds.
		sClip = clip;
		sSearchUntil = haxe.Timer.stamp() + 4;
		stage.addEventListener(flash.events.Event.ENTER_FRAME, searchCover);
	}

	static var sClip:MovieClip;
	static var sSearchUntil = 0.0;

	static function searchCover(e:flash.events.Event):Void {
		var clip = sClip;
		if (clip == null || haxe.Timer.stamp() > sSearchUntil) {
			stopSearch();
			return;
		}
		if (clip.stage == null)
			return;
		// Whole town UI tree: screens like Storage add their picture outside the screen's own clip
		var top = sFacade.scalingRoot == null ? null : topBackground(sFacade.scalingRoot, clip, 5);
		if (top != null && top != sCovered) {
			restoreCover();
			cover(top, clip);
		}
	}

	static function stopSearch():Void {
		sClip = null;
		if (sFacade != null && sFacade.stageRef != null)
			sFacade.stageRef.removeEventListener(flash.events.Event.ENTER_FRAME, searchCover);
	}

	/** The last-drawn 1920 x 1080 background: a bottom child of `c` or of its children, `depth` levels down. **/
	static function topBackground(c:flash.display.DisplayObjectContainer, clip:MovieClip, depth:Int):DisplayObject {
		var found:DisplayObject = null;
		if (c.numChildren == 0)
			return null;
		var first = c.getChildAt(0);
		if (first == sCovered || fullScreen(first, clip))
			found = first;
		if (depth > 0)
			for (i in 0...c.numChildren) {
				var child = c.getChildAt(i);
				if (child.visible && Std.isOfType(child, flash.display.DisplayObjectContainer)) {
					var inner = topBackground(cast child, clip, depth - 1);
					if (inner != null)
						found = inner;
				}
			}
		return found;
	}

	static function fullScreen(o:DisplayObject, clip:MovieClip):Bool {
		if (!o.visible)
			return false;
		var b = o.getBounds(clip);
		return b.width >= 1880 && b.width <= 1960 && b.height >= 1040 && b.height <= 1120;
	}

	static function restoreCover():Void {
		if (sCovered != null) {
			sCovered.transform.matrix = sCoveredMatrix;
			sCovered = null;
		}
	}

	public static function exit(root:Sprite):Void {
		var holder = root == null ? null : sStrips.get(root);
		if (holder != null)
			holder.visible = false;
		stopSearch();
		restoreCover();
		if (sFacade != null)
			sFacade.showSideArt(true);
		ScreenAnchor.unpinAll();
	}

	/** Extended art strips under everything (UI pinned to the edges draws over them). False when the art is missing. **/
	static function strips(facade:facade.DBFacade, root:Sprite, art:String, wide:Bool):Bool {
		var holder = sStrips.get(root);
		if (holder != null) {
			holder.visible = true;
			return true;
		}
		var sides = wide ? ["left", "right"] : ["top", "bottom"];
		for (side in sides)
			if (!openfl.utils.Assets.exists("ui/" + art + "-" + side + ".jpg"))
				return false;
		holder = new Sprite();
		holder.mouseEnabled = false;
		holder.mouseChildren = false;
		try {
			if (wide) {
				add(holder, art, "left", -320, -180);
				add(holder, art, "right", 1920, -180);
			} else {
				add(holder, art, "top", 0, -180);
				add(holder, art, "bottom", 0, 1080);
			}
		} catch (e:Dynamic) {
			trace("town screens: " + Std.string(e));
			return false;
		}
		facade.addRootDisplayObject(holder, -1);
		sStrips.set(root, holder);
		return true;
	}

	static function add(holder:Sprite, art:String, side:String, x:Float, y:Float):Void {
		var picture = openfl.utils.Assets.getBitmapData("ui/" + art + "-" + side + ".jpg", true);
		if (picture == null)
			throw "no picture " + art + "-" + side;
		var bitmap = new Bitmap(picture, flash.display.PixelSnapping.NEVER, true);
		bitmap.scaleX = bitmap.scaleY = STRIP_SCALE;
		bitmap.x = x;
		bitmap.y = y;
		holder.addChild(bitmap);
	}

	/** Scales `bg` evenly to cover the display, centred. **/
	static function cover(bg:DisplayObject, clip:MovieClip):Void {
		var stage = clip.stage;
		var b = bg.getBounds(clip);
		var a = clip.globalToLocal(new flash.geom.Point(0, 0));
		var z = clip.globalToLocal(new flash.geom.Point(stage.stageWidth, stage.stageHeight));
		var scale = Math.max((z.x - a.x) / b.width, (z.y - a.y) / b.height) * 1.005;
		sCovered = bg;
		sCoveredMatrix = bg.transform.matrix.clone();
		var m = bg.transform.matrix;
		m.scale(scale, scale);
		bg.transform.matrix = m;
		var nb = bg.getBounds(clip);
		bg.x += (a.x + z.x) * 0.5 - (nb.x + nb.width * 0.5);
		bg.y += (a.y + z.y) * 0.5 - (nb.y + nb.height * 0.5);
	}
}
#end
