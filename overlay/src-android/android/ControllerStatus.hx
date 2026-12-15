package android;

#if android
import flash.display.Graphics;
import flash.display.Sprite;
import flash.display.Stage;
import flash.events.Event;
import flash.events.MouseEvent;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;

/**
	A small controller icon under the FPS readout: grey = no controller, orange = connecting
	(Android has one but the game is not reading it yet, or a reconnect is running),
	green = connected. Tapping it reconnects; with more than one controller it lists them to
	choose from.
**/
class ControllerStatus {
	static inline final GREY = 0x9AA0A6;
	static inline final ORANGE = 0xFFB300;
	static inline final GREEN = 0x34C759;
	static inline final RECONNECT_SECONDS = 2.0;

	static var sStage:Stage;
	static var sIcon:Sprite;
	static var sList:Sprite;
	static var sColor:Int = -1;
	static var sCheckedAt:Float = 0;
	static var sReconnectUntil:Float = 0;
	static var sScale:Float = 1;

	public static function start(stage:Stage, layer:Sprite, y:Float):Void {
		if (sIcon != null) return;
		sStage = stage;
		sScale = Math.max(0.6, stage.stageHeight / 1080 * 0.72);
		sIcon = new Sprite();
		sIcon.y = y;
		sIcon.buttonMode = true;
		// Taps on the icon must not reach the game (tap-to-move)
		sIcon.addEventListener(MouseEvent.MOUSE_DOWN, function(e:MouseEvent) e.stopPropagation());
		sIcon.addEventListener(MouseEvent.CLICK, onIconClick);
		layer.addChild(sIcon);
		sList = new Sprite();
		sList.visible = false;
		sList.addEventListener(MouseEvent.MOUSE_DOWN, function(e:MouseEvent) e.stopPropagation());
		layer.addChild(sList);
		stage.addEventListener(MouseEvent.MOUSE_DOWN, function(_) closeList());
		stage.addEventListener(Event.ENTER_FRAME, onFrame);
		update();
	}

	/** The chip's width; the status row (FpsCounter) lines the chips up from it. */
	public static function width():Float
		return 40 * sScale;

	public static function placeAt(x:Float, y:Float):Void {
		if (sIcon == null) return;
		sIcon.x = x + 5 * sScale;
		sIcon.y = y + 3 * sScale;
	}

	static function onFrame(_):Void {
		var now = haxe.Timer.stamp();
		sIcon.alpha = sColor == ORANGE ? 0.55 + 0.45 * Math.abs(Math.sin(now * 3)) : 1;
		if (now - sCheckedAt >= 0.5) {
			sCheckedAt = now;
			update();
		}
	}

	static function update():Void {
		var connected = GamepadInput.active().length > 0;
		var known = GamepadInput.controllers().length > 0;
		TouchControls.setPadHints(connected);
		var color = connected ? GREEN : (known || haxe.Timer.stamp() < sReconnectUntil ? ORANGE : GREY);
		if (color != sColor) {
			sColor = color;
			drawIcon(sIcon.graphics, color, sScale);
		}
	}

	/** Gamepad outline (24x24 view box) as SVG path data; the d-pad is a hole (even-odd). **/
	static inline final GAMEPAD_PATH = "M7 6H17C19.8 6 21.6 7.9 22.3 10.6L23.4 15.4C24 18.2 22.6 20 20.6 20C19.3 20 18.4 19.3 17.6 18.3L16.2 16.5H7.8L6.4 18.3C5.6 19.3 4.7 20 3.4 20C1.4 20 0 18.2 0.6 15.4L1.7 10.6C2.4 7.9 4.2 6 7 6Z"
		+ "M5.4 10.4H6.9V8.9H8.5V10.4H10V12H8.5V13.5H6.9V12H5.4Z";

	/** The gamepad icon on a dark rounded chip; buttons are holes too. **/
	static function drawIcon(g:Graphics, color:Int, s:Float):Void {
		g.clear();
		var size = 30 * s;
		var k = size / 24;
		g.beginFill(0x000000, 0.5);
		g.drawRoundRect(-5 * s, -3 * s, size + 10 * s, size * 0.75 + 6 * s, 10 * s, 10 * s);
		g.endFill();
		var path = SvgPath.parse(GAMEPAD_PATH, k, 0, -4 * k);
		g.beginFill(color, 1);
		g.drawPath(path.commands, path.data, flash.display.GraphicsPathWinding.EVEN_ODD);
		g.drawCircle(16.4 * k, 12.3 * k, 1.05 * k);
		g.drawCircle(18.6 * k, 10.1 * k, 1.05 * k);
		g.endFill();
	}

	static function onIconClick(e:MouseEvent):Void {
		e.stopPropagation();
		if (sList.visible) {
			closeList();
			return;
		}
		var names = GamepadInput.available();
		if (names.length > 1) openList(names) else reconnect(null);
	}

	static function reconnect(name:String):Void {
		GamepadInput.select(name);
		sReconnectUntil = haxe.Timer.stamp() + RECONNECT_SECONDS;
		sColor = -1;
		drawIcon(sIcon.graphics, ORANGE, sScale);
		GamepadInput.reconnect();
	}

	static function openList(names:Array<String>):Void {
		while (sList.numChildren > 0) sList.removeChildAt(0);
		var rowHeight = 34 * sScale;
		var width = 0.0;
		var rows:Array<Sprite> = [];
		var choices:Array<String> = [null].concat(names);
		for (i in 0...choices.length) {
			var name = choices[i];
			var label = name == null ? "Any controller" : name;
			var chosen = GamepadInput.selected == name;
			var row = new Sprite();
			var text = new TextField();
			text.selectable = false;
			text.mouseEnabled = false;
			text.autoSize = TextFieldAutoSize.LEFT;
			text.defaultTextFormat = new TextFormat("_sans", Std.int(16 * sScale), chosen ? GREEN : 0xFFFFFF, chosen);
			text.text = (chosen ? "> " : "   ") + label;
			text.x = 8 * sScale;
			text.y = (rowHeight - text.height) / 2;
			row.addChild(text);
			row.y = i * rowHeight;
			row.addEventListener(MouseEvent.CLICK, function(e:MouseEvent) {
				e.stopPropagation();
				closeList();
				reconnect(name);
			});
			width = Math.max(width, text.width + 24 * sScale);
			rows.push(row);
			sList.addChild(row);
		}
		for (row in rows) {
			var g = row.graphics;
			g.beginFill(0x15110D, 0.92);
			g.drawRect(0, 0, width, rowHeight - 1);
			g.endFill();
		}
		var g = sList.graphics;
		g.clear();
		g.lineStyle(Math.max(1, 1.5 * sScale), 0xB89A62, 1);
		g.drawRect(0, 0, width, rows.length * rowHeight);
		// The row sits in the bottom-right corner: the list opens upwards, right-aligned.
		sList.x = Math.min(sIcon.x, sStage.stageWidth - (sList.parent != null ? sList.parent.x : 0) - sList.width - 4);
		sList.y = sIcon.y - 6 * sScale - sList.height;
		sList.visible = true;
	}

	static function closeList():Void {
		if (sList != null) sList.visible = false;
	}
}
#end
