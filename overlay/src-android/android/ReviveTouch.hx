package android;

#if android
import flash.display.Bitmap;
import flash.display.MovieClip;
import flash.events.MouseEvent;
import flash.events.TouchEvent;
import flash.text.TextField;

/**
	The revive prompt shown by a dead ally (ActorReviveState), on Android: tapping it revives
	(as the revive key or controller button would), and with a controller connected it shows
	that controller's bound revive button with the same badge art as the touch buttons.
**/
class ReviveTouch {
	public static function attach(prompt:MovieClip):Void {
		if (prompt == null) return;
		prompt.mouseEnabled = true;
		prompt.mouseChildren = false;
		var parent = prompt.parent;
		while (parent != null) {
			// The world layers may not take taps: let them reach the prompt
			parent.mouseChildren = true;
			parent = parent.parent;
		}
		prompt.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
			e.stopPropagation();
			press();
		});
		// SDL also turns the first finger into a mouse: keep that press from moving the hero
		for (type in [MouseEvent.MOUSE_DOWN, MouseEvent.CLICK]) {
			prompt.addEventListener(type, function(e:MouseEvent) e.stopPropagation());
		}
		refresh(prompt);
	}

	static function press():Void {
		TouchControls.hold("revive_ally", "touch:revive");
		haxe.Timer.delay(function() TouchControls.letGo("revive_ally", "touch:revive"), 150);
	}

	/** "TAP TO REVIVE", or the controller's bound revive button badge with "REVIVE". **/
	public static function refresh(prompt:MovieClip):Void {
		if (prompt == null) return;
		var label:TextField = try cast(Reflect.field(prompt, "label"), TextField) catch (e:Dynamic) null;
		var old = prompt.getChildByName("padBadge");
		if (old != null) prompt.removeChild(old);
		var button = TouchControls.padConnected ? PadBindings.buttonFor("revive_ally") : null;
		var art = TouchControls.padArt(button);
		if (label != null) label.text = art != null ? "REVIVE" : "TAP TO REVIVE";
		if (art != null && label != null) {
			var badge = new Bitmap(art, flash.display.PixelSnapping.NEVER, true);
			badge.name = "padBadge";
			var size = label.height * 1.3;
			var pill = button.length == 2 && button.charAt(0) != "D";
			var scale = size * (pill ? 1.3 : 1) / art.width;
			badge.scaleX = badge.scaleY = scale;
			badge.x = label.x + (label.width - label.textWidth) / 2 - art.width * scale - size * 0.15;
			badge.y = label.y + (label.height - art.height * scale) / 2;
			prompt.addChild(badge);
		}
	}
}
#end
