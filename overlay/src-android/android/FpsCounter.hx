package android;

#if android
import flash.display.Stage;
import flash.events.Event;
import flash.filters.DropShadowFilter;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;

/**
	The status row in the bottom-right corner, on one line: the build label, the controller icon
	(ControllerStatus). Stays above everything. (No FPS
	readout here: the FPS Booster mod shows it.)
**/
class FpsCounter {
	public static var layer(default, null):flash.display.Sprite;

	static var sStage:Stage;
	static var sBuild:TextField;

	public static function start(stage:Stage):Void {
		if (layer != null || stage == null) return;
		sStage = stage;
		layer = new flash.display.Sprite();
		sBuild = new TextField();
		sBuild.selectable = false;
		sBuild.mouseEnabled = false;
		sBuild.autoSize = TextFieldAutoSize.LEFT;
		sBuild.defaultTextFormat = new TextFormat("_sans", Std.int(Math.max(10, stage.stageHeight / 95)), 0xD8C9A3, false);
		sBuild.filters = [new DropShadowFilter(1, 45, 0x000000, 0.8, 2, 2, 1)];
		sBuild.alpha = 0.8;
		sBuild.text = BuildInfo.LABEL;
		layer.addChild(sBuild);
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
		var top = sStage.stageHeight - margin - rowHeight;
		var x = right - ControllerStatus.width();
		ControllerStatus.placeAt(x, top);
		sBuild.x = x - gap - sBuild.width;
		sBuild.y = top + (rowHeight - sBuild.height) / 2;
		layer.x = 0;
		layer.y = 0;
	}

	static function onFrame(_):Void {
		if (layer.parent != null && layer.parent.getChildIndex(layer) != layer.parent.numChildren - 1) {
			layer.parent.addChild(layer); // above everything
		}
	}
}
#end
