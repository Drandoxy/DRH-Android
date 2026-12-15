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
		GamepadButton.START, GamepadButton.BACK
	];

	/** Controller button per touch-button slot (weapons 1-3, potions 1-2, Buster). **/
	public static final HINTS = ["A", "X", "B", "DL", "DR", "RB"];

	static var sStarted = false;
	static var sNames = new Map<Int, String>();
	static var sSticks = new Map<Int, {x:Float, y:Float}>();
	static var sDpads = new Map<Int, Array<Bool>>();
	static var sTriggers = new Map<String, Bool>();
	static var sControllers:Array<String> = [];
	static var sListedAt:Float = -1;
	static var sListMethod:Dynamic;
	static var sOthersMethod:Dynamic;
	static var sOthers:Array<String> = [];
	static var sRescanMethod:Dynamic;

	/** The controller chosen by name, or null for any. **/
	public static var selected(default, null):String = null;

	public static function start():Void {
		if (sStarted) return;
		sStarted = true;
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
		for (gamepad in Gamepad.devices) if (!sNames.exists(gamepad.id)) attach(gamepad);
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
		if (sNames.exists(id)) return;
		trace("Gamepad connected: " + gamepad.name + " (" + id + ")");
		sNames.set(id, gamepad.name);
		sSticks.set(id, {x: 0, y: 0});
		sDpads.set(id, [false, false, false, false]);
		gamepad.onButtonDown.add(function(button) onButton(id, button, true));
		gamepad.onButtonUp.add(function(button) onButton(id, button, false));
		gamepad.onAxisMove.add(function(axis, value) onAxis(id, axis, value));
		gamepad.onDisconnect.add(function() detach(id));
		sListedAt = -1;
	}

	static function detach(id:Int):Void {
		trace("Gamepad disconnected: " + sNames.get(id) + " (" + id + ")");
		releaseAll(id);
		sNames.remove(id);
		sSticks.remove(id);
		sDpads.remove(id);
		sListedAt = -1;
	}

	static function releaseAll(id:Int):Void {
		for (button in RELEASE_BUTTONS) send(id, button, false);
		for (action in ["hold_in_place"]) {
			var key = id + ":" + action;
			if (sTriggers.remove(key)) TouchControls.letGo(action, "pad:" + key);
		}
		var stick = sSticks.get(id);
		if (stick != null) stick.x = stick.y = 0;
		var dpad = sDpads.get(id);
		if (dpad != null) for (i in 0...4) dpad[i] = false;
	}

	static function onButton(id:Int, button:GamepadButton, down:Bool):Void {
		if (down && !accepts(id)) return;
		var dpad = sDpads.get(id);
		if (dpad != null) {
			switch (button) {
				case GamepadButton.DPAD_UP: dpad[0] = down; return;
				case GamepadButton.DPAD_DOWN: dpad[1] = down; return;

				default:
			}
		}
		send(id, button, down);
	}

	static function send(id:Int, button:GamepadButton, down:Bool):Void {
		var action = switch (button) {
			case GamepadButton.A: "attack_weapon_1";
			case GamepadButton.X: "attack_weapon_2";
			case GamepadButton.B: "attack_weapon_3";
			case GamepadButton.Y: "revive_ally";
			case GamepadButton.RIGHT_SHOULDER: "use_dungeon_buster";
			case GamepadButton.DPAD_LEFT: "use_consumable_one";
			case GamepadButton.DPAD_RIGHT: "use_consumable_two";
			case GamepadButton.START: "toggle_menu";
			case GamepadButton.BACK: "open_options_menu";
			default: null;
		}
		var holder = "pad:" + id + ":" + Std.string(button);
		if (down) TouchControls.hold(action, holder) else TouchControls.letGo(action, holder);
	}

	static function onAxis(id:Int, axis:GamepadAxis, value:Float):Void {
		if (!accepts(id)) value = 0;
		var stick = sSticks.get(id);
		switch (axis) {
			case GamepadAxis.LEFT_X: if (stick != null) stick.x = value;
			case GamepadAxis.LEFT_Y: if (stick != null) stick.y = value;
			case GamepadAxis.TRIGGER_RIGHT: trigger(id, "hold_in_place", value);
			default:
		}
	}

	static function trigger(id:Int, action:String, value:Float):Void {
		var key = id + ":" + action;
		var down = sTriggers.exists(key);
		if (!down && value >= TRIGGER_DOWN) {
			sTriggers.set(key, true);
			TouchControls.hold(action, "pad:" + key);
		} else if (down && value <= TRIGGER_UP) {
			sTriggers.remove(key);
			TouchControls.letGo(action, "pad:" + key);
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
