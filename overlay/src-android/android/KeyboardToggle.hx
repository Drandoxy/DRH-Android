package android;

#if android
import flash.display.Graphics;
import flash.display.Sprite;
import flash.display.Stage;
import flash.events.MouseEvent;

/**
	A keyboard icon under the controller icon: tapping it shows or hides the phone's keyboard.
	Mods (and the game) are made for a PC and bind actions to keys (a minimap toggle on M, a
	restart on R, ...); the phone's keyboard sends each letter as a real key press (SDL turns
	typed characters into key down/up), so those actions work on the phone unchanged.
	Gold while the keyboard is open.
**/
class KeyboardToggle {
	static inline final IDLE = 0xD8C9A3;
	static inline final OPEN = 0xF2B64A;

	static var sIcon:Sprite;
	static var sScale:Float = 1;
	static var sOpen = false;

	public static function start(stage:Stage, layer:Sprite, y:Float):Void {
		if (sIcon != null) return;
		sScale = Math.max(0.6, stage.stageHeight / 1080 * 0.72);
		sIcon = new Sprite();
		sIcon.y = y;
		sIcon.buttonMode = true;
		// Taps on the icon must not reach the game (tap-to-move).
		sIcon.addEventListener(MouseEvent.MOUSE_DOWN, function(e:MouseEvent) e.stopPropagation());
		sIcon.addEventListener(MouseEvent.CLICK, function(e:MouseEvent) {
			e.stopPropagation();
			set(!sOpen);
		});
		layer.addChild(sIcon);
		draw(sIcon.graphics, IDLE, sScale);
		// Closed from Android (Back, or the keyboard's own hide key): the icon follows.
		var window = lime.app.Application.current.window;
		window.onFocusOut.add(function() if (sOpen) set(false));
	}

	public static function width():Float
		return 40 * sScale;

	public static function placeAt(x:Float, y:Float):Void {
		if (sIcon == null) return;
		sIcon.x = x + 5 * sScale;
		sIcon.y = y + 3 * sScale + 4.5 * sScale; // its chip is shorter than the gamepad's: same centre line
	}

	static function set(open:Bool):Void {
		sOpen = open;
		try {
			lime.app.Application.current.window.textInputEnabled = open;
		} catch (e:Dynamic) {
			sOpen = false;
		}
		draw(sIcon.graphics, sOpen ? OPEN : IDLE, sScale);
	}

	/** A keyboard: an outlined body with three rows of keys and a space bar, on a dark chip. **/
	static function draw(g:Graphics, color:Int, s:Float):Void {
		g.clear();
		var w = 30 * s;
		var h = 20 * s;
		g.beginFill(0x000000, 0.5);
		g.drawRoundRect(-5 * s, -3 * s, w + 10 * s, h + 6 * s, 10 * s, 10 * s);
		g.endFill();
		g.lineStyle(1.6 * s, color, 1);
		g.drawRoundRect(0, 0, w, h, 5 * s, 5 * s);
		g.lineStyle();
		g.beginFill(color, 1);
		var key = 2.6 * s;
		for (row in 0...2)
			for (col in 0...6)
				g.drawRect(3.4 * s + col * 4.1 * s, 3.4 * s + row * 4.4 * s, key, key);
		g.drawRect(8 * s, 13.2 * s, 14 * s, key);
		g.endFill();
	}
}
#end
