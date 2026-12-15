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
	/** The row or button the controller is on: actions, then Reset, then Close. **/
	static var sFocus = 0;
	static var sButtons:Array<Sprite> = [];
	static var sFocusRing:flash.display.Shape;

	public static function open(stage:Stage):Void {
		if (sLayer != null || stage == null) return;
		sStage = stage;
		sLayer = new Sprite();
		sLayer.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) e.stopPropagation());
		for (type in [flash.events.MouseEvent.MOUSE_DOWN, flash.events.MouseEvent.CLICK]) {
			sLayer.addEventListener(type, function(e:flash.events.MouseEvent) e.stopPropagation());
		}
		stage.addChild(sLayer);
		sFocus = 0;
		while (PadBindings.fixed(PadBindings.ACTIONS[sFocus])) sFocus++;
		GamepadInput.setPanel({move: move, press: press});
		stage.addEventListener(Event.ENTER_FRAME, keepOnTop);
		stage.addEventListener(Event.RESIZE, rebuild);
		rebuild(null);
	}

	static function close():Void {
		GamepadInput.setPanel(null);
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
		field.text = value.toUpperCase();
		return field;
	}

	static function rebuild(_):Void {
		if (sLayer == null) return;
		sLayer.removeChildren();
		sRows = [];
		sButtons = [];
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
		var title = text("CONTROLLER BINDINGS", size * 1.4, 0xFFD34A, true);
		title.filters = [new flash.filters.GlowFilter(0x2A1406, 1, 6, 6, 10, 1)];
		title.x = px + h * 0.06;
		title.y = py + h * 0.045;
		sLayer.addChild(title);
		var hint = text(sWaiting >= 0 ? "Press a controller button for " + PadBindings.NAMES[sWaiting] + " (tap to cancel)" : "Tap or pick an action (A), then press a controller button. B closes.",
			size * 0.8, 0xF6E7C1);
		hint.x = title.x;
		hint.y = title.y + title.height;
		sLayer.addChild(hint);
		// Two columns of rows
		var top = hint.y + hint.height + h * 0.02;
		var bottomBar = h * 0.14;
		var columns = 2;
		var perColumn = Math.ceil(PadBindings.ACTIONS.length / columns);
		// Rows end a little above the Reset/Close bar
		var rowH = Math.min(h * 0.11, (py + panelH - bottomBar - h * 0.045 - top) / perColumn);
		var colW = (panelW - h * 0.12 - h * 0.03) / columns;
		for (i in 0...PadBindings.ACTIONS.length) {
			var column = Std.int(i / perColumn);
			var row = new Sprite();
			row.mouseChildren = false;
			var rg = row.graphics;
			var rowInnerH = rowH * 0.86;
			// The painted pill (orange while waiting for a button), plain colour without the art
			if (TouchControls.UiArt.drawButton(row, i == sWaiting, colW, rowInnerH)) {
				rg.beginFill(0, 0.004);
				rg.drawRect(0, 0, colW, rowInnerH);
				rg.endFill();
			} else {
				rg.beginFill(i == sWaiting ? 0x8A5A1C : 0x5A3418, 1);
				rg.drawRoundRect(0, 0, colW, rowInnerH, rowH * 0.3, rowH * 0.3);
				rg.endFill();
			}
			var label = text(PadBindings.NAMES[i].toUpperCase(), size * 0.95, 0xFFF4DC, true);
			label.filters = [new flash.filters.GlowFilter(0x2A1406, 1, 4, 4, 8, 1)];
			label.x = rowInnerH * 0.45;
			label.y = (rowInnerH - label.height) / 2;
			row.addChild(label);
			var action = PadBindings.ACTIONS[i];
			var button = PadBindings.buttonFor(action);
			var art = TouchControls.padArt(button);
			var badgeH = rowH * 0.66;
			if (button == null) {
				// Moving is always the left stick's
				var stickArt = PadBindings.fixed(action) ? TouchControls.padArt("LS") : null;
				if (stickArt != null) {
					art = stickArt;
					button = "LS";
				}
			}
			if (art != null) {
				var picture = new Bitmap(art, flash.display.PixelSnapping.NEVER, true);
				// Sized by height, so round (A) and pill (RB, START) icons line up
				var scale = badgeH / art.height;
				picture.scaleX = picture.scaleY = scale;
				// Centred in the same slot on every row, so all icons line up
				var slot = badgeH * 1.7;
				picture.x = colW - rowInnerH * 0.35 - slot / 2 - art.width * scale / 2;
				picture.y = (rowInnerH - art.height * scale) / 2;
				row.addChild(picture);
			} else {
				var name = text(button == null ? "-" : button, size, 0xFFD34A, true);
				name.x = colW - name.width - rowInnerH * 0.45;
				name.y = (rowInnerH - name.height) / 2;
				row.addChild(name);
			}
			row.x = px + h * 0.06 + column * (colW + h * 0.03);
			row.y = top + (i % perColumn) * rowH;
			var index = i;
			if (PadBindings.fixed(action)) {
				// Left stick only: shown, a bit dimmer, not selectable
				row.alpha = 0.72;
			} else {
				row.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
					e.stopPropagation();
					waitFor(index);
				});
			}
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
			sButtons.push(button);
		}
		sFocusRing = new flash.display.Shape();
		sLayer.addChild(sFocusRing);
		drawFocus();
	}

	// ---- Controller ----

	static function perColumn():Int {
		return Math.ceil(PadBindings.ACTIONS.length / 2);
	}

	/** D-pad or stick: up/down within a column (into the buttons under it), left/right across. **/
	static function move(dx:Int, dy:Int):Void {
		var count = PadBindings.ACTIONS.length;
		var rows = perColumn();
		var reset = count;
		var closeId = count + 1;
		if (sFocus >= count) {
			if (dx != 0) sFocus = sFocus == reset ? closeId : reset;
			else if (dy < 0) sFocus = sFocus == reset ? rows - 1 : count - 1;
		} else {
			var column = Std.int(sFocus / rows);
			var row = sFocus % rows;
			if (dx != 0) {
				var next = (1 - column) * rows + row;
				sFocus = Std.int(Math.min(next, count - 1));
			} else if (dy > 0) {
				if (row + 1 < rows && sFocus + 1 < count) sFocus++;
				else sFocus = column == 0 ? reset : closeId;
			} else if (dy < 0 && row > 0) {
				sFocus--;
			}
		}
		// The move rows cannot be picked: stay on the first one that can
		while (sFocus < count && PadBindings.fixed(PadBindings.ACTIONS[sFocus])) sFocus++;
		drawFocus();
	}

	/** A picks (then the next button pressed is bound), B closes. **/
	static function press(name:String):Void {
		var count = PadBindings.ACTIONS.length;
		switch (name) {
			case "A":
				if (sFocus < count) waitFor(sFocus);
				else if (sFocus == count) {
					PadBindings.reset();
					rebuild(null);
				} else close();
			case "B": close();
			default:
		}
	}

	static function drawFocus():Void {
		if (sFocusRing == null || sLayer == null) return;
		var g = sFocusRing.graphics;
		g.clear();
		var count = PadBindings.ACTIONS.length;
		// The buttons were made Close first, then Reset
		var target:flash.display.DisplayObject = sFocus < count ? sRows[sFocus] : sButtons[sFocus == count ? 1 : 0];
		if (target == null) return;
		// The focused row a little brighter, the others as painted
		for (i in 0...sRows.length) sRows[i].transform.colorTransform = new flash.geom.ColorTransform(1, 1, 1, 1, i == sFocus ? 28 : 0, i == sFocus ? 20 : 0, i == sFocus ? 6 : 0);
		for (i in 0...sButtons.length) {
			var focused = sFocus >= count && sButtons[i] == target;
			sButtons[i].transform.colorTransform = new flash.geom.ColorTransform(1, 1, 1, 1, focused ? 28 : 0, focused ? 20 : 0, focused ? 6 : 0);
		}
		var box = target.getBounds(sLayer);
		// A thick gold border following the pill, with a soft glow around it
		var t = Math.max(4, sStage.stageHeight * 0.009);
		var pad = t * 0.6;
		var round = box.height + pad * 2;
		g.lineStyle(t, 0xFFD34A, 1);
		g.drawRoundRect(box.x - pad, box.y - pad, box.width + pad * 2, box.height + pad * 2, round, round);
		g.lineStyle(Math.max(1, t * 0.35), 0xFFF6C8, 1);
		g.drawRoundRect(box.x - pad, box.y - pad, box.width + pad * 2, box.height + pad * 2, round, round);
		if (sFocusRing.filters == null || sFocusRing.filters.length == 0)
			sFocusRing.filters = [new flash.filters.GlowFilter(0xFFB020, 0.9, t * 3, t * 3, 2.5, 2)];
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
