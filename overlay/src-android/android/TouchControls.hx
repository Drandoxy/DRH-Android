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

	/** Button look (dev.json "buttonStyle"): 0 the painted art in assets-android/ui, 1-4 earlier drawn test looks. */
	public static var style:Int = 0;

	// Palette: smoked glass, dark bronze rim, gold accents (the HUD's frame colours)
	static inline final GLASS_IN = 0x2B2622;
	static inline final GLASS_OUT = 0x0B0908;
	static inline final RIM_LIGHT = 0xB89A62;
	static inline final RIM_DARK = 0x3A2E20;
	static inline final GOLD = 0xF2C14E;

	static var sStage:Stage;
	static var sRoot:Sprite;
	/** Screens drawn over the buttons (showAbove), in the game's view; touches go through them. **/
	static var sAbove:Sprite;

	/**
		Shows `screen` (laid out in the game's 1920-based view) above the touch buttons, for screens that end
		a floor (victory, defeat, countdown): the buttons still work under them.
	**/
	public static function showAbove(screen:DisplayObject):Void {
		if (sStage == null || screen == null)
			return;
		if (sAbove == null) {
			sAbove = new Sprite();
			sAbove.mouseEnabled = false;
			sAbove.mouseChildren = false;
		}
		sAbove.addChild(screen);
		followView();
	}

	public static function removeAbove(screen:DisplayObject):Void {
		if (sAbove != null && screen != null && screen.parent == sAbove)
			sAbove.removeChild(screen);
		if (sAbove != null && sAbove.numChildren == 0 && sAbove.parent != null)
			sAbove.parent.removeChild(sAbove);
	}

	static function followView():Void {
		if (sAbove == null || sAbove.numChildren == 0 || sFacade == null || sFacade.scalingRoot == null)
			return;
		// A popup open (the exit question over the Continue? countdown): the screens go under the popup
		// curtain, inside the game's view, so the popup stays on top; back over the buttons once it closes
		var scene = sFacade.sceneGraphManager;
		if (scene != null && scene.popupCurtainShown) {
			var curtainLayer:flash.display.DisplayObjectContainer = cast scene.getLayer(104);
			if (curtainLayer != null) {
				if (sAbove.parent != curtainLayer)
					curtainLayer.addChildAt(sAbove, 0);
				else if (curtainLayer.getChildIndex(sAbove) != 0)
					curtainLayer.setChildIndex(sAbove, 0);
				if (sAbove.x != 0) sAbove.x = 0;
				if (sAbove.y != 0) sAbove.y = 0;
				if (sAbove.scaleX != 1) sAbove.scaleX = 1;
				if (sAbove.scaleY != 1) sAbove.scaleY = 1;
				return;
			}
		}
		var view = sFacade.scalingRoot;
		if (sAbove.x != view.x) sAbove.x = view.x;
		if (sAbove.y != view.y) sAbove.y = view.y;
		if (sAbove.scaleX != view.scaleX) sAbove.scaleX = view.scaleX;
		if (sAbove.scaleY != view.scaleY) sAbove.scaleY = view.scaleY;
		var parent = sRoot != null ? sRoot.parent : null;
		if (parent == null)
			return;
		if (sAbove.parent != parent)
			parent.addChild(sAbove);
		// Right above the buttons
		var want = parent.getChildIndex(sRoot) + 1;
		if (want >= parent.numChildren) want = parent.numChildren - 1;
		if (parent.getChildIndex(sAbove) != want)
			parent.setChildIndex(sAbove, want);
	}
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
		updateVisible();
		if (!on && !sEditing) clear();
	}

	/** Hides the controls while a menu is open or the hero cannot take input. **/
	public static function setHidden(hidden:Bool):Void {
		if (hidden == sHidden || sRoot == null) return;
		sHidden = hidden;
		updateVisible();
		if (hidden && !sEditing) clear();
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
		refreshHints();
	}

	static var sPadHints:Bool = false;

	/** A controller is connected (its button badges are shown). **/
	public static var padConnected(get, never):Bool;

	static function get_padConnected():Bool {
		return sPadHints;
	}
	static var sKeyboardSeen:Bool = false;
	static var sFacade:facade.DBFacade;

	/** The game's keyboard bindings, for key hints once a physical keyboard is used. **/
	public static function setFacade(facade:facade.DBFacade):Void {
		sFacade = facade;
	}

	// The game's own keyboard action names, per slot
	static final KEY_ACTIONS = ["attackWeapon1", "attackWeapon2", "attackWeapon3", "useConsumable1", "useConsumable2", "useDungeonBuster"];

	/**
	 * Each button's badge shows what really triggers it: the bound controller button while a
	 * controller is connected, else the bound key once a physical keyboard has been used.
	 */
	static function refreshHints():Void {
		for (button in sButtons) button.setHint(hintFor(button.slot));
	}

	static function hintFor(slot:Int):String {
		if (sPadHints) return PadBindings.buttonFor(ACTIONS[slot]);
		if (sKeyboardSeen && sFacade != null) {
			try {
				var name = sFacade.keyBindings.displayNameFor(KEY_ACTIONS[slot]);
				if (name != null && name != "") return "key:" + name;
			} catch (e:Dynamic) {}
		}
		return null;
	}

	/** Art for a controller button badge (A, RB, DL...), or null. **/
	public static function padArt(button:String):flash.display.BitmapData {
		if (button == null) return null;
		return UiArt.get(switch (button) {
			case "DL": "dpad_left";
			case "DR": "dpad_right";
			case "DU": "dpad_up";
			case "DD": "dpad_down";
			default: "pad_" + button.toLowerCase();
		});
	}

	/** The HUD's own Buster fist (its Buster bar's icon), drawn once and kept like the weapon icons. **/
	public static function setBusterArt(clip:DisplayObject):Void {
		var key = "hud|buster_fist";
		var bitmap = IconCache.get(key);
		if (bitmap == null && clip != null) bitmap = IconCache.drawClip(key, clip);
		if (bitmap != null) showIcon(BUSTER, bitmap);
	}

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
			button.setHint(hintFor(slot));
			refresh(slot);
		}
		PadBindings.onChange(refreshHints);
		// A physical keyboard in use: show the bound keys on the buttons
		stage.addEventListener(flash.events.KeyboardEvent.KEY_DOWN, function(_) {
			if (!sKeyboardSeen) {
				sKeyboardSeen = true;
				refreshHints();
			}
		});
		stage.addEventListener(TouchEvent.TOUCH_MOVE, onTouchMove);
		stage.addEventListener(TouchEvent.TOUCH_END, onTouchEnd);
		stage.addEventListener(Event.ENTER_FRAME, onFrame, false, 1000);
		// Back from another app: lay out again and note the state (for reports of missing controls)
		lime.app.Application.current.window.onFocusIn.add(function() {
			sLayoutWidth = -1;
			trace("touch controls on return: active=" + active + " hidden=" + sHidden + " editing=" + sEditing
				+ " onStage=" + (sRoot != null && sRoot.stage != null) + " visible=" + (sRoot != null && sRoot.visible)
				+ " stage=" + sStage.stageWidth + "x" + sStage.stageHeight);
		});
		// The app went to the background: lifted fingers send no TOUCH_END, so let go of everything.
		stage.addEventListener(Event.DEACTIVATE, function(_) clear());
		stage.addChild(sRoot);
		layout();
	}

	/** Adds an extra control (the revive button) to the touch controls' layer, so it shows and hides with them. **/
	public static function addExtra(extra:DisplayObject):Bool {
		if (sRoot == null) return false;
		sRoot.addChild(extra);
		return true;
	}

	/** Where the revive button goes: just above the main weapon button, wherever the player put it. x, y, radius. **/
	public static function reviveSpot():Array<Float> {
		if (sStage == null || sButtons.length == 0) return null;
		var u = unit(sStage.stageHeight);
		var r = u * 0.7;
		// Moved or resized by the player (layout editor): there
		loadLayout();
		var placed = sLayout.get(REVIVE);
		if (placed != null)
			return [placed.x * sStage.stageWidth, placed.y * sStage.stageHeight, r * placed.s];
		var buster = sButtons.length > BUSTER ? sButtons[BUSTER] : null;
		if (buster == null || !buster.visible) {
			var main = sButtons[0];
			return [main.x + u * 0.35, main.y - u * 2.45, r];
		}
		// Left of the Buster, clear of its full charge animation (flame ring and rays reach 1.8x its radius)
		var x = buster.x - (buster.radius * 1.8 + r + u * 0.15);
		var y = buster.y;
		// Kept on screen when the Buster was moved near the left edge: then it goes below it
		if (x - r < 0) {
			x = buster.x;
			y = buster.y + buster.radius * 1.8 + r + u * 0.15;
		}
		return [x, y, r];
	}

	/** The stick's id in the saved layout (buttons use their slot). **/
	static inline final STICK = 6;

	/** The Revive button's id in the saved layout (ReviveTouch); without a saved place it follows the Buster. **/
	public static inline final REVIVE = 7;

	/** How many controls the layout editor has (ids 0 to CONTROLS - 1). **/
	static inline final CONTROLS = 8;

	// Where each control is by default (slots 0-5, the stick, the Revive button), set by layout()
	static var sDefaultX = [0., 0., 0., 0., 0., 0., 0., 0.];
	static var sDefaultY = [0., 0., 0., 0., 0., 0., 0., 0.];
	static var sDefaultR = [0., 0., 0., 0., 0., 0., 0., 0.];

	/** Whether the layout editor is open. **/
	public static var editing(get, never):Bool;

	static function get_editing():Bool {
		return sEditing;
	}

	/** The control with this layout id: the stick, a button, or the Revive button. **/
	static function control(id:Int):DisplayObject {
		if (id == STICK)
			return sStick;
		if (id == REVIVE)
			return ReviveTouch.editButton();
		return sButtons[id];
	}

	/** A touch on the Revive button while the editor is open: picks it and starts dragging it. **/
	public static function editTouch(id:Int, e:TouchEvent):Void {
		if (sEditing)
			startDrag(id, e);
	}

	static function layout():Void {
		var w = sStage.stageWidth;
		var h = sStage.stageHeight;
		if (w == sLayoutWidth && h == sLayoutHeight) return;
		sLayoutWidth = w;
		sLayoutHeight = h;
		var u = unit(h);

		// Stick, bottom left
		setDefault(STICK, u * 2.3, h - u * 2.3, u * 1.55);

		// Right cluster (the player-tested layout of 2026-12-15): the main weapon near the corner,
		// K and L at the same distance from it, the Buster high above, the potions in one row far left
		var cx = w - u * 1.93;
		var cy = h - u * 2.09;
		setDefault(0, cx, cy, u * 1.2);
		// Controller: J = A (main), K = X (left), L = B (up-left), Buster = RB (above)
		onArc(1, cx, cy, u * 2.57, 180, u * 0.78); // K, left
		onArc(2, cx, cy, u * 2.57, 124, u * 0.78); // L, up-left
		onArc(BUSTER, cx, cy, u * 4.31, 81, u * 0.93); // Buster, above
		// Potions: a small pair side by side, potion 1 on the left; lifted above the chat bar when
		// they would sit on it (narrower screens, tablets)
		var potionR = u * 0.365;
		var potionY = h - u * 1.08;
		var x1 = w - u * 7.33;
		var x2 = w - u * 6.29;
		var chat = chatBar();
		if (chat != null && x2 + potionR > chat.left && x1 - potionR < chat.right && potionY + potionR > chat.top)
			potionY = chat.top - potionR * 1.35;
		setDefault(3, x1, potionY, potionR);
		setDefault(4, x2, potionY, potionR);

		for (id in 0...7) apply(id);
		if (sEditing) layoutEditor();
	}

	/**
	 * The layout's unit: a tenth of the screen height (the player-tested phone layout), but no
	 * more than about 8.5 mm on the glass, so a big tablet gets controls of a phone's real size.
	 */
	static function unit(h:Float):Float {
		var u = h / 10;
		var dpi = 0.0;
		try {
			dpi = flash.system.Capabilities.screenDPI;
		} catch (e:Dynamic) {}
		if (dpi >= 100 && dpi <= 1000) u = Math.min(u, dpi * 0.335);
		return u;
	}

	static var sChat:DisplayObject;
	static var sChatLookAt = 0.0;
	static var sChatTop = -1.0;

	/** The chat input bar's box on the stage (its log, when open, is left out), or null before the HUD has one. **/
	static function chatBar():flash.geom.Rectangle {
		if (sChat == null || sChat.stage == null) {
			sChat = null;
			var now = haxe.Timer.stamp();
			if (now < sChatLookAt) return null;
			sChatLookAt = now + 2;
			sChat = findNamed(sStage, "StarlingHud.chat", 0);
			if (sChat == null) return null;
		}
		if (!sChat.visible) return null;
		var box = sChat.getBounds(sStage);
		if (box.width <= 0) return null;
		// Only the bar along the bottom counts
		var bar = sStage.stageHeight * 0.075;
		if (box.height > bar) box.top = box.bottom - bar;
		return box;
	}

	static function findNamed(parent:flash.display.DisplayObjectContainer, name:String, depth:Int):DisplayObject {
		if (depth > 8) return null;
		for (i in 0...parent.numChildren) {
			var child = parent.getChildAt(i);
			if (child.name == name) return child;
			if (Std.isOfType(child, flash.display.DisplayObjectContainer)) {
				var found = findNamed(cast child, name, depth + 1);
				if (found != null) return found;
			}
		}
		return null;
	}

	/** Lays the defaults out again once the chat bar shows up or moves (checked every second). **/
	static var sChatCheckAt = 0.0;

	static function watchChat():Void {
		var now = haxe.Timer.stamp();
		if (now < sChatCheckAt) return;
		sChatCheckAt = now + 1;
		var chat = chatBar();
		var top = chat == null ? -1.0 : Math.round(chat.top) + Math.round(chat.left) * 10000.0;
		if (top != sChatTop) {
			sChatTop = top;
			sLayoutWidth = -1;
		}
	}

	static function setDefault(id:Int, x:Float, y:Float, radius:Float):Void {
		sDefaultX[id] = x;
		sDefaultY[id] = y;
		sDefaultR[id] = radius;
	}

	static function onArc(slot:Int, cx:Float, cy:Float, distance:Float, degrees:Float, radius:Float):Void {
		var a = degrees * Math.PI / 180;
		setDefault(slot, cx + Math.cos(a) * distance, cy - Math.sin(a) * distance, radius);
	}

	/** Puts a control where the player moved it (touch-layout.json), else at its default place. **/
	static function apply(id:Int):Void {
		loadLayout();
		if (id == REVIVE) {
			ReviveTouch.place();
			return;
		}
		var x = sDefaultX[id];
		var y = sDefaultY[id];
		var r = sDefaultR[id];
		var saved = sLayout.get(id);
		if (saved != null) {
			x = saved.x * sStage.stageWidth;
			y = saved.y * sStage.stageHeight;
			r *= saved.s;
		}
		if (id == STICK) {
			sStickRadius = r;
			drawStick(sStick.graphics, r);
			sStick.x = x;
			sStick.y = y;
			drawKnob(sKnob.graphics, r * 0.4);
			sKnob.x = sKnob.y = 0;
			return;
		}
		var button = sButtons[id];
		button.x = x;
		button.y = y;
		button.build(r);
		refresh(id);
	}

	// ---- Player layout: moving and resizing the controls (Settings > Controls) ----

	static var sLayout:Map<Int, {x:Float, y:Float, s:Float}>;

	static function layoutFile():String {
		// A new name when the default layout changes, so every player starts once from the new defaults
		// (2: sized by the real screen size, potions above the chat)
		return lime.system.System.applicationStorageDirectory + "touch-layout-2.json";
	}

	static function loadLayout():Void {
		if (sLayout != null) return;
		sLayout = new Map();
		try {
			// The layout saved for the old defaults is dropped once
			var old = lime.system.System.applicationStorageDirectory + "touch-layout.json";
			if (sys.FileSystem.exists(old)) sys.FileSystem.deleteFile(old);
			if (!sys.FileSystem.exists(layoutFile())) return;
			var saved:Array<Dynamic> = haxe.Json.parse(sys.io.File.getContent(layoutFile()));
			for (entry in saved) sLayout.set(Std.int(entry.id), {x: entry.x, y: entry.y, s: entry.s});
		} catch (e:Dynamic) {
			brain.logger.Logger.warn("touch layout unreadable, using the default: " + Std.string(e));
		}
	}

	static function saveLayout():Void {
		try {
			var saved = [for (id in sLayout.keys()) {id: id, x: sLayout.get(id).x, y: sLayout.get(id).y, s: sLayout.get(id).s}];
			sys.io.File.saveContent(layoutFile(), haxe.Json.stringify(saved));
		} catch (e:Dynamic) {
			brain.logger.Logger.warn("touch layout not saved: " + Std.string(e));
		}
	}

	static var sEditing = false;
	static var sEditLayer:Sprite;
	static var sSelectRing:Shape;
	static var sSelected = -1;
	static var sDragTouch = -1;
	static var sDragDX = 0.;
	static var sDragDY = 0.;
	static var sEditButtons:Array<Sprite> = [];
	static var sEditHelp:TextField;
	static var sSizeLabel:TextField;
	static var sSlider:Sprite;
	static var sSliderTouch = -1;
	static inline final MIN_SCALE = 0.5;
	static inline final MAX_SCALE = 2.0;

	static function updateVisible():Void {
		if (sRoot != null) sRoot.visible = sEditing || (active && !sHidden);
	}

	/** Shows the controls over everything to drag and resize them; Done saves. **/
	public static function editLayout(stage:Stage):Void {
		if (sRoot == null) create(stage);
		if (sEditing) return;
		clear();
		sEditing = true;
		// The Revive button only shows by a downed ally: in the editor it is always there, to move and resize
		ReviveTouch.editButton();
		sEditLayer = new Sprite();
		// Covers the screen: touches go to the controls or the bar, never the game or menu below
		sEditLayer.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
			e.stopPropagation();
			select(-1);
		});
		sRoot.addChildAt(sEditLayer, 0);
		GamepadInput.setPanel({move: padMove, press: padPress});
		sSelectRing = new Shape();
		sRoot.addChild(sSelectRing);
		sEditHelp = new TextField();
		sEditHelp.selectable = sEditHelp.mouseEnabled = false;
		sEditHelp.autoSize = TextFieldAutoSize.CENTER;
		sEditLayer.addChild(sEditHelp);
		sSizeLabel = new TextField();
		sSizeLabel.selectable = sSizeLabel.mouseEnabled = false;
		sSizeLabel.autoSize = TextFieldAutoSize.LEFT;
		sEditLayer.addChild(sSizeLabel);
		sSlider = new Sprite();
		sSlider.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
			e.stopPropagation();
			sSliderTouch = e.touchPointID;
			slideTo(e.stageX);
		});
		sEditLayer.addChild(sSlider);
		sEditButtons = [];
		for (caption in ["-", "+", "Reset", "Reset all", "Done"]) {
			var button = new Sprite();
			var label = new TextField();
			label.selectable = label.mouseEnabled = false;
			label.autoSize = TextFieldAutoSize.CENTER;
			label.name = "label";
			label.text = caption;
			button.addChild(label);
			button.mouseChildren = false;
			button.addEventListener(TouchEvent.TOUCH_BEGIN, function(e:TouchEvent) {
				e.stopPropagation();
				editAction(caption);
			});
			sEditLayer.addChild(button);
			sEditButtons.push(button);
		}
		select(-1);
		updateVisible();
		layoutEditor();
	}

	static function layoutEditor():Void {
		var w = sStage.stageWidth;
		var h = sStage.stageHeight;
		var g = sEditLayer.graphics;
		g.clear();
		g.beginFill(0x000000, 0.78);
		g.drawRect(0, 0, w, h);
		g.endFill();
		var size = Std.int(Math.max(14, h * 0.032));
		// The help line shrinks until it fits the screen
		var helpSize = size;
		do {
			GameFont.style(sEditHelp, false, helpSize, 0xF6E7C1);
			sEditHelp.text = "DRAG A CONTROL TO MOVE IT, TAP ONE TO RESIZE IT.  CONTROLLER: LB/RB PICK, D-PAD MOVES, X/Y SIZE, BACK RESET, B DONE.";
			helpSize--;
		} while (sEditHelp.width > w * 0.94 && helpSize > 9);
		sEditHelp.x = (w - sEditHelp.width) / 2;
		sEditHelp.y = h * 0.05;
		// One row: Size 100%  [-] ====o==== [+]    [Reset] [Done]
		var bh = h * 0.085;
		var gap = h * 0.025;
		var small = bh;
		var wide = h * 0.27;
		var sliderW = h * 0.5;
		var wideCount = sEditButtons.length - 2;
		GameFont.style(sSizeLabel, false, size, 0xF6E7C1);
		sSizeLabel.text = "SIZE 200%";
		var labelW = sSizeLabel.width;
		var total = labelW + gap + small * 1.2 + gap + sliderW + gap + small * 1.2 + gap * 3 + wide * wideCount + gap * (wideCount - 1);
		// Narrow screens: a shorter slider so the row fits
		if (total > w * 0.96) {
			var cut = Math.min(sliderW * 0.6, total - w * 0.96);
			sliderW -= cut;
			total -= cut;
		}
		var x = (w - total) / 2;
		var y = sEditHelp.y + sEditHelp.height + gap;
		sSizeLabel.x = x;
		sSizeLabel.y = y + (bh - sSizeLabel.height) / 2;
		x += labelW + gap;
		for (i in 0...sEditButtons.length) {
			var button = sEditButtons[i];
			var bw = i < 2 ? small * 1.2 : wide;
			var bg = button.graphics;
			bg.clear();
			if (UiArt.drawButton(button, i == sEditButtons.length - 1, bw, bh)) {
				// Invisible, for touches
				bg.beginFill(0, 0.004);
				bg.drawRect(0, 0, bw, bh);
				bg.endFill();
			} else {
				bg.lineStyle(Math.max(2, h * 0.005), 0x2A1406, 1);
				bg.beginFill(i == sEditButtons.length - 1 ? 0xE8961E : 0x6B3E1A, 1);
				bg.drawRoundRect(0, 0, bw, bh, bh * 0.4, bh * 0.4);
				bg.endFill();
			}
			var label:TextField = cast button.getChildByName("label");
			GameFont.style(label, true, i < 2 ? size * 1.5 : size, 0xFFFFFF);
			label.text = label.text.toUpperCase();
			label.x = (bw - label.width) / 2;
			label.y = (bh - label.height) / 2;
			button.x = x;
			button.y = y;
			x += bw + gap;
			if (i == 0) {
				sSlider.x = x;
				sSlider.y = y;
				x += sliderW + gap;
			}
			if (i == 1) x += gap * 2;
		}
		sSliderWidth = sliderW;
		sSliderHeight = bh;
		drawSelection();
		drawSlider();
	}

	static var sSliderWidth = 1.;
	static var sSliderHeight = 1.;

	/** The size slider and the "Size N%" label for the picked control (greyed with none picked). **/
	static function drawSlider():Void {
		if (sSlider == null) return;
		var value = sSelected < 0 ? 1.0 : saved(sSelected).s;
		var picked = sSelected >= 0;
		sSizeLabel.text = picked ? "SIZE " + Math.round(value * 100) + "%" : "SIZE -";
		var g = sSlider.graphics;
		g.clear();
		var w = sSliderWidth;
		var h = sSliderHeight;
		// Invisible full-height strip, so the whole bar takes touches
		g.beginFill(0, 0.004);
		g.drawRect(0, 0, w, h);
		g.endFill();
		var track = h * 0.18;
		g.lineStyle(Math.max(2, h * 0.05), 0x2A1406, 1);
		g.beginFill(0x3B2210, 1);
		g.drawRoundRect(0, (h - track) / 2, w, track, track, track);
		g.endFill();
		var t = (value - MIN_SCALE) / (MAX_SCALE - MIN_SCALE);
		g.lineStyle();
		g.beginFill(picked ? 0xE8961E : 0x6B5A4A, 1);
		g.drawRoundRect(0, (h - track) / 2, w * t, track, track, track);
		g.endFill();
		// The 100% mark
		var mark = w * (1 - MIN_SCALE) / (MAX_SCALE - MIN_SCALE);
		g.lineStyle(Math.max(2, h * 0.04), 0xF6E7C1, 0.8);
		g.moveTo(mark, h * 0.25);
		g.lineTo(mark, h * 0.75);
		g.lineStyle(Math.max(2, h * 0.05), 0x2A1406, 1);
		g.beginFill(picked ? 0xFFD34A : 0x8A7A6A, 1);
		g.drawCircle(w * t, h / 2, h * 0.28);
		g.endFill();
		sSlider.alpha = picked ? 1 : 0.6;
	}

	static function slideTo(stageX:Float):Void {
		if (sSelected < 0 || sSlider == null) return;
		var t = Math.max(0, Math.min(1, (stageX - sSlider.x) / sSliderWidth));
		var value = MIN_SCALE + t * (MAX_SCALE - MIN_SCALE);
		// Snaps to whole 5% steps, and onto 100%
		value = Math.round(value * 20) / 20;
		setSize(value);
	}

	static function setSize(value:Float):Void {
		if (sSelected < 0) return;
		var entry = saved(sSelected);
		entry.s = Math.max(MIN_SCALE, Math.min(MAX_SCALE, value));
		apply(sSelected);
		drawSelection();
		drawSlider();
	}

	static function editAction(caption:String):Void {
		switch (caption) {
			case "-": if (sSelected >= 0) setSize(Math.round(saved(sSelected).s * 20 - 1) / 20);
			case "+": if (sSelected >= 0) setSize(Math.round(saved(sSelected).s * 20 + 1) / 20);
			case "Reset":
				// Only the picked control back to its default place and size
				if (sSelected >= 0) {
					loadLayout();
					sLayout.remove(sSelected);
					saveLayout();
					apply(sSelected);
					drawSelection();
					drawSlider();
				}
			case "Reset all":
				sLayout = new Map();
				saveLayout();
				for (id in 0...CONTROLS) apply(id);
				drawSelection();
				drawSlider();
			default: finishEditing();
		}
	}

	static function finishEditing():Void {
		GamepadInput.setPanel(null);
		saveLayout();
		sEditing = false;
		sSelected = -1;
		sDragTouch = -1;
		if (sEditLayer != null && sEditLayer.parent != null) sEditLayer.parent.removeChild(sEditLayer);
		if (sSelectRing != null && sSelectRing.parent != null) sSelectRing.parent.removeChild(sSelectRing);
		sEditLayer = null;
		sSelectRing = null;
		sSlider = null;
		sSliderTouch = -1;
		updateVisible();
	}

	/** Controller in the editor: the d-pad moves the picked control a little each step. **/
	static function padMove(dx:Int, dy:Int):Void {
		if (sSelected < 0) select(0);
		var entry = saved(sSelected);
		entry.x = Math.max(0, Math.min(1, entry.x + dx * 0.01));
		entry.y = Math.max(0, Math.min(1, entry.y + dy * 0.015));
		apply(sSelected);
		drawSelection();
	}

	/** LB/RB pick the previous/next control, X/Y make it smaller/bigger, START resets, A or B is done. **/
	static function padPress(name:String):Void {
		switch (name) {
			case "LB", "RB":
				select(sSelected < 0 ? 0 : (sSelected + (name == "RB" ? 1 : CONTROLS - 1)) % CONTROLS);
			case "X": editAction("-");
			case "Y": editAction("+");
			case "BACK": editAction("Reset");
			case "START": editAction("Reset all");
			case "A", "B": editAction("Done");
			default:
		}
	}

	static function saved(id:Int):{x:Float, y:Float, s:Float} {
		loadLayout();
		var entry = sLayout.get(id);
		if (entry == null) {
			// The Revive button starts from where it is now (next to the Buster)
			var spot = id == REVIVE ? reviveSpot() : null;
			entry = spot != null ? {x: spot[0] / sStage.stageWidth, y: spot[1] / sStage.stageHeight, s: 1.0}
				: {x: sDefaultX[id] / sStage.stageWidth, y: sDefaultY[id] / sStage.stageHeight, s: 1.0};
			sLayout.set(id, entry);
		}
		return entry;
	}

	static function select(id:Int):Void {
		sSelected = id;
		drawSlider();
		// The picked control on top of the others, under its selection ring
		if (id >= 0) {
			var picked:DisplayObject = control(id);
			sRoot.setChildIndex(picked, sRoot.numChildren - 1);
			if (sSelectRing != null) sRoot.setChildIndex(sSelectRing, sRoot.numChildren - 1);
		}
		drawSelection();
	}

	static function drawSelection():Void {
		if (sSelectRing == null) return;
		var g = sSelectRing.graphics;
		g.clear();
		if (sSelected < 0) return;
		var x = control(sSelected).x;
		var y = control(sSelected).y;
		var r = (sSelected == STICK ? sStickRadius : radiusOf(sSelected)) * 1.22;
		g.lineStyle(Math.max(2, r * 0.05), 0xFFD34A, 1);
		g.drawCircle(x, y, r);
	}

	static function radiusOf(slot:Int):Float {
		if (slot == REVIVE) {
			var spot = reviveSpot();
			return spot == null ? 0 : spot[2];
		}
		var entry = sLayout == null ? null : sLayout.get(slot);
		return sDefaultR[slot] * (entry == null ? 1 : entry.s);
	}

	static function startDrag(id:Int, e:TouchEvent):Void {
		select(id);
		sDragTouch = e.touchPointID;
		var x = control(id).x;
		var y = control(id).y;
		sDragDX = e.stageX - x;
		sDragDY = e.stageY - y;
	}

	static function drag(e:TouchEvent):Void {
		var entry = saved(sSelected);
		var w = sStage.stageWidth;
		var h = sStage.stageHeight;
		entry.x = Math.max(0, Math.min(1, (e.stageX - sDragDX) / w));
		entry.y = Math.max(0, Math.min(1, (e.stageY - sDragDY) / h));
		apply(sSelected);
		drawSelection();
	}

	/**
	 * Shows a square art picture (stick base, knob) of radius r as the holder's first child, with an
	 * invisible circle for touches; false without the art (the drawn look is used then).
	 */
	static function showArt(holder:Sprite, g:Graphics, name:String, r:Float):Bool {
		var art = style == 0 ? UiArt.get(name) : null;
		var picture:flash.display.Bitmap = cast holder.getChildByName("art");
		if (art == null) {
			if (picture != null) holder.removeChild(picture);
			return false;
		}
		if (picture == null) {
			picture = new flash.display.Bitmap(art, flash.display.PixelSnapping.NEVER, true);
			picture.name = "art";
			holder.addChildAt(picture, 0);
		}
		var scale = r * 2 / art.width;
		picture.scaleX = picture.scaleY = scale;
		picture.x = picture.y = -r;
		g.beginFill(0, 0.004);
		g.drawCircle(0, 0, r);
		g.endFill();
		return true;
	}

	static function drawStick(g:Graphics, r:Float):Void {
		g.clear();
		if (showArt(sStick, g, "stick_base", r)) return;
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
		if (showArt(sKnob, g, "stick_knob", r)) return;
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
		// Something took the controls off the screen (seen after switching apps): put them back
		if (sRoot.parent == null && sStage != null) {
			trace("touch controls: were off the screen, put back");
			sStage.addChild(sRoot);
			sLayoutWidth = -1;
		}
		var parent = sRoot.parent;
		if (parent != null) {
			// Stay above what the game added since, under the mods' layer and the FPS readout
			// (over both while the layout editor is open, so every button can be grabbed)
			var top = parent.numChildren - 1;
			if (FpsCounter.layer != null && FpsCounter.layer.parent == parent) top--;
			var mods = parent.getChildByName("ModOverlay");
			if (mods != null && !sEditing) {
				if (parent.getChildIndex(mods) != top) parent.setChildIndex(mods, top);
				top--;
			}
			if (sAbove != null && sAbove.parent == parent) top--;
			if (parent.getChildIndex(sRoot) != top) parent.setChildIndex(sRoot, top);
		}
		followView();
		watchChat();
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
		if (sEditing) {
			startDrag(STICK, e);
			return;
		}
		sStickTouch = e.touchPointID;
		moveStick(e.stageX, e.stageY);
	}

	static function onButtonBegin(e:TouchEvent):Void {
		e.stopPropagation();
		var button:Button = cast e.currentTarget;
		if (sEditing) {
			startDrag(button.slot, e);
			return;
		}
		sTouchActions.set(e.touchPointID, button.slot);
		button.setPressed(true);
		hold(ACTIONS[button.slot], "touch:" + e.touchPointID);
	}

	static function onTouchMove(e:TouchEvent):Void {
		if (sEditing) {
			if (e.touchPointID == sSliderTouch) slideTo(e.stageX);
			else if (e.touchPointID == sDragTouch && sSelected >= 0) drag(e);
			return;
		}
		if (e.touchPointID == sStickTouch) moveStick(e.stageX, e.stageY);
	}

	static function onTouchEnd(e:TouchEvent):Void {
		if (e.touchPointID == sDragTouch || e.touchPointID == sSliderTouch) {
			sDragTouch = -1;
			sSliderTouch = -1;
			saveLayout();
		}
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

	public var radius(get, never):Float;

	function get_radius():Float {
		return mRadius;
	}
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
	var mGlow:Sprite;
	var mGlowHalo:Shape;
	var mGlowRays:Shape;
	var mGlowSparks:Shape;
	var mBurst:Shape;
	var mBurstStart:Float = -1;
	var mWasReady = false;
	var mFrame:flash.display.Bitmap;
	var mFlame:flash.display.Bitmap;
	var mTimer:TextField;
	var mTimerShadow:TextField;
	var mTimerText:String = "";

	public function new(slot:Int) {
		super();
		this.slot = slot;
		// One cached picture per button instead of ~6 shapes, bitmaps and texts drawn every frame (each its own
		// draw and shader switch: 17% of the game's main thread in a dungeon). Redrawn only when a part changes.
		cacheAsBitmap = true;
		mFace = new Shape();
		mIconHolder = new Sprite();
		mIconHolder.mouseEnabled = mIconHolder.mouseChildren = false;
		// No stencil mask (one per button per frame): weapon icons are clipped to the circle once (UiArt.clipCircle),
		// and the Buster's fist sits inside its circle
		mIconMask = new Shape();
		// Touch area: drawn with alpha 0, so it takes touches but is never rendered
		mHit = new Shape();
		mHit.alpha = 0;
		addChild(mHit);
		mSweep = new Shape();
		mLabel = text(0xF6E7C1);
		mCount = text(0xFFFFFF);
		mFrame = new flash.display.Bitmap(null, flash.display.PixelSnapping.NEVER, true);
		addChild(mFrame);
		addChild(mFace);
		addChild(mIconHolder);
		addChild(mSweep);
		addChild(mLabel);
		// Reload countdown over the sweep: white with a dark shadow, readable on any icon
		mTimerShadow = text(0x000000);
		mTimer = text(0xFFFFFF);
		mTimerShadow.alpha = 0.85;
		addChild(mTimerShadow);
		addChild(mTimer);
		addChild(mCount);
		mHint = new Sprite();
		mHint.mouseEnabled = mHint.mouseChildren = false;
		addChild(mHint);
		if (slot == TouchControlsBuster.ID) {
			// Full charge: a breathing blurred halo, rotating light rays and orbiting sparks behind the
			// button, and a burst ring the moment it fills (drawn once; animated by tick()).
			mGlow = new Sprite();
			mGlow.mouseEnabled = mGlow.mouseChildren = false;
			mGlow.visible = false;
			mGlowRays = new Shape();
			mGlowHalo = new Shape();
			mGlowSparks = new Shape();
			mGlow.addChild(mGlowRays);
			mGlow.addChild(mGlowHalo);
			var flame = UiArt.get("buster_glow");
			if (flame != null) {
				// The painted flame ring, turning around the button
				mFlame = new flash.display.Bitmap(flame, flash.display.PixelSnapping.NEVER, true);
				var turn = new Sprite();
				turn.addChild(mFlame);
				mGlow.addChild(turn);
			}
			mGlow.addChild(mGlowSparks);
			addChildAt(mGlow, 0);
			mBurst = new Shape();
			mBurst.visible = false;
			addChild(mBurst);
		}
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
		var r = Math.max(9, mRadius * (slot == 0 ? 0.24 : slot >= 3 && slot < TouchControlsBuster.ID ? 0.4 : 0.3));
		var isKey = StringTools.startsWith(mHintText, "key:");
		var badge = isKey ? null : TouchControls.padArt(mHintText);
		if (badge != null) {
			var picture = new flash.display.Bitmap(badge, flash.display.PixelSnapping.NEVER, true);
			// Round badges are the full square; the shoulder and trigger pills are wider than tall
			var pill = mHintText.length == 2 && mHintText.charAt(0) != "D";
			var scale = (pill ? r * 2.9 : r * 2.3) / badge.width;
			picture.scaleX = picture.scaleY = scale;
			picture.x = picture.y = -badge.width * scale / 2;
			// A faint golden glow just around the badge (drawn rings: cheaper than a filter)
			var half = badge.width * scale / 2;
			var tall = pill ? half * 0.7 : half;
			var hg = mHint.graphics;
			for (i in 0...4) {
				var grow = half * (0.04 + i * 0.05);
				hg.beginFill(0xFFD34A, 0.2 - i * 0.045);
				if (pill) hg.drawRoundRect(-half - grow, -tall - grow, (half + grow) * 2, (tall + grow) * 2, (tall + grow) * 2, (tall + grow) * 2)
				else hg.drawCircle(0, 0, half * 0.92 + grow);
				hg.endFill();
			}
			mHint.addChild(picture);
			mHint.x = -mRadius * 0.74;
			mHint.y = mRadius * 0.74;
			return;
		}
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
		var label = isKey ? mHintText.substr(4) : mHintText;
		if (isKey) {
			// A keycap: dark brown with a gold edge, like the frames
			g.clear();
			g.lineStyle(Math.max(1, r * 0.14), 0x2A1406, 1);
			g.beginFill(0x5A3418, 1);
		}
		var wide = Math.max(2.0, label.length * 0.9 + 0.6);
		if (label.length > 1) g.drawRoundRect(-r * wide / 2, -r * 0.85, r * wide, r * 1.7, r * 0.7, r * 0.7) else g.drawCircle(0, 0, r);
		g.endFill();
		var field = new TextField();
		field.selectable = false;
		field.mouseEnabled = false;
		field.autoSize = TextFieldAutoSize.CENTER;
		GameFont.style(field, true, r * (label.length > 1 ? 0.95 : 1.2), isKey ? 0xF6E7C1 : 0xFFFFFF);
		field.text = label.toUpperCase();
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
		GameFont.style(field, true, 20, color);
		return field;
	}

	var mHit:Shape;
	var mIconSource:flash.display.BitmapData;

	public function build(radius:Float):Void {
		mRadius = radius;
		var hit = mHit.graphics;
		hit.clear();
		hit.beginFill(0, 1);
		hit.drawCircle(0, 0, radius);
		hit.endFill();
		drawFace();
		var g = mIconMask.graphics;
		g.clear();
		g.beginFill(0);
		g.drawCircle(0, 0, innerRadius());
		g.endFill();
		fitIcon();
		drawHint();
		var size = Std.int(Math.max(12, radius * 0.42));
		GameFont.style(mCount, false, size, 0xFFFFFF);
		GameFont.style(mLabel, true, Math.max(12, radius * (slot == TouchControlsBuster.ID ? 0.36 : 0.5)), 0xF6E7C1);
		if (mIcon == null && slot != TouchControlsBuster.ID) mLabel.text = ["J", "K", "L", "1", "2"][slot];
		layoutTexts();
	}

	/** The painted frame for this button and state, or null when the art is not there. */
	function frameName():String {
		if (TouchControls.style != 0) return null;
		if (slot == TouchControlsBuster.ID) return mPressed && UiArt.get("buster_frame_pressed") != null ? "buster_frame_pressed" : "buster_frame";
		if (slot >= 3) return mPressed && UiArt.get("frame_wood_pressed") != null ? "frame_wood_pressed" : "frame_wood";
		return mPressed ? "frame_pressed" : "frame";
	}

	/** How far the frame's dark middle reaches, as part of the frame's own radius (measured on the art). */
	static function frameInner(name:String):Float {
		return switch (name) {
			case "frame_pressed": 0.73;
			case "buster_frame": 0.69;
			case "buster_frame_pressed": 0.69;
			case "frame_wood_pressed": 0.70;
			case "frame_wood": 0.68;
			default: 0.67;
		}
	}

	/** The painted frame's radius: a bit over the button's, so its dark middle holds the icon. */
	static inline final FRAME_OUT = 1.12;

	var mCoolingShown = false;

	/** Where the frame's dark middle ends (its inner outline), for the reload sweep. **/
	function sweepRadius():Float {
		var name = frameName();
		if (name != null && UiArt.get(name) != null) return mRadius * FRAME_OUT * (frameInner(name) + 0.02);
		return mRadius * 0.8;
	}

	function innerRadius():Float {
		var name = frameName();
		if (name != null && UiArt.get(name) != null) return mRadius * FRAME_OUT * frameInner(name) * 0.98;
		return mRadius * 0.8;
	}

	/** Shows the painted frame; false when the art is missing (the drawn look is used then). */
	function showFrame():Bool {
		var name = frameName();
		var art = name == null ? null : UiArt.get(name);
		// Reloading: the whole rim turns grey until the weapon is ready again
		if (art != null && mCooldownEnd > 0) art = UiArt.grey(name, frameInner(name));
		// The Buster while charging: rim and background grey (its orange fill and icon keep their colour)
		if (art != null && slot == TouchControlsBuster.ID && !mReady) art = UiArt.grey(name, 0, name + ":all");
		mCoolingShown = mCooldownEnd > 0;
		// The controller badge greys with the rim while reloading
		mHint.transform.colorTransform = mCoolingShown ? new flash.geom.ColorTransform(0.3, 0.3, 0.3, 1, 80, 80, 80) : new flash.geom.ColorTransform();
		mFrame.visible = art != null;
		if (art == null) return false;
		mFrame.bitmapData = art;
		mFrame.smoothing = true;
		var scale = mRadius * FRAME_OUT * 2 / art.width;
		mFrame.scaleX = mFrame.scaleY = scale;
		mFrame.x = mFrame.y = -art.width * scale / 2;
		// The wood and Buster frames have no pressed picture: darken them instead
		var dark = mPressed && name.indexOf("pressed") < 0;
		mFrame.transform.colorTransform = dark ? new flash.geom.ColorTransform(0.8, 0.8, 0.8) : new flash.geom.ColorTransform();
		return true;
	}

	function drawFace():Void {
		if (showFrame()) {
			var g = mFace.graphics;
			g.clear();
			// (touches: mHit)
			if (slot == TouchControlsBuster.ID) drawCharge(g, innerRadius());
			// The icon's mask only changes with the size
			if (mMaskRadius != innerRadius()) {
				mMaskRadius = innerRadius();
				var mask = mIconMask.graphics;
				mask.clear();
				mask.beginFill(0);
				mask.drawCircle(0, 0, mMaskRadius);
				mask.endFill();
			}
			if (slot == TouchControlsBuster.ID && mGlow != null) drawGlow(mRadius);
			return;
		}
		if (slot == TouchControlsBuster.ID) {
			drawBusterFace();
			return;
		}
		if (TouchControls.style > 0) {
			var g = mFace.graphics;
			g.clear();
			drawRim(g, mRadius, mPressed);
			return;
		}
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

	/**
	 * The Buster button in the HUD Buster bar's look: gold rim, dark brown frame and empty part, and
	 * the bar's orange filling the button from the bottom as the charge grows.
	 */
	/**
	 * A test look's rim and background (TouchControls.style); returns the inner radius left for the
	 * icon or the Buster's fill. Flat shapes only.
	 */
	function drawRim(g:Graphics, r:Float, pressed:Bool):Float {
		switch (TouchControls.style) {
			case 1: // cartoon sticker: thick dark outline, warm disc, light crescent on top
				g.beginFill(0x1C1208, 1);
				g.drawCircle(0, 0, r);
				g.endFill();
				g.beginFill(pressed ? 0xE0923A : 0xC97B2A, 1);
				g.drawCircle(0, 0, r * 0.88);
				g.endFill();
				g.beginFill(0xF2B45C, 0.85);
				g.drawEllipse(-r * 0.62, -r * 0.8, r * 1.24, r * 0.5);
				g.endFill();
				return r * 0.88;
			case 2: // skill ring: dark see-through disc, gold ring, faint inner ring
				g.beginFill(0x0E1420, pressed ? 0.85 : 0.7);
				g.drawCircle(0, 0, r);
				g.endFill();
				g.lineStyle(r * 0.075, 0xC9A24A, 1);
				g.drawCircle(0, 0, r * 0.96);
				g.lineStyle(r * 0.03, 0xC9A24A, 0.35);
				g.drawCircle(0, 0, r * 0.84);
				g.lineStyle();
				return r * 0.9;
			case 3: // glass: white tint, thin white ring
				g.beginFill(0xFFFFFF, pressed ? 0.26 : 0.14);
				g.drawCircle(0, 0, r);
				g.endFill();
				g.lineStyle(Math.max(1.5, r * 0.04), 0xFFFFFF, 0.75);
				g.drawCircle(0, 0, r * 0.98);
				g.lineStyle();
				return r * 0.95;
			default: // ornate: bronze, gold band, dark well, four studs
				g.beginFill(0x6B4A22, 1);
				g.drawCircle(0, 0, r);
				g.endFill();
				g.beginFill(pressed ? 0xE8C060 : 0xC9A24A, 1);
				g.drawCircle(0, 0, r * 0.93);
				g.endFill();
				g.beginFill(0x1A110A, 0.95);
				g.drawCircle(0, 0, r * 0.84);
				g.endFill();
				g.beginFill(0xC9A24A, 1);
				for (i in 0...4) {
					var a = Math.PI / 2 * i - Math.PI / 2;
					g.drawCircle(Math.cos(a) * r * 1.02, Math.sin(a) * r * 1.02, r * 0.08);
				}
				g.endFill();
				return r * 0.84;
		}
	}

	function drawBusterFace():Void {
		var r = mRadius;
		var g = mFace.graphics;
		g.clear();
		var m = new Matrix();
		var inner = r * 0.82;
		if (TouchControls.style > 0) {
			inner = drawRim(g, r, mPressed);
			g.beginFill(0x2A160A, TouchControls.style == 3 ? 0.35 : 0.9);
			g.drawCircle(0, 0, inner);
			g.endFill();
		} else {
		m.createGradientBox(r * 2, r * 2, Math.PI / 2, -r, -r);
		g.beginGradientFill(GradientType.LINEAR, mPressed ? [0xFFF0A0, 0xD89A2A] : [0xF7D774, 0xC98E1E], [1, 1], [0, 255], m);
		g.drawCircle(0, 0, r);
		g.drawCircle(0, 0, r * 0.9);
		g.endFill();
		g.beginFill(0x4A2612, 1);
		g.drawCircle(0, 0, r * 0.9);
		g.drawCircle(0, 0, r * 0.82);
		g.endFill();
		g.beginFill(0x3A1E0E, 0.92);
		g.drawCircle(0, 0, inner);
		g.endFill();
		}
		drawCharge(g, inner);
		if (mGlow != null) drawGlow(r);
	}

	/** The Buster bar's orange, filling the button's middle from the bottom as the charge grows. */
	function drawCharge(g:Graphics, inner:Float):Void {
		var r = mRadius;
		var m = new Matrix();
		var charge = Math.max(0, Math.min(1, mCharge));
		if (charge > 0) {
			// The part of the inner circle below the liquid line
			var top = inner - 2 * inner * charge;
			var half = Math.acos(Math.max(-1, Math.min(1, top / inner)));
			m.createGradientBox(inner * 2, inner * 2, -Math.PI / 2, -inner, -inner);
			g.beginGradientFill(GradientType.LINEAR, [0xE8580A, 0xFF8A1C, 0xFFC046], [1, 1, 1], [0, 150, 255], m);
			var steps = Std.int(Math.max(6, 48 * half / Math.PI));
			for (i in 0...steps + 1) {
				// From the line's right end, around the bottom, to its left end
				var a = Math.PI / 2 - half + 2 * half * i / steps;
				var x = Math.cos(a) * inner;
				var y = Math.sin(a) * inner;
				if (i == 0) g.moveTo(x, y) else g.lineTo(x, y);
			}
			g.endFill();
			if (charge < 1) {
				// The bright edge on top of the orange, as the bar's leading edge
				var w = Math.sin(half) * inner;
				g.lineStyle(Math.max(1, r * 0.04), 0xFFE08A, 0.9);
				g.moveTo(-w, top);
				g.lineTo(w, top);
				g.lineStyle();
			}
		}
	}

	var mGlowRadius:Float = -1;

	var mMaskRadius:Float = -1;

	var mChargeRadius:Float = -1;

	/** The cooldown sweep's last drawn step (of SWEEP_STEPS), so it is drawn only when it moves. */
	var mSweepStep:Int = -1;

	static inline final SWEEP_STEPS = 60;

	/** The glow parts, drawn once per size; full charge shows them and tick() animates them. */
	function drawGlow(r:Float):Void {
		if (mGlowRadius != r) {
			mGlowRadius = r;
			var g = mGlowHalo.graphics;
			g.clear();
			var edge = mFrame.visible ? r * FRAME_OUT : r * 1.02;
			g.lineStyle(r * 0.16, 0xFFA21F, 1);
			g.drawCircle(0, 0, edge);
			g.lineStyle();
			mGlowHalo.filters = [new flash.filters.GlowFilter(0xFF8A1C, 1, r * 0.5, r * 0.5, 2.2, 2)];
			g = mGlowRays.graphics;
			g.clear();
			var rays = 12;
			for (i in 0...rays) {
				var a = 2 * Math.PI * i / rays;
				var w = Math.PI / rays * 0.45;
				g.beginFill(0xFFC046, 0.32);
				g.moveTo(Math.cos(a - w) * r * 0.8, Math.sin(a - w) * r * 0.8);
				g.lineTo(Math.cos(a) * r * 1.75, Math.sin(a) * r * 1.75);
				g.lineTo(Math.cos(a + w) * r * 0.8, Math.sin(a + w) * r * 0.8);
				g.endFill();
			}
			g = mGlowSparks.graphics;
			g.clear();
			for (i in 0...6) {
				var a = 2 * Math.PI * i / 6 + 0.3;
				var d = r * (1.12 + (i % 2) * 0.12);
				g.beginFill(i % 2 == 0 ? 0xFFF2B0 : 0xFFC046, 1);
				g.drawCircle(Math.cos(a) * d, Math.sin(a) * d, r * (i % 2 == 0 ? 0.055 : 0.04));
				g.endFill();
			}
			if (mFlame != null) {
				// Only the painted flame ring: a bitmap turning on the GPU is nearly free, while the
				// blurred halo, rays and sparks were redrawn (and the halo re-blurred) every frame
				mGlowHalo.filters = null;
				mGlowHalo.graphics.clear();
				mGlowRays.graphics.clear();
				mGlowSparks.graphics.clear();
				// Its clear middle (about 0.6 of its radius) tucked just under the frame's rim: a slim ring
				var size = edge / 0.74 * 2;
				var scale = size / mFlame.bitmapData.width;
				mFlame.scaleX = mFlame.scaleY = scale;
				mFlame.x = mFlame.y = -mFlame.bitmapData.width * scale / 2;
			}
			g = mBurst.graphics;
			g.clear();
			g.lineStyle(r * 0.1, 0xFFE08A, 1);
			g.drawCircle(0, 0, edge);
			g.lineStyle();
		}
		mGlow.visible = mReady;
		if (mReady && !mWasReady) mBurstStart = haxe.Timer.stamp();
		mWasReady = mReady;
	}

	/** Full charge: the halo breathes, rays turn, sparks orbit, the fist pulses; the burst ring expands once. */
	function animateGlow():Void {
		var now = haxe.Timer.stamp();
		if (mGlow.visible && mFlame != null) {
			var beat = 0.5 + 0.5 * Math.sin(now * 4.5);
			var turn = mFlame.parent;
			turn.rotation = (now * 70) % 360;
			turn.scaleX = turn.scaleY = 0.97 + 0.05 * beat;
			turn.alpha = 0.75 + 0.25 * beat;
			if (mIcon != null) mIconHolder.scaleX = mIconHolder.scaleY = 1 + 0.05 * beat;
		} else if (mGlow.visible) {
			var beat = 0.5 + 0.5 * Math.sin(now * 4.5);
			mGlowHalo.alpha = 0.55 + 0.45 * beat;
			mGlowHalo.scaleX = mGlowHalo.scaleY = 1 + 0.05 * beat;
			mGlowRays.rotation = (now * 25) % 360;
			mGlowRays.alpha = 0.6 + 0.4 * beat;
			mGlowSparks.rotation = -(now * 60) % 360;
			if (mFlame != null) {
				var turn = mFlame.parent;
				turn.rotation = (now * 70) % 360;
				turn.scaleX = turn.scaleY = 0.97 + 0.06 * beat;
				turn.alpha = 0.75 + 0.25 * beat;
			}
			if (mIcon != null) {
				var pulse = 1 + 0.06 * beat;
				mIconHolder.scaleX = mIconHolder.scaleY = pulse;
			}
		} else if (mIconHolder.scaleX != 1) {
			mIconHolder.scaleX = mIconHolder.scaleY = 1;
		}
		if (mBurstStart >= 0) {
			var t = (now - mBurstStart) / 0.6;
			if (t >= 1) {
				mBurstStart = -1;
				mBurst.visible = false;
			} else {
				mBurst.visible = true;
				mBurst.scaleX = mBurst.scaleY = 1 + t * 0.9;
				mBurst.alpha = 1 - t;
			}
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
		if (mIconGrey != null) {
			mIconHolder.removeChild(mIconGrey);
			mIconGrey = null;
		}
		mIconSource = bitmap;
		if (bitmap != null) {
			mIcon = new flash.display.Bitmap(bitmap, flash.display.PixelSnapping.NEVER, true);
			if (slot == TouchControlsBuster.ID) {
				// The Buster's fist: a grey copy under it, the colour shown only below the charge line
				mIconGrey = new flash.display.Bitmap(UiArt.greyCopy(bitmap), flash.display.PixelSnapping.NEVER, true);
				mIconHolder.addChild(mIconGrey);
			}
			mIconHolder.addChild(mIcon);
		}
		mLabel.text = mIcon == null && slot < TouchControlsBuster.ID ? ["J", "K", "L", "1", "2"][slot] : (slot == TouchControlsBuster.ID ? mLabel.text : "");
		fitIcon();
		layoutTexts();
	}

	function fitIcon():Void {
		if (mIcon == null || mRadius <= 0) return;
		var side = mIcon.bitmapData.width;
		if (slot == TouchControlsBuster.ID) {
			// The Buster's fist, centred over its charge fill
			var scale = (mRadius * 1.25) / side;
			mIcon.scaleX = mIcon.scaleY = scale;
			mIcon.x = mIcon.y = -side * scale / 2;
			if (mIconGrey != null) {
				mIconGrey.scaleX = mIconGrey.scaleY = scale;
				mIconGrey.x = mIconGrey.y = -side * scale / 2;
			}
			mIconCut = -1;
			colourToCharge();
			return;
		}
		var scale = (mRadius * 1.6) / side;
		mIcon.scaleX = mIcon.scaleY = scale;
		mIcon.x = mIcon.y = -side * scale / 2;
		// The icon cut to the button's inner circle, as the mask did
		if (mIconSource != null) {
			mIcon.bitmapData = UiArt.clipCircle(mIconSource, innerRadius() / scale);
			mIcon.smoothing = true;
		}
	}

	var mIconGrey:flash.display.Bitmap;
	var mIconCut = -1.;

	/** The Buster's fist in colour up to the charge fill's line (the same line drawCharge draws), grey above it. **/
	function colourToCharge():Void {
		if (mIcon == null || mIconGrey == null || mRadius <= 0) return;
		var side = mIcon.bitmapData.width;
		var scale = mIcon.scaleX;
		var full = mReady || mCharge >= 1;
		mIconGrey.visible = !full;
		// The fill's top edge in the button (drawCharge: inner - 2 * inner * charge), in the picture's pixels
		var inner = innerRadius();
		var line = inner - 2 * inner * Math.max(0, Math.min(1, mCharge));
		var cut = full ? 0. : Math.max(0, Math.min(side, (line + side * scale / 2) / scale));
		if (cut == mIconCut) return;
		mIconCut = cut;
		if (cut <= 0) {
			mIcon.scrollRect = null;
			mIcon.y = -side * scale / 2;
			mIcon.visible = true;
			return;
		}
		mIcon.visible = cut < side;
		mIcon.scrollRect = new flash.geom.Rectangle(0, cut, side, side - cut);
		mIcon.y = -side * scale / 2 + cut * scale;
	}

	public function setCount(count:Int):Void {
		mCount.text = count >= 0 ? "X" + count : "";
		layoutTexts();
	}

	public function setDisabled(disabled:Bool):Void {
		mIconHolder.alpha = disabled ? 0.35 : 1;
	}

	public function setCharge(charge:Float, ready:Bool):Void {
		// Whole percent steps: the fill is vector art drawn on the CPU, so not again every frame
		charge = Math.round(charge * 100) / 100;
		if (charge == mCharge && ready == mReady && mRadius == mChargeRadius) return;
		mChargeRadius = mRadius;
		mCharge = charge;
		mReady = ready;
		mLabel.text = "";
		if (mRadius > 0) drawFace();
		colourToCharge();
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
		mSweepStep = -1;
	}

	public function stopCooldown():Void {
		mCooldownEnd = 0;
		mSweepStep = -1;
		mSweep.graphics.clear();
		showTimer("");
	}

	function showTimer(value:String):Void {
		if (value == mTimerText) return;
		mTimerText = value;
		var size = Std.int(Math.max(12, mRadius * (slot >= 3 && slot < TouchControlsBuster.ID ? 0.6 : 0.55)));
		for (field in [mTimerShadow, mTimer]) {
			GameFont.style(field, true, size, field == mTimer ? 0xFFFFFF : 0x000000);
			field.text = value;
			field.x = -field.width / 2;
			field.y = -field.height / 2;
		}
		// The game's text look: a thick dark outline instead of a shadow
		mTimerShadow.visible = false;
		if (mTimer.filters == null || mTimer.filters.length == 0)
			mTimer.filters = [new flash.filters.GlowFilter(0x1A0A02, 1, Math.max(3, size * 0.16), Math.max(3, size * 0.16), 12, 1)];
	}

	public function tick():Void {
		if (mGlow != null) {
			// The Buster's full-charge glow moves every frame: no cache while it shows
			var animating = mGlow.visible || mBurstStart >= 0;
			if (cacheAsBitmap == animating) cacheAsBitmap = !animating;
			animateGlow();
		}
		// Rim grey while reloading, gold again once ready
		if (mRadius > 0 && mCoolingShown != (mCooldownEnd > 0 && mCooldownEnd > haxe.Timer.stamp())) {
			if (mCooldownEnd <= haxe.Timer.stamp()) {
				mCooldownEnd = 0;
				mSweep.graphics.clear();
				showTimer("");
			}
			drawFace();
		}
		if (mCooldownEnd <= 0) return;
		var left = mCooldownEnd - haxe.Timer.stamp();
		var g = mSweep.graphics;
		if (left <= 0) {
			g.clear();
			mSweepStep = -1;
			mCooldownEnd = 0;
			showTimer("");
			return;
		}
		// Seconds left with tenths: 3.4
		var tenths = Std.int(Math.ceil(left * 10));
		showTimer(Std.int(tenths / 10) + "." + (tenths % 10));
		// A dark sector over the remaining part, shrinking clockwise
		var fraction = Math.min(1, left / mCooldownLength);
		var step = Std.int(Math.ceil(fraction * SWEEP_STEPS));
		if (step == mSweepStep) return;
		mSweepStep = step;
		fraction = step / SWEEP_STEPS;
		g.clear();
		var r = sweepRadius();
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
		if (mIcon != null) return; // the game's Dungeon Buster icon is shown instead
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
/** The painted button art (assets-android/ui, packed as ui/*.png), loaded once; null when missing. **/
class UiArt {
	/**
	 * Draws a picture stretched to w x h without stretching its rounded ends: the cap (source
	 * pixels) at each side is drawn destCap wide, only the middle stretches (9-slice).
	 */
	public static function drawSliced(holder:Sprite, name:String, x:Float, y:Float, w:Float, h:Float, cap:Int, destCap:Float):Bool {
		// As bitmaps under the holder's other children (bitmap fills drew cut off on Android)
		var i = holder.numChildren;
		while (i-- > 0) if (holder.getChildAt(i).name == "slice") holder.removeChildAt(i);
		var art = get(name);
		if (art == null) return false;
		var parts = slices(name, art, cap);
		var dc = Math.min(destCap, Math.min(w, h) / 2);
		var dx = [x, x + dc, x + w - dc, x + w];
		var dy = [y, y + dc, y + h - dc, y + h];
		var index = 0;
		for (column in 0...3) for (row in 0...3) {
			var part = parts[row * 3 + column];
			var dw = dx[column + 1] - dx[column];
			var dh = dy[row + 1] - dy[row];
			if (part == null || dw <= 0 || dh <= 0) continue;
			var picture = new flash.display.Bitmap(part, flash.display.PixelSnapping.NEVER, true);
			picture.name = "slice";
			picture.x = dx[column];
			picture.y = dy[row];
			picture.scaleX = dw / part.width;
			picture.scaleY = dh / part.height;
			holder.addChildAt(picture, index++);
		}
		return true;
	}

	static var sSlices = new Map<String, Array<flash.display.BitmapData>>();

	/** The 9 pieces of a picture cut cap pixels in from each side, made once. **/
	static function slices(name:String, art:flash.display.BitmapData, cap:Int):Array<flash.display.BitmapData> {
		var key = name + "/" + cap;
		var parts = sSlices.get(key);
		if (parts != null) return parts;
		parts = [];
		var xs = [0, cap, art.width - cap, art.width];
		var ys = [0, cap, art.height - cap, art.height];
		for (row in 0...3) for (column in 0...3) {
			var w = xs[column + 1] - xs[column];
			var h = ys[row + 1] - ys[row];
			if (w <= 0 || h <= 0) {
				parts.push(null);
				continue;
			}
			var part = new flash.display.BitmapData(w, h, true, 0);
			part.copyPixels(art, new flash.geom.Rectangle(xs[column], ys[row], w, h), new flash.geom.Point());
			parts.push(part);
		}
		sSlices.set(key, parts);
		return parts;
	}

	/** A painted pill button (ui_button / ui_button_dark) under the holder's label; false without the art. **/
	public static function drawButton(holder:Sprite, primary:Bool, w:Float, h:Float):Bool {
		var name = primary ? "ui_button" : "ui_button_dark";
		var art = get(name);
		if (art == null) return false;
		return drawSliced(holder, name, 0, 0, w, h, Std.int(art.height / 2) - 1, h / 2);
	}

	static var sLoaded = new Map<String, flash.display.BitmapData>();
	static var sMissing = new Map<String, Int>();

	static var sGrey = new Map<String, flash.display.BitmapData>();

	/** The same art with its rim grey and its middle kept (made once), for a reloading button. **/
	static var sGreyCopies:Map<flash.display.BitmapData, flash.display.BitmapData> = new Map();
	static var sClipped:Map<flash.display.BitmapData, Map<Int, flash.display.BitmapData>> = new Map();
	static var sClippedCount = 0;

	/** A copy of a square picture cut to a centred circle of radius r (its pixels), soft 1 px edge; kept per picture. **/
	public static function clipCircle(art:flash.display.BitmapData, r:Float):flash.display.BitmapData {
		var key = Math.round(r);
		var sizes = sClipped.get(art);
		var known = sizes == null ? null : sizes.get(key);
		if (known != null) return known;
		// Weapon icons change with the weapons: the cache is dropped now and then (copies in use stay alive)
		if (sClippedCount > 48) {
			sClipped = new Map();
			sClippedCount = 0;
			sizes = null;
		}
		if (sizes == null) {
			sizes = new Map();
			sClipped.set(art, sizes);
		}
		var data = art.clone();
		var cx = data.width / 2;
		var cy = data.height / 2;
		data.lock();
		for (y in 0...data.height) for (x in 0...data.width) {
			var dx = x + 0.5 - cx;
			var dy = y + 0.5 - cy;
			var d = Math.sqrt(dx * dx + dy * dy) - r;
			if (d <= -0.5) continue;
			var c:Int = data.getPixel32(x, y);
			var a = (c >>> 24) & 0xFF;
			if (a == 0) continue;
			var keep = d >= 0.5 ? 0.0 : 0.5 - d;
			data.setPixel32(x, y, (Std.int(a * keep) << 24) | (c & 0xFFFFFF));
		}
		data.unlock();
		sizes.set(key, data);
		sClippedCount++;
		return data;
	}

	/** A grey copy of a picture (luminance, as grey()), made once per picture. **/
	public static function greyCopy(art:flash.display.BitmapData):flash.display.BitmapData {
		var grey = sGreyCopies.get(art);
		if (grey != null) return grey;
		grey = art.clone();
		grey.lock();
		for (y in 0...grey.height) for (x in 0...grey.width) {
			var c:Int = grey.getPixel32(x, y);
			var a = (c >>> 24) & 0xFF;
			if (a == 0) continue;
			var l = Std.int(((c >> 16) & 0xFF) * 0.3 + ((c >> 8) & 0xFF) * 0.59 + (c & 0xFF) * 0.11);
			grey.setPixel32(x, y, (a << 24) | (l << 16) | (l << 8) | l);
		}
		grey.unlock();
		sGreyCopies.set(art, grey);
		return grey;
	}

	public static function grey(name:String, inner:Float, ?key:String):flash.display.BitmapData {
		if (key == null) key = name;
		var grey = sGrey.get(key);
		if (grey != null) return grey;
		var art = get(name);
		if (art == null) return null;
		grey = art.clone();
		// Luminance, a little darker, as the game greys unusable things (done once, 256 x 256)
		grey.lock();
		var half = grey.width / 2;
		// The middle stays as it is, up to the inner outline (which turns grey with the rim)
		var keep = half * inner * 0.97;
		for (y in 0...grey.height) for (x in 0...grey.width) {
			var dx = x + 0.5 - half;
			var dy = y + 0.5 - half;
			if (dx * dx + dy * dy < keep * keep) continue;
			var c:Int = grey.getPixel32(x, y);
			var a = (c >>> 24) & 0xFF;
			if (a == 0) continue;
			var l = Std.int(((c >> 16) & 0xFF) * 0.24 + ((c >> 8) & 0xFF) * 0.47 + (c & 0xFF) * 0.09);
			grey.setPixel32(x, y, (a << 24) | (l << 16) | (l << 8) | l);
		}
		grey.unlock();
		sGrey.set(key, grey);
		return grey;
	}

	public static function get(name:String):flash.display.BitmapData {
		var art = sLoaded.get(name);
		if (art != null || sMissing.exists(name)) return art;
		try {
			// A copy in app storage (files/ui) wins: new art can be tried without a new APK
			var file = lime.system.System.applicationStorageDirectory + "ui/" + name + ".png";
			if (sys.FileSystem.exists(file)) art = flash.display.BitmapData.fromFile(file);
		} catch (e:Dynamic) {
			art = null;
		}
		if (art == null) try {
			art = openfl.utils.Assets.getBitmapData("ui/" + name + ".png", true);
		} catch (e:Dynamic) {
			art = null;
		}
		if (art == null) {
			sMissing.set(name, 1);
			brain.logger.Logger.warn("touch controls: no ui/" + name + ".png");
		} else {
			sLoaded.set(name, art);
		}
		return art;
	}
}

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
		return drawClip(key, clip);
	}

	/** Draws a display object centred in a SIZE square, stores and saves it. **/
	public static function drawClip(key:String, clip:DisplayObject):flash.display.BitmapData {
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
