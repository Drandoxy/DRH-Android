package android;

#if android
import flash.geom.Vector3D;
import lime.system.JNI;
import lime.ui.Gamepad;
import lime.ui.GamepadAxis;
import lime.ui.GamepadButton;

/**
	Game controllers on Android, through Lime (SDL's game controller mapping), feeding the
	same actions as the touch controls (TouchControls.hold / letGo), so touch, controller and
	keyboard work at the same time.

	Layout (dungeon): left stick or d-pad moves; A, X, B are weapons 1-3 (J, K, L); Y revives an
	ally (Space); RB is the Dungeon Buster; d-pad left and right are potions 1 and 2; RT holds in
	place (aim without moving); Start opens the menu; Back opens the options. The left stick and
	d-pad up/down move.

	Only devices Android lists as game controllers count (org.drh.steam.Controllers): SDL also
	opens keyboards that have a d-pad, such as the emulator's "qwerty2". When one controller is
	chosen (ControllerStatus), only that one is used.
**/
class GamepadInput {
	static inline final DEAD_ZONE = 0.22;
	static inline final TRIGGER_DOWN = 0.55;
	static inline final TRIGGER_UP = 0.35;
	static final RELEASE_BUTTONS = [
		GamepadButton.A, GamepadButton.B, GamepadButton.X, GamepadButton.Y, GamepadButton.LEFT_SHOULDER, GamepadButton.RIGHT_SHOULDER,
		GamepadButton.START, GamepadButton.BACK, GamepadButton.DPAD_UP, GamepadButton.DPAD_DOWN, GamepadButton.DPAD_LEFT,
		GamepadButton.DPAD_RIGHT, GamepadButton.LEFT_STICK, GamepadButton.RIGHT_STICK
	];

	/** While set, the next controller button pressed goes here (the bindings screen) instead of the game. **/
	public static var capture:String->Void = null;

	/**
	 * An Android panel open over the game (controller bindings, touch layout editor): while set,
	 * the controller drives only it (d-pad or stick moves, buttons by name) and nothing reaches
	 * the game or its menus behind it.
	 */
	public static var panel(default, null):{move:Int->Int->Void, press:String->Void} = null;

	public static function setPanel(value:{move:Int->Int->Void, press:String->Void}):Void {
		panel = value;
		if (value != null) for (id in sNames.keys()) releaseAll(id);
	}

	/** The short name PadBindings uses for a button (A, LB, DL, START...), or null. **/
	public static function buttonName(button:GamepadButton):String {
		return switch (button) {
			case GamepadButton.A: "A";
			case GamepadButton.B: "B";
			case GamepadButton.X: "X";
			case GamepadButton.Y: "Y";
			case GamepadButton.LEFT_SHOULDER: "LB";
			case GamepadButton.RIGHT_SHOULDER: "RB";
			case GamepadButton.DPAD_UP: "DU";
			case GamepadButton.DPAD_DOWN: "DD";
			case GamepadButton.DPAD_LEFT: "DL";
			case GamepadButton.DPAD_RIGHT: "DR";
			case GamepadButton.LEFT_STICK: "LS";
			case GamepadButton.RIGHT_STICK: "RS";
			case GamepadButton.START: "START";
			case GamepadButton.BACK: "BACK";
			default: null;
		}
	}

	static var sStarted = false;
	static var sNames = new Map<Int, String>();
	static var sSticks = new Map<Int, {x:Float, y:Float}>();
	static var sDpads = new Map<Int, Array<Bool>>();
	static var sTriggers = new Map<String, String>();
	static var sControllers:Array<String> = [];
	static var sListedAt:Float = -1;
	static var sListMethod:Dynamic;
	static var sOthersMethod:Dynamic;
	static var sOthers:Array<String> = [];
	static var sRescanMethod:Dynamic;
	/** The Lime gamepad each id was attached from: a reconnected controller can come back under an old id. **/
	static var sPads = new Map<Int, Gamepad>();

	/** The controller chosen by name, or null for any. **/
	public static var selected(default, null):String = null;

	static var sFacade:facade.DBFacade;

	public static function start(facade:facade.DBFacade, stage:flash.display.Stage):Void {
		if (sStarted) return;
		sStarted = true;
		sFacade = facade;
		if (stage != null) stage.addEventListener(flash.events.Event.ENTER_FRAME, function(_) menuFrame());
		try {
			sListMethod = JNI.createStaticMethod("org/drh/steam/Controllers", "list", "()Ljava/lang/String;");
			sOthersMethod = JNI.createStaticMethod("org/drh/steam/Controllers", "others", "()Ljava/lang/String;");
			sRescanMethod = JNI.createStaticMethod("org/drh/steam/Controllers", "rescan", "()V");
		} catch (e:Dynamic) {
			trace("Controller list not available: " + e);
		}
		Gamepad.onConnect.add(attach);
		for (gamepad in Gamepad.devices) attach(gamepad);
	}

	/** Game controllers Android has connected (names), refreshed at most once a second. **/
	public static function controllers():Array<String> {
		var now = haxe.Timer.stamp();
		if (sListMethod != null && (sListedAt < 0 || now - sListedAt >= 1)) {
			sListedAt = now;
			try {
				var text:String = sListMethod();
				sControllers = text == null || text == "" ? [] : text.split("\n");
				var others:String = sOthersMethod();
				sOthers = others == null || others == "" ? [] : others.split("\n");
			} catch (e:Dynamic) {
				sControllers = [];
			}
		}
		return sControllers;
	}

	/** Names of the connected controllers the game is reading. **/
	public static function active():Array<String> {
		var names = [];
		for (id in sNames.keys()) if (accepts(id)) names.push(sNames.get(id));
		return names;
	}

	/** Names of all connected controllers, chosen or not (for choosing one). **/
	public static function available():Array<String> {
		controllers();
		var names = [];
		for (id in sNames.keys()) {
			var name = sNames.get(id);
			if (sOthers.indexOf(name) < 0 && names.indexOf(name) < 0) names.push(name);
		}
		return names;
	}

	public static function select(name:String):Void {
		selected = name;
		for (id in sNames.keys()) if (!accepts(id)) releaseAll(id);
	}

	/** Lets go of every input and asks Android/SDL to look for controllers again. **/
	public static function reconnect():Void {
		for (id in sNames.keys()) releaseAll(id);
		sListedAt = -1;
		if (sRescanMethod != null) {
			try {
				sRescanMethod();
			} catch (e:Dynamic) {
				trace("Controller rescan failed: " + e);
			}
		}
		sync();
		// SDL adds what it found a moment later: look again then
		haxe.Timer.delay(sync, 700);
		haxe.Timer.delay(sync, 2500);
	}

	/** Drops controllers that are gone (also those whose disconnect was missed) and attaches the current ones. **/
	static function sync():Void {
		var current = new Map<Int, Gamepad>();
		for (gamepad in Gamepad.devices) current.set(gamepad.id, gamepad);
		for (id in [for (key in sNames.keys()) key]) {
			if (current.get(id) != sPads.get(id)) detach(id);
		}
		for (gamepad in current) attach(gamepad);
		trace("Controllers after reconnect: " + active().join(", "));
	}

	static function accepts(id:Int):Bool {
		var name = sNames.get(id);
		if (name == null) return false;
		if (selected != null && name != selected) return false;
		// SDL names controllers by its own mapping ("Xbox 360 Controller"), not by Android's
		// device name, so leave out the devices Android says are not controllers instead.
		controllers();
		return sOthers.indexOf(name) < 0;
	}

	static function attach(gamepad:Gamepad):Void {
		var id = gamepad.id;
		if (sPads.get(id) == gamepad) return;
		// Same id from an earlier controller whose disconnect never came through: replace it
		if (sNames.exists(id)) detach(id);
		sPads.set(id, gamepad);
		trace("Gamepad connected: " + gamepad.name + " (" + id + ")");
		sNames.set(id, gamepad.name);
		sSticks.set(id, {x: 0, y: 0});
		sDpads.set(id, [false, false, false, false]);
		// Events of a replaced controller object are ignored
		gamepad.onButtonDown.add(function(button) if (sPads.get(id) == gamepad) onButton(id, button, true));
		gamepad.onButtonUp.add(function(button) if (sPads.get(id) == gamepad) onButton(id, button, false));
		gamepad.onAxisMove.add(function(axis, value) if (sPads.get(id) == gamepad) onAxis(id, axis, value));
		gamepad.onDisconnect.add(function() if (sPads.get(id) == gamepad) detach(id));
		sListedAt = -1;
	}

	static function detach(id:Int):Void {
		trace("Gamepad disconnected: " + sNames.get(id) + " (" + id + ")");
		releaseAll(id);
		sNames.remove(id);
		sPads.remove(id);
		sDpadHeld.remove(id);
		sSticks.remove(id);
		sDpads.remove(id);
		sListedAt = -1;
	}

	static function releaseAll(id:Int):Void {
		for (button in RELEASE_BUTTONS) send(id, button, false);
		for (name in ["LT", "RT"]) {
			var key = id + ":" + name;
			var action = sTriggers.get(key);
			sTriggers.remove(key);
			if (action != null) TouchControls.letGo(action, "pad:" + key);
		}
		var stick = sSticks.get(id);
		if (stick != null) stick.x = stick.y = 0;
		var dpad = sDpads.get(id);
		if (dpad != null) for (i in 0...4) dpad[i] = false;
	}

	static function onButton(id:Int, button:GamepadButton, down:Bool):Void {
		if (down && !accepts(id)) return;
		if (down && capture != null) {
			var name = buttonName(button);
			if (name != null) {
				var take = capture;
				capture = null;
				take(name);
			}
			return;
		}
		trackDpad(id, button, down);
		if (panel != null) {
			if (down) {
				var name = buttonName(button);
				if (name != null && !StringTools.startsWith(name, "D")) panel.press(name);
			}
			return;
		}
		if (down && menuButton(button)) return;
		var dpad = sDpads.get(id);
		// Only the left stick moves the hero: d-pad directions do only what they are bound to
		send(id, button, down);
	}

	// ---- Menus: as the desktop game's Steam Input "MenuControls" set ----

	static inline final LEFT = 37;
	static inline final UP = 38;
	static inline final RIGHT = 39;
	static inline final DOWN = 40;
	static inline final SELECT = 13;
	static inline final CANCEL = 27;
	static inline final PREVIOUS_CATEGORY = 81;
	static inline final NEXT_CATEGORY = 69;
	static inline final REPEAT_DELAY = 0.4;
	static inline final REPEAT_EVERY = 0.13;
	static inline final STICK_PRESS = 0.6;

	static var sMenuDirection = 0;
	static var sMenuRepeatAt = 0.0;

	/** A menu layer is open (MenuNavigationController): the desktop game switches Steam Input to its menu set then. **/
	static function inMenu():Bool {
		try {
			var nav = sFacade != null ? sFacade.menuNavigationController : null;
			return nav != null && nav.layerDepth > 0;
		} catch (e:Dynamic) {
			return false;
		}
	}

	static function menuKey(code:Int):Void {
		try {
			sFacade.menuNavigationController.onKeyPressed(code, true);
		} catch (e:Dynamic) {
			trace("Menu navigation failed: " + e);
		}
	}

	/** In a menu, A selects, B goes back, LB/RB switch categories; the d-pad moves (menuFrame). True when used. **/
	static function menuButton(button:GamepadButton):Bool {
		if (!inMenu()) return false;
		switch (button) {
			case GamepadButton.A: menuKey(SELECT);
			case GamepadButton.B: menuKey(CANCEL);
			case GamepadButton.LEFT_SHOULDER: menuKey(PREVIOUS_CATEGORY);
			case GamepadButton.RIGHT_SHOULDER: menuKey(NEXT_CATEGORY);
			case GamepadButton.DPAD_UP, GamepadButton.DPAD_DOWN, GamepadButton.DPAD_LEFT, GamepadButton.DPAD_RIGHT: // menuFrame
			default: return false;
		}
		return true;
	}

	/** Each controller's d-pad as held: left, right, up, down. **/
	static var sDpadHeld = new Map<Int, Array<Bool>>();

	static function trackDpad(id:Int, button:GamepadButton, down:Bool):Void {
		var index = switch (button) {
			case GamepadButton.DPAD_LEFT: 0;
			case GamepadButton.DPAD_RIGHT: 1;
			case GamepadButton.DPAD_UP: 2;
			case GamepadButton.DPAD_DOWN: 3;
			default: -1;
		}
		if (index < 0) return;
		var held = sDpadHeld.get(id);
		if (held == null) {
			held = [false, false, false, false];
			sDpadHeld.set(id, held);
		}
		held[index] = down;
	}

	/** Stick or d-pad direction in a menu: one step at once, then repeating while held. **/
	static function menuFrame():Void {
		var direction = 0;
		if (panel != null || inMenu()) {
			for (id in sNames.keys()) {
				if (!accepts(id)) continue;
				var held = sDpadHeld.get(id);
				if (held != null) {
					if (held[0]) direction = LEFT;
					else if (held[1]) direction = RIGHT;
					else if (held[2]) direction = UP;
					else if (held[3]) direction = DOWN;
				}
				if (direction != 0) break;
				var stick = sSticks.get(id);
				if (stick != null) {
					if (Math.abs(stick.x) >= STICK_PRESS && Math.abs(stick.x) >= Math.abs(stick.y)) direction = stick.x < 0 ? LEFT : RIGHT;
					else if (Math.abs(stick.y) >= STICK_PRESS) direction = stick.y < 0 ? UP : DOWN;
				}
				if (direction != 0) break;
			}
		}
		var now = haxe.Timer.stamp();
		if (direction == 0) {
			sMenuDirection = 0;
		} else if (direction != sMenuDirection) {
			sMenuDirection = direction;
			sMenuRepeatAt = now + REPEAT_DELAY;
			step(direction);
		} else if (now >= sMenuRepeatAt) {
			sMenuRepeatAt = now + REPEAT_EVERY;
			step(direction);
		}
	}

	static function step(direction:Int):Void {
		if (panel == null) {
			menuKey(direction);
			return;
		}
		if (direction == LEFT) panel.move(-1, 0);
		else if (direction == RIGHT) panel.move(1, 0);
		else if (direction == UP) panel.move(0, -1);
		else panel.move(0, 1);
	}

	static function send(id:Int, button:GamepadButton, down:Bool):Void {
		var holder = "pad:" + id + ":" + Std.string(button);
		if (down) {
			var action = PadBindings.actionFor(buttonName(button));
			if (action == null) return;
			sPressedAs.set(holder, action);
			TouchControls.hold(action, holder);
		} else {
			// Let go of what the press started, even if the binding changed meanwhile
			var action = sPressedAs.get(holder);
			sPressedAs.remove(holder);
			if (action != null) TouchControls.letGo(action, holder);
		}
	}

	static var sPressedAs = new Map<String, String>();

	static function onAxis(id:Int, axis:GamepadAxis, value:Float):Void {
		if (!accepts(id)) value = 0;
		var stick = sSticks.get(id);
		switch (axis) {
			case GamepadAxis.LEFT_X: if (stick != null) stick.x = value;
			case GamepadAxis.LEFT_Y: if (stick != null) stick.y = value;
			case GamepadAxis.TRIGGER_RIGHT: trigger(id, "RT", value);
			case GamepadAxis.TRIGGER_LEFT: trigger(id, "LT", value);
			default:
		}
	}

	static var sTriggerDown = new Map<String, Bool>();

	/** Triggers work as buttons LT and RT: pressed past TRIGGER_DOWN, released under TRIGGER_UP. **/
	static function trigger(id:Int, name:String, value:Float):Void {
		var key = id + ":" + name;
		var down = sTriggerDown.exists(key);
		if (!down && value >= TRIGGER_DOWN) {
			sTriggerDown.set(key, true);
			if (capture != null) {
				var take = capture;
				capture = null;
				take(name);
				return;
			}
			if (panel != null) {
				panel.press(name);
				return;
			}
			var action = PadBindings.actionFor(name);
			if (action != null && !StringTools.startsWith(action, "move_")) {
				sTriggers.set(key, action);
				TouchControls.hold(action, "pad:" + key);
			}
		} else if (down && value <= TRIGGER_UP) {
			sTriggerDown.remove(key);
			var action = sTriggers.get(key);
			sTriggers.remove(key);
			if (action != null) TouchControls.letGo(action, "pad:" + key);
		}
	}

	/** The strongest left stick past the dead zone, else the d-pad; y up. Null when idle. **/
	public static function movement():Vector3D {
		var bestX = 0.0;
		var bestY = 0.0;
		var best = 0.0;
		for (id in sSticks.keys()) {
			if (!accepts(id)) continue;
			var stick = sSticks.get(id);
			var length = Math.sqrt(stick.x * stick.x + stick.y * stick.y);
			if (length > DEAD_ZONE && length > best) {
				best = length;
				// Rescale past the dead zone so small tilts walk slowly and full tilt runs
				var scale = Math.min(1, (length - DEAD_ZONE) / (1 - DEAD_ZONE)) / length;
				bestX = stick.x * scale;
				bestY = stick.y * scale;
			}
		}
		if (best > 0) return new Vector3D(bestX, -bestY, 0);
		for (id in sDpads.keys()) {
			if (!accepts(id)) continue;
			var dpad = sDpads.get(id);
			var x = (dpad[3] ? 1 : 0) - (dpad[2] ? 1 : 0);
			var y = (dpad[0] ? 1 : 0) - (dpad[1] ? 1 : 0);
			if (x != 0 || y != 0) {
				var length = Math.sqrt(x * x + y * y);
				return new Vector3D(x / length, y / length, 0);
			}
		}
		return null;
	}
}
#end
