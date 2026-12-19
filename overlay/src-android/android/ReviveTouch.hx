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
			press(prompt);
		});
		// SDL also turns the first finger into a mouse: keep that press from moving the hero
		for (type in [MouseEvent.MOUSE_DOWN, MouseEvent.CLICK]) {
			prompt.addEventListener(type, function(e:MouseEvent) e.stopPropagation());
		}
		refresh(prompt);
		if (sPrompts.indexOf(prompt) < 0) sPrompts.push(prompt);
		ensureButton();
	}

	// The Revive touch button: shown, next to the weapon buttons, exactly while a revive prompt (the Space key
	// sign under a downed ally) is shown; pressing it revives as tapping the prompt does.
	static var sPrompts:Array<MovieClip> = [];
	static var sButton:flash.display.Sprite;
	static var sButtonSize = -1.;

	/** The Revive button (made if needed), for the touch layout editor. **/
	public static function editButton():flash.display.DisplayObject {
		ensureButton();
		place();
		return sButton;
	}

	/** Puts the button where TouchControls.reviveSpot says, at its size. **/
	public static function place():Void {
		if (sButton == null)
			return;
		var spot = TouchControls.reviveSpot();
		if (spot == null)
			return;
		sButton.x = spot[0];
		sButton.y = spot[1];
		if (spot[2] != sButtonSize)
			draw(spot[2]);
	}

	static function ensureButton():Void {
		if (sButton != null) return;
		sButton = new flash.display.Sprite();
		sButton.visible = false;
		var label = new TextField();
		label.name = "label";
		label.selectable = false;
		label.mouseEnabled = false;
		label.defaultTextFormat = new flash.text.TextFormat("_sans", 20, 0xF2C14E, true, null, null, null, null, flash.text.TextFormatAlign.CENTER);
		label.text = "REVIVE";
		sButton.addChild(label);
		sButton.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
			e.stopPropagation();
			if (TouchControls.editing) {
				TouchControls.editTouch(TouchControls.REVIVE, e);
				return;
			}
			var prompt = shownPrompt();
			if (prompt != null) press(prompt);
		});
		for (type in [MouseEvent.MOUSE_DOWN, MouseEvent.CLICK]) {
			sButton.addEventListener(type, function(e:MouseEvent) e.stopPropagation());
		}
		sButton.addEventListener(flash.events.Event.ENTER_FRAME, update);
		if (!TouchControls.addExtra(sButton)) sButton = null;
	}

	/** Presses the Revive button as a touch would; false when it is not shown (no revive prompt). For tests. **/
	public static function pressButton():Bool {
		var prompt = shownPrompt();
		if (sButton == null || !sButton.visible || prompt == null) return false;
		press(prompt);
		return true;
	}

	static function shownPrompt():MovieClip {
		var i = sPrompts.length;
		while (i-- > 0) {
			var prompt = sPrompts[i];
			if (prompt.stage == null && prompt.parent == null) {
				sPrompts.splice(i, 1);
				continue;
			}
			if (prompt.stage != null && prompt.visible) return prompt;
		}
		return null;
	}

	static function update(_:flash.events.Event):Void {
		// Shown by a downed ally, and always in the touch layout editor
		var show = shownPrompt() != null || TouchControls.editing;
		if (sButton.visible != show) sButton.visible = show;
		if (!show) return;
		place();
		showFrame(held != null);
	}

	static var sFrame:Bitmap;
	static var sFramePressed = false;

	/** The weapon buttons' painted frame with "REVIVE" in the game's font (the pressed frame while held). **/
	static function draw(r:Float):Void {
		sButtonSize = r;
		var g = sButton.graphics;
		g.clear();
		// Invisible, for touches: the frame picture alone does not take them
		g.beginFill(0, 0.004);
		g.drawCircle(0, 0, r);
		g.endFill();
		if (sFrame == null) {
			sFrame = new Bitmap(null, flash.display.PixelSnapping.NEVER, true);
			sButton.addChildAt(sFrame, 0);
		}
		sFramePressed = !sFramePressed;
		showFrame(held != null);
		var label:TextField = cast sButton.getChildByName("label");
		GameFont.style(label, true, Math.max(10, r * 0.34), 0xF6E7C1);
		var format = label.defaultTextFormat;
		format.align = flash.text.TextFormatAlign.CENTER;
		label.defaultTextFormat = format;
		label.text = "REVIVE";
		label.width = r * 2;
		label.height = label.textHeight + 6;
		label.x = -r;
		label.y = -label.height / 2;
	}

	static function showFrame(pressed:Bool):Void {
		if (sFrame == null || (sFramePressed == pressed && sFrame.bitmapData != null)) return;
		sFramePressed = pressed;
		var art = android.TouchControls.UiArt.get(pressed ? "frame_pressed" : "frame");
		if (art == null) art = android.TouchControls.UiArt.get("frame");
		if (art == null) {
			// No art: a plain dark disc with a bronze rim
			var g = sButton.graphics;
			g.lineStyle(Math.max(2, sButtonSize * 0.08), 0xB89A62);
			g.beginFill(0x1A1512, 0.85);
			g.drawCircle(0, 0, sButtonSize);
			g.endFill();
			return;
		}
		sFrame.bitmapData = art;
		sFrame.smoothing = true;
		var scale = sButtonSize * 1.12 * 2 / art.width;
		sFrame.scaleX = sFrame.scaleY = scale;
		sFrame.x = sFrame.y = -art.width * scale / 2;
	}

	/** Longest a tap keeps reviving: a full revive takes less. **/
	static inline final HOLD_SECONDS = 8.;

	static var held:MovieClip;
	static var heldUntil = 0.;

	/**
		A tap revives the whole way, as holding the revive key does: the game stops reviving on the first
		frame the key is up, so the key stays held until the prompt goes (the ally is up, or the hero walked
		away) or HOLD_SECONDS pass. It used to be let go after 150 ms, which stopped a revive about a quarter in.
	**/
	static function press(prompt:MovieClip):Void {
		TouchControls.hold("revive_ally", "touch:revive");
		heldUntil = haxe.Timer.stamp() + HOLD_SECONDS;
		if (held != prompt) {
			release();
			held = prompt;
			prompt.addEventListener(flash.events.Event.ENTER_FRAME, watch);
		}
	}

	static function watch(_:flash.events.Event):Void {
		if (held == null || held.stage == null || !held.visible || haxe.Timer.stamp() >= heldUntil)
			release();
	}

	static function release():Void {
		if (held == null)
			return;
		held.removeEventListener(flash.events.Event.ENTER_FRAME, watch);
		held = null;
		TouchControls.letGo("revive_ally", "touch:revive");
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
