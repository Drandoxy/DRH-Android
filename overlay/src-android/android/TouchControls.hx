package android;

#if android
import flash.display.DisplayObject;
import flash.display.GradientType;
import flash.display.Graphics;
import flash.display.Shape;
import flash.display.Sprite;
import flash.display.Stage;
import flash.events.Event;
import flash.events.MouseEvent;
import flash.events.TouchEvent;
import flash.geom.Matrix;
import flash.geom.Vector3D;
import flash.text.TextField;
import flash.text.TextFieldAutoSize;
import flash.text.TextFormat;
import flash.ui.Multitouch;
import flash.ui.MultitouchInputMode;

/**
	Mobile controls: a movement stick on the left and a cluster of round buttons on the right
	(main weapon, two more weapons around it, Dungeon Buster with its charge, two potions).
	Weapon and potion buttons show the item's icon in a circle, its cooldown and the potion
	count; the HUD's PC weapon bar and Buster bar are hidden on Android (StarlingHud).

	The buttons feed steamInput.SteamInputManager's actions like a controller. Taps elsewhere
	stay mouse clicks (tap-to-move, tap-to-attack, menus); presses on the controls do not reach
	the game's stage mouse listeners.
**/
class TouchControls {
	// Slot ids: 0-2 weapons (J, K, L), 3-4 potions, 5 Dungeon Buster
	static final ACTIONS = [
		"attack_weapon_1",
		"attack_weapon_2",
		"attack_weapon_3",
		"use_consumable_one",
		"use_consumable_two",
		"use_dungeon_buster"
	];
	public static inline final BUSTER = 5;

	// Palette: smoked glass, dark bronze rim, gold accents (the HUD's frame colours)
	static inline final GLASS_IN = 0x2B2622;
	static inline final GLASS_OUT = 0x0B0908;
	static inline final RIM_LIGHT = 0xB89A62;
	static inline final RIM_DARK = 0x3A2E20;
	static inline final GOLD = 0xF2C14E;

	static var sStage:Stage;
	static var sRoot:Sprite;
	static var sStick:Sprite;
	static var sKnob:Sprite;
	static var sButtons:Array<Button> = [];
	static var sStickTouch:Int = -1;
	static var sStickRadius:Float = 1;
	static var sStickVector = new Vector3D();
	static var sTouchActions = new Map<Int, Int>();
	// Who holds each action: touches ("touch:<id>") and gamepad buttons ("pad:<id>:<button>")
	static var sHolders = new Map<String, Map<String, Bool>>();
	static var sHeld = new Map<String, Bool>();
	// Presses and releases since the game's last logic tick; they stay set until that tick has
	// read them (flush, from Facade.flushInputs), like the game's keyboard state. Logic ticks
	// run slower than frames, so clearing them per frame lost quick taps and releases.
	static var sPendingPressed = new Map<String, Bool>();
	static var sPendingReleased = new Map<String, Bool>();
	static var sLayoutWidth:Int = 0;
	static var sLayoutHeight:Int = 0;
	static var sHidden:Bool = false;
	// Icons and states can arrive before the controls exist (the HUD loads first)
	static var sIcons:Array<flash.display.BitmapData> = [null, null, null, null, null, null];
	static var sIconKeys:Array<String> = [null, null, null, null, null, null];
	static var sCounts:Array<Int> = [-1, -1, -1, -1, -1, -1];
	static var sDisabled:Array<Bool> = [false, false, false, false, false, false];
	static var sBusterCharge:Float = 0;
	static var sBusterReady:Bool = false;

	public static var active(default, null):Bool = false;

	public static function setActive(stage:Stage, on:Bool):Void {
		if (on && sRoot == null && stage != null) create(stage);
		if (sRoot == null) return;
		active = on;
		sRoot.visible = on && !sHidden;
		if (!on) clear();
	}

	/** Hides the controls while a menu is open or the hero cannot take input. **/
	public static function setHidden(hidden:Bool):Void {
		if (hidden == sHidden || sRoot == null) return;
		sHidden = hidden;
		sRoot.visible = active && !hidden;
		if (hidden) clear();
	}

	public static function pressed(action:String):Bool {
		return active && !sHidden && sPendingPressed.exists(action);
	}

	public static function released(action:String):Bool {
		return active && sPendingReleased.exists(action);
	}

	/** Called after each game logic tick has read the input. **/
	public static function flush():Void {
		sPendingPressed.clear();
		sPendingReleased.clear();
	}

	public static function held(action:String):Bool {
		return active && !sHidden && sHeld.exists(action);
	}

	/** The movement input, y up (as a controller's analog action), or null when centred:
		the touch stick, else a gamepad's left stick or d-pad. **/
	public static function stick():Vector3D {
		if (!active || sHidden) return null;
		if (sStickVector.lengthSquared > 0) return new Vector3D(sStickVector.x, -sStickVector.y, 0);
		return GamepadInput.movement();
	}

	/** An input source starts holding an action (a touch, a gamepad button). **/
	public static function hold(action:String, holder:String):Void {
		if (action == null) return;
		var holders = sHolders.get(action);
		if (holders == null) sHolders.set(action, holders = new Map());
		if (holders.exists(holder)) return;
		InputDebug.log("hold " + action + " by " + holder);
		holders.set(holder, true);
		if (!sHeld.exists(action)) {
			sHeld.set(action, true);
			sPendingPressed.set(action, true);
		}
	}

	/** An input source lets go of an action; it is released when no source holds it. **/
	public static function letGo(action:String, holder:String):Void {
		if (action == null) return;
		var holders = sHolders.get(action);
		InputDebug.log("letGo " + action + " by " + holder);
		if (holders == null || !holders.remove(holder)) return;
		if (holders.keys().hasNext()) return;
		if (sHeld.remove(action)) sPendingReleased.set(action, true);
	}

	// ---- What the HUD tells the buttons (StarlingHud / StarlingHudSlot on Android) ----

	/**
		The HUD starts loading an icon (swf + symbol name): show it at once if it was drawn
		before, from memory or from the PNG kept in app storage, so the buttons do not wait
		for the weapon's SWF to load.
	**/
	public static function requestIcon(slot:Int, swf:String, name:String):Void {
		if (slot < 0 || slot >= sIcons.length) return;
		var key = swf + "|" + name;
		sIconKeys[slot] = key;
		var bitmap = IconCache.get(key);
		if (bitmap != null) showIcon(slot, bitmap);
	}

	/** The icon's SWF symbol is loaded: draw it (unless the cache already had it), or null to empty the slot. **/
	public static function setIcon(slot:Int, symbol:Dynamic):Void {
		if (slot < 0 || slot >= sIcons.length) return;
		if (symbol == null) {
			sIconKeys[slot] = null;
			sDisabled[slot] = false;
			sCounts[slot] = -1;
			showIcon(slot, null);
			return;
		}
		var key = sIconKeys[slot];
		if (key != null && sIcons[slot] != null && sIcons[slot] == IconCache.get(key)) return;
		var bitmap = IconCache.draw(key, symbol);
		if (bitmap != null) showIcon(slot, bitmap);
	}

	static function showIcon(slot:Int, bitmap:flash.display.BitmapData):Void {
		sIcons[slot] = bitmap;
		if (slot != 3 && slot != 4) sCounts[slot] = -1;
		if (sButtons.length > slot) sButtons[slot].setIcon(bitmap);
		refresh(slot);
	}

	public static function setCount(slot:Int, count:Int):Void {
		if (slot < 0 || slot >= sCounts.length) return;
		sCounts[slot] = count;
		refresh(slot);
	}

	public static function setDisabled(slot:Int, disabled:Bool):Void {
		if (slot < 0 || slot >= sDisabled.length) return;
		sDisabled[slot] = disabled;
		refresh(slot);
	}

	public static function startCooldown(slot:Int, seconds:Float, elapsed:Float):Void {
		if (slot >= 0 && slot < sButtons.length) sButtons[slot].startCooldown(seconds, elapsed);
	}

	public static function stopCooldown(slot:Int):Void {
		if (slot >= 0 && slot < sButtons.length) sButtons[slot].stopCooldown();
	}

	/** Shows each button's controller button (A, X, Y, RB...) while a controller is connected. **/
	public static function setPadHints(on:Bool):Void {
		if (on == sPadHints) return;
		sPadHints = on;
		for (button in sButtons) button.setHint(on ? GamepadInput.HINTS[button.slot] : null);
	}

	static var sPadHints:Bool = false;

	public static function setBuster(charge:Float, ready:Bool):Void {
		sBusterCharge = Math.max(0, Math.min(1, charge));
		sBusterReady = ready;
		refresh(BUSTER);
	}

	/** True for HUD parts the touch controls replace, which stay hidden on Android. **/
	public static function replacesHudPath(path:String):Bool {
		if (path == null) return false;
		for (prefix in ["UI_weapons", "consumables_0", "UI_buster"]) {
			if (StringTools.startsWith(path, prefix)) return true;
		}
		return false;
	}

	static function refresh(slot:Int):Void {
		if (slot >= sButtons.length) return;
		var button = sButtons[slot];
		if (slot == BUSTER) {
			button.setCharge(sBusterCharge, sBusterReady);
		} else {
			button.setCount(sCounts[slot]);
			button.setDisabled(sDisabled[slot]);
		}
	}

	// ---- Building and layout ----

	static function create(stage:Stage):Void {
		sStage = stage;
		Multitouch.inputMode = MultitouchInputMode.TOUCH_POINT;
		sRoot = new Sprite();
		// Swallow the mouse presses a touch on the controls also makes (SDL turns the first finger
		// into a mouse), so they do not reach the stage listeners that move the hero or pick
		// targets. MOUSE_UP passes: a press that began on the world must still end there.
		for (type in [MouseEvent.MOUSE_DOWN, MouseEvent.CLICK]) {
			sRoot.addEventListener(type, function(e:MouseEvent) e.stopPropagation());
		}
		sStick = new Sprite();
		sKnob = new Sprite();
		sKnob.mouseEnabled = false;
		sStick.addChild(sKnob);
		sStick.addEventListener(TouchEvent.TOUCH_BEGIN, onStickBegin);
		sRoot.addChild(sStick);
		for (slot in 0...ACTIONS.length) {
			var button = new Button(slot);
			button.addEventListener(TouchEvent.TOUCH_BEGIN, onButtonBegin);
			sButtons.push(button);
			sRoot.addChild(button);
			button.setIcon(sIcons[slot]);
			button.setHint(sPadHints ? GamepadInput.HINTS[slot] : null);
			refresh(slot);
		}
		stage.addEventListener(TouchEvent.TOUCH_MOVE, onTouchMove);
		stage.addEventListener(TouchEvent.TOUCH_END, onTouchEnd);
		stage.addEventListener(Event.ENTER_FRAME, onFrame, false, 1000);
		// The app went to the background: lifted fingers send no TOUCH_END, so let go of everything.
		stage.addEventListener(Event.DEACTIVATE, function(_) clear());
		stage.addChild(sRoot);
		layout();
	}

	static function layout():Void {
		var w = sStage.stageWidth;
		var h = sStage.stageHeight;
		if (w == sLayoutWidth && h == sLayoutHeight) return;
		sLayoutWidth = w;
		sLayoutHeight = h;
		var u = h / 10;

		// Stick, bottom left
		sStickRadius = u * 1.55;
		drawStick(sStick.graphics, sStickRadius);
		sStick.x = u * 2.3;
		sStick.y = h - u * 2.3;
		drawKnob(sKnob.graphics, u * 0.62);
		sKnob.x = sKnob.y = 0;

		// Right cluster: the main weapon in the corner, the rest on an arc around it
		var cx = w - u * 2.1;
		var cy = h - u * 2.0;
		place(0, cx, cy, u * 1.2);
		// Controller: J = A (main), K = X (left), L = B (up-left), Buster = RB (above)
		placeOnArc(1, cx, cy, u * 2.25, 180, u * 0.78); // K, left
		placeOnArc(2, cx, cy, u * 2.25, 133, u * 0.78); // L, up-left
		placeOnArc(BUSTER, cx, cy, u * 2.3, 88, u * 0.78); // Buster, above
		placeOnArc(3, cx, cy, u * 3.75, 150, u * 0.6); // potion 1
		placeOnArc(4, cx, cy, u * 3.75, 185, u * 0.6); // potion 2
	}

	static function place(slot:Int, x:Float, y:Float, radius:Float):Void {
		var button = sButtons[slot];
		button.x = x;
		button.y = y;
		button.build(radius);
		refresh(slot);
	}

	static function placeOnArc(slot:Int, cx:Float, cy:Float, distance:Float, degrees:Float, radius:Float):Void {
		var a = degrees * Math.PI / 180;
		place(slot, cx + Math.cos(a) * distance, cy - Math.sin(a) * distance, radius);
	}

	static function drawStick(g:Graphics, r:Float):Void {
		g.clear();
		var m = new Matrix();
		// Metal rim
		m.createGradientBox(r * 2, r * 2, Math.PI / 2, -r, -r);
		g.beginGradientFill(GradientType.LINEAR, [RIM_LIGHT, RIM_DARK, RIM_LIGHT], [0.9, 0.9, 0.9], [0, 128, 255], m);
		g.drawCircle(0, 0, r);
		g.drawCircle(0, 0, r * 0.9);
		g.endFill();
		// Smoked glass
		m.createGradientBox(r * 1.8, r * 1.8, 0, -r * 0.9, -r * 0.9);
		g.beginGradientFill(GradientType.RADIAL, [GLASS_IN, GLASS_OUT], [0.45, 0.6], [0, 255], m);
		g.drawCircle(0, 0, r * 0.9);
		g.endFill();
		// Inner guide ring and direction marks
		g.lineStyle(Math.max(1, r * 0.02), GOLD, 0.35);
		g.drawCircle(0, 0, r * 0.55);
		g.lineStyle();
		for (i in 0...4) {
			var a = i * Math.PI / 2;
			var tip = r * 0.84;
			var base = r * 0.72;
			var side = r * 0.08;
			var dx = Math.cos(a);
			var dy = Math.sin(a);
			g.beginFill(GOLD, 0.75);
			g.moveTo(dx * tip, dy * tip);
			g.lineTo(dx * base - dy * side, dy * base + dx * side);
			g.lineTo(dx * base + dy * side, dy * base - dx * side);
			g.lineTo(dx * tip, dy * tip);
			g.endFill();
		}
	}

	static function drawKnob(g:Graphics, r:Float):Void {
		g.clear();
		var m = new Matrix();
		m.createGradientBox(r * 2, r * 2, Math.PI / 2, -r, -r);
		g.beginGradientFill(GradientType.LINEAR, [0xD9C08A, RIM_DARK], [0.95, 0.95], [0, 255], m);
		g.drawCircle(0, 0, r);
		g.endFill();
		m.createGradientBox(r * 1.6, r * 1.6, 0, -r * 0.8, -r * 0.8);
		g.beginGradientFill(GradientType.RADIAL, [0x4A3F33, 0x15110D], [1, 1], [0, 255], m);
		g.drawCircle(0, 0, r * 0.8);
		g.endFill();
		g.lineStyle(Math.max(1, r * 0.08), GOLD, 0.9);
		g.drawCircle(0, 0, r * 0.32);
	}

	// ---- Input ----

	static function onFrame(_):Void {
		var parent = sRoot.parent;
		if (parent != null) {
			// Stay above what the game added since, under the FPS readout
			var top = parent.numChildren - 1;
			if (FpsCounter.layer != null && FpsCounter.layer.parent == parent) top--;
			if (parent.getChildIndex(sRoot) != top) parent.setChildIndex(sRoot, top);
		}
		layout();
		for (button in sButtons) button.tick();
		// Gamepad buttons light their touch button while held
		for (slot in 0...sButtons.length) {
			var holders = sHolders.get(ACTIONS[slot]);
			var held = false;
			if (holders != null) for (holder in holders.keys()) if (StringTools.startsWith(holder, "pad:")) held = true;
			if (held) sButtons[slot].setPressed(true);
			else if (!Lambda.has(sTouchActions, slot)) sButtons[slot].setPressed(false);
		}
	}

	static function onStickBegin(e:TouchEvent):Void {
		e.stopPropagation();
		sStickTouch = e.touchPointID;
		moveStick(e.stageX, e.stageY);
	}

	static function onButtonBegin(e:TouchEvent):Void {
		e.stopPropagation();
		var button:Button = cast e.currentTarget;
		sTouchActions.set(e.touchPointID, button.slot);
		button.setPressed(true);
		hold(ACTIONS[button.slot], "touch:" + e.touchPointID);
	}

	static function onTouchMove(e:TouchEvent):Void {
		if (e.touchPointID == sStickTouch) moveStick(e.stageX, e.stageY);
	}

	static function onTouchEnd(e:TouchEvent):Void {
		if (e.touchPointID == sStickTouch) {
			sStickTouch = -1;
			sStickVector.setTo(0, 0, 0);
			sKnob.x = sKnob.y = 0;
		}
		var slot = sTouchActions.get(e.touchPointID);
		if (slot != null) {
			sTouchActions.remove(e.touchPointID);
			letGo(ACTIONS[slot], "touch:" + e.touchPointID);
			var stillTouched = false;
			for (other in sTouchActions) if (other == slot) stillTouched = true;
			if (!stillTouched) sButtons[slot].setPressed(false);
		}
	}

	static function moveStick(stageX:Float, stageY:Float):Void {
		var dx = stageX - sStick.x;
		var dy = stageY - sStick.y;
		var length = Math.sqrt(dx * dx + dy * dy);
		var travel = sStickRadius * 0.62;
		if (length > travel) {
			dx *= travel / length;
			dy *= travel / length;
			length = travel;
		}
		sKnob.x = dx;
		sKnob.y = dy;
		// A small dead zone, then full speed at the edge of the knob's travel
		if (length < travel * 0.18) {
			sStickVector.setTo(0, 0, 0);
		} else {
			sStickVector.setTo(dx / travel, dy / travel, 0);
		}
	}

	static function clear():Void {
		for (action in sHeld.keys()) sPendingReleased.set(action, true);
		sHeld.clear();
		sHolders.clear();
		sTouchActions.clear();
		for (button in sButtons) button.setPressed(false);
		sStickTouch = -1;
		sStickVector.setTo(0, 0, 0);
		if (sKnob != null) sKnob.x = sKnob.y = 0;
	}
}

/** One round button: rim, smoked glass, icon in a circle, cooldown sweep, count or charge. **/
private class Button extends Sprite {
	public var slot(default, null):Int;

	var mRadius:Float = 0;
	var mFace:Shape;
	var mIconHolder:Sprite;
	var mIconMask:Shape;
	var mIcon:flash.display.Bitmap;
	var mSweep:Shape;
	var mLabel:TextField;
	var mCount:TextField;
	var mCooldownEnd:Float = 0;
	var mCooldownLength:Float = 0;
	var mCharge:Float = -1;
	var mReady:Bool = false;
	var mPressed:Bool = false;
	var mHint:Sprite;
	var mHintText:String;

	public function new(slot:Int) {
		super();
		this.slot = slot;
		mFace = new Shape();
		mIconHolder = new Sprite();
		mIconHolder.mouseEnabled = mIconHolder.mouseChildren = false;
		mIconMask = new Shape();
		mIconHolder.mask = mIconMask;
		mSweep = new Shape();
		mLabel = text(0xF6E7C1);
		mCount = text(0xFFFFFF);
		addChild(mFace);
		addChild(mIconHolder);
		addChild(mIconMask);
		addChild(mSweep);
		addChild(mLabel);
		addChild(mCount);
		mHint = new Sprite();
		mHint.mouseEnabled = mHint.mouseChildren = false;
		addChild(mHint);
	}

	/** A small controller-button badge on the rim (Xbox colours), or null to hide it. **/
	public function setHint(hint:String):Void {
		mHintText = hint;
		drawHint();
	}

	function drawHint():Void {
		while (mHint.numChildren > 0) mHint.removeChildAt(0);
		mHint.graphics.clear();
		if (mHintText == null || mRadius <= 0) return;
		var r = Math.max(9, mRadius * (slot == 0 ? 0.24 : 0.3));
		var color = switch (mHintText) {
			case "A": 0x3DBE4C;
			case "B": 0xE0413A;
			case "X": 0x2F7CE8;
			case "Y": 0xF2B705;
			default: 0x3A3A3A;
		}
		var g = mHint.graphics;
		g.lineStyle(Math.max(1, r * 0.12), 0x000000, 0.85);
		g.beginFill(color, 1);
		if (mHintText == "DL" || mHintText == "DR") {
			// D-pad: a cross with the left or right arm lit
			g.endFill();
			var arm = r * 0.42;
			g.beginFill(0x2A2A2A, 1);
			g.drawRect(-r, -arm, r * 2, arm * 2);
			g.drawRect(-arm, -r, arm * 2, r * 2);
			g.endFill();
			g.lineStyle();
			g.beginFill(0xF2C14E, 1);
			if (mHintText == "DL") g.drawRect(-r, -arm, r - arm, arm * 2) else g.drawRect(arm, -arm, r - arm, arm * 2);
			g.endFill();
			mHint.x = -mRadius * 0.72;
			mHint.y = mRadius * 0.72;
			return;
		}
		if (mHintText.length > 1) g.drawRoundRect(-r * 1.25, -r * 0.8, r * 2.5, r * 1.6, r, r) else g.drawCircle(0, 0, r);
		g.endFill();
		var field = new TextField();
		field.selectable = false;
		field.mouseEnabled = false;
		field.autoSize = TextFieldAutoSize.CENTER;
		field.defaultTextFormat = new TextFormat("_sans", Std.int(r * (mHintText.length > 1 ? 0.95 : 1.2)), 0xFFFFFF, true);
		field.text = mHintText;
		field.x = -field.width / 2;
		field.y = -field.height / 2;
		mHint.addChild(field);
		// Bottom-left of the rim
		mHint.x = -mRadius * 0.72;
		mHint.y = mRadius * 0.72;
	}

	static function text(color:Int):TextField {
		var field = new TextField();
		field.selectable = false;
		field.mouseEnabled = false;
		field.autoSize = TextFieldAutoSize.CENTER;
		field.defaultTextFormat = new TextFormat("_sans", 20, color, true);
		return field;
	}

	public function build(radius:Float):Void {
		mRadius = radius;
		drawFace();
		var g = mIconMask.graphics;
		g.clear();
		g.beginFill(0);
		g.drawCircle(0, 0, radius * 0.8);
		g.endFill();
		fitIcon();
		drawHint();
		var size = Std.int(Math.max(12, radius * 0.42));
		mCount.defaultTextFormat = new TextFormat("_sans", size, 0xFFFFFF, true);
		mLabel.defaultTextFormat = new TextFormat("_sans", Std.int(Math.max(12, radius * (slot == TouchControlsBuster.ID ? 0.36 : 0.5))), 0xF6E7C1, true);
		if (mIcon == null && slot != TouchControlsBuster.ID) mLabel.text = ["J", "K", "L", "1", "2"][slot];
		layoutTexts();
	}

	function drawFace():Void {
		var r = mRadius;
		var g = mFace.graphics;
		g.clear();
		var m = new Matrix();
		m.createGradientBox(r * 2, r * 2, Math.PI / 2, -r, -r);
		var lit = mPressed || mReady;
		g.beginGradientFill(GradientType.LINEAR, lit ? [0xF6D98A, 0x8A6A2E, 0xF2C14E] : [0xB89A62, 0x3A2E20, 0xB89A62], [1, 1, 1], [0, 128, 255], m);
		g.drawCircle(0, 0, r);
		g.drawCircle(0, 0, r * 0.86);
		g.endFill();
		m.createGradientBox(r * 1.72, r * 1.72, 0, -r * 0.86, -r * 0.86);
		g.beginGradientFill(GradientType.RADIAL, [0x2B2622, 0x0B0908], [mPressed ? 0.85 : 0.6, mPressed ? 0.9 : 0.72], [0, 255], m);
		g.drawCircle(0, 0, r * 0.86);
		g.endFill();
		g.lineStyle(Math.max(1, r * 0.035), 0xF2C14E, lit ? 0.95 : 0.45);
		g.drawCircle(0, 0, r * 0.83);
		g.lineStyle();
		if (mCharge >= 0) {
			// Buster charge: a gold arc from the top, clockwise
			drawArc(g, r * 0.93, mCharge, Math.max(2, r * 0.1), mReady ? 0xFFE27A : 0xF2C14E);
		}
	}

	static function drawArc(g:Graphics, radius:Float, fraction:Float, thickness:Float, color:Int):Void {
		if (fraction <= 0) return;
		g.lineStyle(thickness, color, 1);
		var steps = Std.int(Math.max(2, 64 * fraction));
		for (i in 0...steps + 1) {
			var a = -Math.PI / 2 + 2 * Math.PI * fraction * i / steps;
			if (i == 0) g.moveTo(Math.cos(a) * radius, Math.sin(a) * radius) else g.lineTo(Math.cos(a) * radius, Math.sin(a) * radius);
		}
		g.lineStyle();
	}

	public function setIcon(bitmap:flash.display.BitmapData):Void {
		if (mIcon != null && mIcon.bitmapData == bitmap) return;
		if (mIcon != null) {
			mIconHolder.removeChild(mIcon);
			mIcon = null;
		}
		if (bitmap != null) {
			mIcon = new flash.display.Bitmap(bitmap, flash.display.PixelSnapping.NEVER, true);
			mIconHolder.addChild(mIcon);
		}
		mLabel.text = mIcon == null && slot < TouchControlsBuster.ID ? ["J", "K", "L", "1", "2"][slot] : (slot == TouchControlsBuster.ID ? mLabel.text : "");
		fitIcon();
		layoutTexts();
	}

	function fitIcon():Void {
		if (mIcon == null || mRadius <= 0) return;
		var side = mIcon.bitmapData.width;
		var scale = (mRadius * 1.6) / side;
		mIcon.scaleX = mIcon.scaleY = scale;
		mIcon.x = mIcon.y = -side * scale / 2;
	}

	public function setCount(count:Int):Void {
		mCount.text = count >= 0 ? "x" + count : "";
		layoutTexts();
	}

	public function setDisabled(disabled:Bool):Void {
		mIconHolder.alpha = disabled ? 0.35 : 1;
	}

	public function setCharge(charge:Float, ready:Bool):Void {
		mCharge = charge;
		mReady = ready;
		mLabel.text = ready ? "BUST!" : Std.int(charge * 100) + "%";
		if (mRadius > 0) drawFace();
		layoutTexts();
	}

	public function setPressed(pressed:Bool):Void {
		if (pressed == mPressed) return;
		mPressed = pressed;
		scaleX = scaleY = pressed ? 0.93 : 1;
		if (mRadius > 0) drawFace();
	}

	public function startCooldown(seconds:Float, elapsed:Float):Void {
		if (seconds <= 0) return;
		mCooldownLength = seconds;
		mCooldownEnd = haxe.Timer.stamp() + seconds - elapsed;
	}

	public function stopCooldown():Void {
		mCooldownEnd = 0;
		mSweep.graphics.clear();
	}

	public function tick():Void {
		if (mCooldownEnd <= 0) return;
		var left = mCooldownEnd - haxe.Timer.stamp();
		var g = mSweep.graphics;
		g.clear();
		if (left <= 0) {
			mCooldownEnd = 0;
			return;
		}
		// A dark sector over the remaining part, shrinking clockwise
		var fraction = Math.min(1, left / mCooldownLength);
		var r = mRadius * 0.8;
		var start = -Math.PI / 2 + 2 * Math.PI * (1 - fraction);
		g.beginFill(0x000000, 0.55);
		g.moveTo(0, 0);
		var steps = Std.int(Math.max(2, 48 * fraction));
		for (i in 0...steps + 1) {
			var a = start + 2 * Math.PI * fraction * i / steps;
			g.lineTo(Math.cos(a) * r, Math.sin(a) * r);
		}
		g.lineTo(0, 0);
		g.endFill();
	}

	function layoutTexts():Void {
		mLabel.x = -mLabel.width / 2;
		mLabel.y = slot == TouchControlsBuster.ID ? mRadius * 0.15 : -mLabel.height / 2;
		mCount.x = mRadius * 0.62 - mCount.width / 2;
		mCount.y = mRadius * 0.55 - mCount.height / 2;
		if (slot == TouchControlsBuster.ID) drawBusterMark();
	}

	/** A fist-and-burst mark for the Buster button, above its charge text. **/
	function drawBusterMark():Void {
		var g = mSweep.graphics;
		if (mCooldownEnd > 0) return;
		g.clear();
		var r = mRadius * 0.32;
		var cy = -mRadius * 0.2;
		g.beginFill(mReady ? 0xFFE27A : 0xF2C14E, 0.95);
		var points = 8;
		for (i in 0...points * 2 + 1) {
			var a = -Math.PI / 2 + Math.PI * i / points;
			var d = i % 2 == 0 ? r : r * 0.5;
			if (i == 0) g.moveTo(Math.cos(a) * d, cy + Math.sin(a) * d) else g.lineTo(Math.cos(a) * d, cy + Math.sin(a) * d);
		}
		g.endFill();
	}
}

private class TouchControlsBuster {
	public static inline final ID = 5;
}
/** Weapon and potion icons drawn once to bitmaps, kept in memory and as PNGs in app storage. **/
private class IconCache {
	public static inline final SIZE = 160;

	static var sMemory = new Map<String, flash.display.BitmapData>();
	static var sDirectory:String;

	static function path(key:String):String {
		if (sDirectory == null) {
			sDirectory = lime.system.System.applicationStorageDirectory + "touch-icons/";
			try {
				sys.FileSystem.createDirectory(sDirectory);
			} catch (e:Dynamic) {
				trace("Touch icon cache folder not available: " + e);
			}
		}
		// v1: bump when the drawing changes, so old PNGs are not reused
		return sDirectory + "v1_" + ~/[^A-Za-z0-9_.-]/g.replace(key, "_") + ".png";
	}

	public static function get(key:String):flash.display.BitmapData {
		if (key == null) return null;
		var bitmap = sMemory.get(key);
		if (bitmap != null) return bitmap;
		var file = path(key);
		if (!sys.FileSystem.exists(file)) return null;
		bitmap = flash.display.BitmapData.fromFile(file);
		if (bitmap != null) sMemory.set(key, bitmap);
		return bitmap;
	}

	/** Draws the SWF symbol centred in a SIZE square, stores and saves it. Null if it cannot be drawn. **/
	public static function draw(key:String, symbol:Dynamic):flash.display.BitmapData {
		var clip:DisplayObject = null;
		try {
			clip = ASCompat.dynamicAs(ASCompat.createInstance(symbol, []), DisplayObject);
		} catch (e:Dynamic) {
			trace("Touch icon could not be created (" + key + "): " + e);
		}
		if (clip == null) return null;
		if (Std.isOfType(clip, flash.display.MovieClip)) cast(clip, flash.display.MovieClip).gotoAndStop(1);
		var bounds = clip.getBounds(clip);
		var side = Math.max(bounds.width, bounds.height);
		if (side <= 0) return null;
		var scale = SIZE * 0.94 / side;
		var matrix = new Matrix(scale, 0, 0, scale, SIZE / 2 - (bounds.x + bounds.width / 2) * scale, SIZE / 2 - (bounds.y + bounds.height / 2) * scale);
		var bitmap = new flash.display.BitmapData(SIZE, SIZE, true, 0);
		bitmap.draw(clip, matrix, null, null, null, true);
		if (key != null) {
			sMemory.set(key, bitmap);
			try {
				sys.io.File.saveBytes(path(key), bitmap.encode(bitmap.rect, new flash.display.PNGEncoderOptions()));
			} catch (e:Dynamic) {
				trace("Touch icon not saved (" + key + "): " + e);
			}
		}
		return bitmap;
	}
}
#end
