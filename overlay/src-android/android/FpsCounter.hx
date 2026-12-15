package android;

#if android
import flash.display.Stage;
import flash.events.Event;
import flash.filters.DropShadowFilter;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;

/**
	A small frames-per-second readout in the top-left corner, refreshed twice a second. Its layer
	also holds the controller status icon (ControllerStatus) and stays above everything.
**/
class FpsCounter {
	public static var field(default, null):TextField;
	public static var layer(default, null):flash.display.Sprite;

	static var sStage:Stage;
	static var sFrames:Int = 0;
	static var sSince:Float = 0;

	public static function start(stage:Stage):Void {
		if (field != null || stage == null) return;
		sStage = stage;
		field = new TextField();
		field.selectable = false;
		field.mouseEnabled = false;
		field.autoSize = TextFieldAutoSize.LEFT;
		field.defaultTextFormat = new TextFormat("_sans", Std.int(Math.max(14, stage.stageHeight / 50)), 0xFFE27A, true);
		field.filters = [new DropShadowFilter(1, 45, 0x000000, 1, 2, 2, 2)];
		field.text = "-- FPS";
		field.x = 6;
		field.y = 4;
		layer = new flash.display.Sprite();
		layer.addChild(field);
		var build = new TextField();
		build.selectable = false;
		build.mouseEnabled = false;
		build.autoSize = TextFieldAutoSize.LEFT;
		build.defaultTextFormat = new TextFormat("_sans", Std.int(Math.max(11, stage.stageHeight / 75)), 0xD8C9A3, false);
		build.filters = [new DropShadowFilter(1, 45, 0x000000, 1, 2, 2, 2)];
		build.text = BuildInfo.LABEL;
		build.x = field.x;
		build.y = field.y + field.height;
		layer.addChild(build);
		stage.addChild(layer);
		placeLayer();
		stage.addEventListener(Event.RESIZE, _ -> placeLayer());
		ControllerStatus.start(stage, layer, build.y + build.height + 6);
		KeyboardToggle.start(stage, layer, build.y + build.height + 6 + Math.max(1, stage.stageHeight / 1080) * 40);
		sSince = haxe.Timer.stamp();
		stage.addEventListener(Event.ENTER_FRAME, onFrame, false, -1000);
	}

	static var sWide = false;

	/** The dungeon fills the whole screen (Facade.setWideView): no side bar to sit in. */
	public static function setWide(on:Bool):Void {
		sWide = on;
		if (layer != null)
			placeLayer();
	}

	/**
	 * Away from the corner: phones round it off and often put the camera there. In the side bar, or
	 * when the dungeon fills the screen, below the hero's portrait and the ally-heroes panel.
	 */
	static function placeLayer():Void {
		layer.x = Math.round(sStage.stageWidth * 0.045);
		layer.y = Math.round(sStage.stageHeight * (sWide ? 0.31 : 0.03));
	}

	static function onFrame(_):Void {
		sFrames++;
		var now = haxe.Timer.stamp();
		var elapsed = now - sSince;
		if (elapsed >= 0.5) {
			field.text = Math.round(sFrames / elapsed) + " FPS";
			sFrames = 0;
			sSince = now;
		}
		if (layer.parent != null && layer.parent.getChildIndex(layer) != layer.parent.numChildren - 1) {
			layer.parent.addChild(layer); // above everything
		}
	}
}
#end
