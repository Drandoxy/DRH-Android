package android;

#if android
import flash.display.Bitmap;
import flash.display.Sprite;
import flash.display.Stage;
import flash.events.Event;
import flash.events.TouchEvent;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;

/**
	Settings > Controls > Controller bindings on Android (the desktop game opens Steam's
	configurator there): one row per action with its button; tap a row, then press the
	controller button to give it. A button already in use swaps with the old one.
**/
class PadBindingsPanel {
	static var sLayer:Sprite;
	static var sStage:Stage;
	static var sRows:Array<Sprite> = [];
	static var sWaiting = -1;

	public static function open(stage:Stage):Void {
		if (sLayer != null || stage == null) return;
		sStage = stage;
		sLayer = new Sprite();
		sLayer.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) e.stopPropagation());
		for (type in [flash.events.MouseEvent.MOUSE_DOWN, flash.events.MouseEvent.CLICK]) {
			sLayer.addEventListener(type, function(e:flash.events.MouseEvent) e.stopPropagation());
		}
		stage.addChild(sLayer);
		stage.addEventListener(Event.ENTER_FRAME, keepOnTop);
		stage.addEventListener(Event.RESIZE, rebuild);
		rebuild(null);
	}

	static function close():Void {
		GamepadInput.capture = null;
		sWaiting = -1;
		sStage.removeEventListener(Event.ENTER_FRAME, keepOnTop);
		sStage.removeEventListener(Event.RESIZE, rebuild);
		if (sLayer.parent != null) sLayer.parent.removeChild(sLayer);
		sLayer = null;
	}

	static function keepOnTop(_):Void {
		if (sLayer != null && sLayer.parent != null) sLayer.parent.setChildIndex(sLayer, sLayer.parent.numChildren - 1);
	}

	static function text(value:String, size:Float, color:Int, title:Bool = false):TextField {
		var field = new TextField();
		field.selectable = field.mouseEnabled = false;
		field.autoSize = TextFieldAutoSize.LEFT;
		GameFont.style(field, title, size, color);
		field.text = value;
		return field;
	}

	static function rebuild(_):Void {
		if (sLayer == null) return;
		sLayer.removeChildren();
		sRows = [];
		var w = sStage.stageWidth;
		var h = sStage.stageHeight;
		var g = sLayer.graphics;
		g.clear();
		g.beginFill(0x000000, 0.7);
		g.drawRect(0, 0, w, h);
		g.endFill();
		var panelW = Math.min(w * 0.9, h * 1.5);
		var panelH = h * 0.9;
		var px = (w - panelW) / 2;
		var py = (h - panelH) / 2;
		if (!TouchControls.UiArt.drawSliced(sLayer, "ui_panel", px, py, panelW, panelH, 72, h * 0.07)) {
			g.lineStyle(Math.max(3, h * 0.006), 0x2A1406, 1);
			g.beginFill(0x3B2210, 1);
			g.drawRoundRect(px, py, panelW, panelH, h * 0.04, h * 0.04);
			g.endFill();
			g.lineStyle();
		}
		var size = Math.max(14, h * 0.032);
		var title = text("CONTROLLER BINDINGS", size * 1.3, 0xFFD34A, true);
		title.x = px + h * 0.06;
		title.y = py + h * 0.045;
		sLayer.addChild(title);
		var hint = text(sWaiting >= 0 ? "Press a controller button for " + PadBindings.NAMES[sWaiting] + " (tap to cancel)" : "Tap an action, then press a controller button",
			size * 0.8, 0xF6E7C1);
		hint.x = title.x;
		hint.y = title.y + title.height;
		sLayer.addChild(hint);
		// Two columns of rows
		var top = hint.y + hint.height + h * 0.02;
		var bottomBar = h * 0.14;
		var columns = 2;
		var perColumn = Math.ceil(PadBindings.ACTIONS.length / columns);
		var rowH = Math.min(h * 0.11, (py + panelH - bottomBar - top) / perColumn);
		var colW = (panelW - h * 0.12 - h * 0.03) / columns;
		for (i in 0...PadBindings.ACTIONS.length) {
			var column = Std.int(i / perColumn);
			var row = new Sprite();
			row.mouseChildren = false;
			var rg = row.graphics;
			rg.beginFill(i == sWaiting ? 0x8A5A1C : 0x5A3418, 1);
			rg.drawRoundRect(0, 0, colW, rowH * 0.86, rowH * 0.3, rowH * 0.3);
			rg.endFill();
			var label = text(PadBindings.NAMES[i], size, 0xFFFFFF);
			label.x = rowH * 0.25;
			label.y = (rowH * 0.86 - label.height) / 2;
			row.addChild(label);
			var button = PadBindings.buttonFor(PadBindings.ACTIONS[i]);
			var art = TouchControls.padArt(button);
			var badgeH = rowH * 0.7;
			if (art != null) {
				var picture = new Bitmap(art, flash.display.PixelSnapping.NEVER, true);
				var pill = button.length == 2 && button.charAt(0) != "D";
				var scale = badgeH * (pill ? 1.3 : 1) / art.width;
				picture.scaleX = picture.scaleY = scale;
				picture.x = colW - art.width * scale - rowH * 0.2;
				picture.y = (rowH * 0.86 - art.height * scale) / 2;
				row.addChild(picture);
			} else {
				var name = text(button == null ? "-" : button, size, 0xFFD34A);
				name.x = colW - name.width - rowH * 0.3;
				name.y = (rowH * 0.86 - name.height) / 2;
				row.addChild(name);
			}
			row.x = px + h * 0.06 + column * (colW + h * 0.03);
			row.y = top + (i % perColumn) * rowH;
			var index = i;
			row.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
				e.stopPropagation();
				waitFor(index);
			});
			sLayer.addChild(row);
			sRows.push(row);
		}
		var y = py + panelH - bottomBar - h * 0.02;
		var x = px + panelW - h * 0.06;
		for (caption in ["Close", "Reset"]) {
			var button = new Sprite();
			button.mouseChildren = false;
			var label = text(caption.toUpperCase(), size, 0xFFFFFF, true);
			var bw = Math.max(label.width + size * 1.6, h * 0.2);
			var bh = bottomBar * 0.75;
			var bg = button.graphics;
			if (TouchControls.UiArt.drawButton(button, caption == "Close", bw, bh)) {
				bg.beginFill(0, 0.004);
				bg.drawRect(0, 0, bw, bh);
				bg.endFill();
			} else {
				bg.lineStyle(Math.max(2, h * 0.005), 0x2A1406, 1);
				bg.beginFill(caption == "Close" ? 0xE8961E : 0x6B3E1A, 1);
				bg.drawRoundRect(0, 0, bw, bh, bh * 0.4, bh * 0.4);
				bg.endFill();
			}
			label.x = (bw - label.width) / 2;
			label.y = (bh - label.height) / 2;
			button.addChild(label);
			x -= bw;
			button.x = x;
			button.y = y;
			x -= h * 0.03;
			button.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
				e.stopPropagation();
				if (caption == "Close") close() else {
					PadBindings.reset();
					rebuild(null);
				}
			});
			sLayer.addChild(button);
		}
	}

	static function waitFor(index:Int):Void {
		if (sWaiting == index) {
			sWaiting = -1;
			GamepadInput.capture = null;
		} else {
			sWaiting = index;
			GamepadInput.capture = function(button:String) {
				PadBindings.bind(PadBindings.ACTIONS[index], button);
				sWaiting = -1;
				rebuild(null);
			};
		}
		rebuild(null);
	}
}
#end
