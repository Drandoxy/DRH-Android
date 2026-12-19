package android;

#if android
import flash.display.Stage;
import flash.events.Event;
import flash.filters.DropShadowFilter;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;

/**
	The status row in the top-right corner, on one line: the build label, the controller icon
	(ControllerStatus), and left of them the FPS number, switched in Settings > Display
	(SHOW FPS, on by default). The game's "gr:" id label moves from there to the bottom-left corner.
	Stays above everything.
**/
class FpsCounter {
	public static var layer(default, null):flash.display.Sprite;

	static var sStage:Stage;
	static var sBuild:TextField;
	/** A faint dark backing, so the row reads on bright scenes (the town's sky). **/
	static var sBack:flash.display.Shape;
	static var sFps:TextField;

	/** The SHOW FPS setting (FpsShownBinding). **/
	public static var shown(default, null) = true;

	/** dev.json townShot: only the town scene is drawn. **/
	public static var townShot = false;

	/** Hides everything but the town scene (the clip holding the battle gate) and the chain of parents up to the stage. **/
	static var sShotAt = -1.;

	static function hideAllButTown():Void {
		var scene = findNamed(sStage, "townScreen_button_battle_instance", 12);
		if (scene == null)
			return;
		// The town root's own children that the game adds over the art (friends bar, settings gear) are hidden too:
		// they reach past the 1920 x 1080 art or sit on the screen's edge strip (logged once)
		var town = scene.parent;
		for (i in 0...town.numChildren) {
			var c = town.getChildAt(i);
			var b = c.getBounds(town);
			var over = b.x < -10 || b.x + b.width > 1930 || b.y + b.height > 1090 || c.name == "settings" || c.name == "options";
			if (sShotAt < 0)
				trace("town child " + i + ": " + c.name + " " + Type.getClassName(Type.getClass(c)) + " " + Math.round(b.x) + "," + Math.round(b.y)
					+ " " + Math.round(b.width) + "x" + Math.round(b.height) + (over ? " (hidden)" : ""));
			if (over && c.visible)
				c.visible = false;
		}
		// 5 s after the town shows: its scene drawn at 2x (3840 x 2160) into files/townshot.png
		if (sShotAt < 0)
			sShotAt = haxe.Timer.stamp() + 5;
		else if (sShotAt > 0 && haxe.Timer.stamp() >= sShotAt) {
			sShotAt = 0;
			try {
				var bitmap = new flash.display.BitmapData(3840, 2160, false, 0x000000);
				var m = new flash.geom.Matrix();
				m.scale(2, 2);
				bitmap.draw(town, m, null, null, null, true);
				var png = bitmap.encode(bitmap.rect, new openfl.display.PNGEncoderOptions());
				sys.io.File.saveBytes(lime.system.System.applicationStorageDirectory + "townshot.png", png);
				// The plain background: only the scene's flat shapes, every clip (buildings, signs, animations,
				// seasonal decorations) hidden for the draw
				var hidden = [];
				for (i in 0...town.numChildren) {
					var c = town.getChildAt(i);
					if (!Std.isOfType(c, flash.display.Shape) && c.visible) {
						c.visible = false;
						hidden.push(c);
					}
				}
				var plain = new flash.display.BitmapData(3840, 2160, false, 0x000000);
				plain.draw(town, m, null, null, null, true);
				for (c in hidden)
					c.visible = true;
				sys.io.File.saveBytes(lime.system.System.applicationStorageDirectory + "townbg.png",
					plain.encode(plain.rect, new openfl.display.PNGEncoderOptions()));
				trace("town shot saved: " + lime.system.System.applicationStorageDirectory + "townshot.png");
			} catch (e:Dynamic) {
				trace("town shot failed: " + Std.string(e));
			}
		}
		var keep:flash.display.DisplayObject = scene.parent;
		while (keep != null && keep.parent != null) {
			var parent = keep.parent;
			for (i in 0...parent.numChildren) {
				var c = parent.getChildAt(i);
				if (c != keep && c.visible)
					c.visible = false;
			}
			keep = parent;
		}
	}

	static function findNamed(o:flash.display.DisplayObject, name:String, depth:Int):flash.display.DisplayObject {
		if (o.name == name)
			return o;
		if (depth > 0 && Std.isOfType(o, flash.display.DisplayObjectContainer)) {
			var c:flash.display.DisplayObjectContainer = cast o;
			for (i in 0...c.numChildren) {
				var found = findNamed(c.getChildAt(i), name, depth - 1);
				if (found != null)
					return found;
			}
		}
		return null;
	}

	static var sFrames = 0;
	static var sSince = 0.;
	static var sShownFps = -1;

	/** The game's "gr:<id>" label, found by its text (it comes from the game's own art). **/
	static var sIdLabel:TextField;
	static var sNextIdSearch = 0.;
	static var sIdSearches = 0;

	/** Stage y under the status row in the top-right corner (0 before it starts). **/
	public static function rowBottom():Float {
		if (sBack == null || layer == null || layer.stage == null)
			return 0;
		return sBack.getBounds(layer.stage).bottom;
	}

	public static function setShown(on:Bool):Void {
		shown = on;
		if (sFps != null)
			sFps.visible = on;
		sShownFps = -1;
		if (sBack != null)
			layout();
	}

	public static function start(stage:Stage):Void {
		if (layer != null || stage == null) return;
		sStage = stage;
		layer = new flash.display.Sprite();
		sBack = new flash.display.Shape();
		layer.addChild(sBack);
		sBuild = new TextField();
		sBuild.selectable = false;
		sBuild.mouseEnabled = false;
		sBuild.autoSize = TextFieldAutoSize.LEFT;
		sBuild.defaultTextFormat = new TextFormat("_sans", Std.int(Math.max(14, stage.stageHeight / 62)), 0xD8C9A3, false);
		sBuild.filters = [new DropShadowFilter(1, 45, 0x000000, 0.8, 2, 2, 1)];
		sBuild.alpha = 0.8;
		// The version only: the build date stays in the logs
		var label = BuildInfo.LABEL;
		var cut = label.indexOf(" (");
		sBuild.text = cut > 0 ? label.substr(0, cut) : label;
		layer.addChild(sBuild);
		sFps = new TextField();
		sFps.selectable = false;
		sFps.mouseEnabled = false;
		sFps.autoSize = TextFieldAutoSize.RIGHT;
		sFps.defaultTextFormat = new TextFormat("_sans", Std.int(Math.max(16, stage.stageHeight / 42)), 0x9EE37D, true);
		sFps.filters = [new DropShadowFilter(1, 45, 0x000000, 0.9, 2, 2, 1)];
		sFps.text = "0";
		sFps.visible = shown;
		layer.addChild(sFps);
		stage.addChild(layer);
		ControllerStatus.start(stage, layer, 0);
		layout();
		stage.addEventListener(Event.RESIZE, _ -> layout());
		stage.addEventListener(Event.ENTER_FRAME, onFrame, false, -1000);
	}

	/** Kept for Facade.setWideView: the row sits in the screen's corner either way. */
	public static function setWide(on:Bool):Void {
		if (layer != null)
			layout();
	}

	/** Right to left from the corner, clear of the rounded screen edge: controller, build label. */
	static function layout():Void {
		var margin = Math.round(sStage.stageHeight * 0.014);
		var gap = Math.round(sStage.stageHeight * 0.008);
		var rowHeight = ControllerStatus.width() * 0.75;
		var right = sStage.stageWidth - margin - Math.round(sStage.stageHeight * 0.02);
		// 16:9 and wider phones: their rounded corners hid half the controller icon, so the row moves in a bit
		if (sStage.stageWidth * 9 >= sStage.stageHeight * 16)
			right -= Math.round(sStage.stageHeight * 0.03);
		// Top-right corner (was the bottom right, under the touch buttons' reach)
		var top = Math.round(margin * 0.4);
		var x = right - ControllerStatus.width();
		ControllerStatus.placeAt(x, top);
		sBuild.x = x - gap - sBuild.width;
		sBuild.y = top + (rowHeight - sBuild.height) / 2;
		// Its right edge stays put while the number changes width (autoSize RIGHT)
		sFps.x = sBuild.x - gap * 2 - sFps.width;
		sFps.y = top + (rowHeight - sFps.height) / 2;
		var left = (sFps.visible ? sFps.x : sBuild.x) - gap * 2;
		var g = sBack.graphics;
		g.clear();
		g.beginFill(0x000000, 0.4);
		// Flush with the top and right screen edges; only the inner corner is rounded
		var r = rowHeight * 0.5;
		g.drawRoundRectComplex(left, 0, sStage.stageWidth - left, top + rowHeight + gap * 0.5, 0, 0, r, 0);
		g.endFill();
		placeIdLabel();
		layer.x = 0;
		layer.y = 0;
	}

	/** Top edge near the left corner, clear of the rounded screen corner. **/
	static function placeIdLabel():Void {
		var label = sIdLabel;
		if (label == null || label.parent == null || label.stage == null)
			return;
		// Smaller: the id is only needed for reports
		if (label.scaleX != 0.7)
			label.scaleX = label.scaleY = 0.7;
		// Right at the top edge (the bottom one belongs to the friends bar and the touch buttons), moved in from the
		// corner far enough that a rounded screen corner does not cut it
		var target = label.parent.globalToLocal(new flash.geom.Point(Math.round(sStage.stageHeight * 0.08), 0));
		if (Math.abs(label.x - target.x) > 0.5 || Math.abs(label.y - target.y) > 0.5) {
			label.x = target.x;
			label.y = target.y;
		}
	}

	static function findIdLabel(o:flash.display.DisplayObject, depth:Int):TextField {
		if (Std.isOfType(o, TextField)) {
			var t:TextField = cast o;
			return StringTools.startsWith(t.text, "gr:") ? t : null;
		}
		if (depth > 0 && Std.isOfType(o, flash.display.DisplayObjectContainer)) {
			var c:flash.display.DisplayObjectContainer = cast o;
			for (i in 0...c.numChildren) {
				var found = findIdLabel(c.getChildAt(i), depth - 1);
				if (found != null)
					return found;
			}
		}
		return null;
	}

	static function onFrame(_):Void {
		var now = haxe.Timer.stamp();
		if (townShot)
			hideAllButTown();
		sFrames++;
		if (now - sSince >= 0.5) {
			var fps = Math.round(sFrames / (now - sSince));
			sFrames = 0;
			sSince = now;
			if (shown && fps != sShownFps) {
				sShownFps = fps;
				var digits = sFps.text.length;
				sFps.text = Std.string(fps);
				// The backing follows a number that gained or lost a digit
				if (sFps.text.length != digits)
					layout();
			}
		}
		// The id label: searched for a while after start (a few times a second), then kept in its corner
		if (sIdLabel == null || sIdLabel.stage == null) {
			if (now >= sNextIdSearch && sIdSearches < 600) {
				sNextIdSearch = now + 0.5;
				sIdSearches++;
				sIdLabel = findIdLabel(sStage, 8);
				if (sIdLabel != null)
					trace("id label found: " + openfl.display._internal.RenderStats.describe(sIdLabel));
			}
		} else
			placeIdLabel();
		if (layer.parent != null && layer.parent.getChildIndex(layer) != layer.parent.numChildren - 1) {
			layer.parent.addChild(layer); // above everything
		}
	}
}
#end
