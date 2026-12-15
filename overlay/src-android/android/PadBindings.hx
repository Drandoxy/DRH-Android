package android;

#if android
/**
	Which controller button does which game action, changeable in Settings > Controls >
	Controller bindings (PadBindingsPanel) and kept in files/pad-bindings.json.
	Buttons are named A, B, X, Y, LB, RB, LT, RT, DU, DD, DL, DR, LS, RS, START, BACK.
	Menus keep their fixed buttons (A select, B back, LB/RB categories, d-pad moves), as on PC.
**/
class PadBindings {
	/** The actions a button can be given, in the order the bindings screen lists them. **/
	public static final ACTIONS = [
		"move_up",
		"move_down",
		"move_left",
		"move_right",
		"attack_weapon_1",
		"attack_weapon_2",
		"attack_weapon_3",
		"use_dungeon_buster",
		"use_consumable_one",
		"use_consumable_two",
		"revive_ally",
		"hold_in_place",
		"toggle_menu",
		"open_options_menu"
	];

	public static final NAMES = [
		"Move up",
		"Move down",
		"Move left",
		"Move right",
		"Weapon 1 ATK",
		"Weapon 2 ATK",
		"Weapon 3 ATK",
		"Dungeon Buster",
		"Potion 1",
		"Potion 2",
		"Revive",
		"Hold position",
		"Menu",
		"Options"
	];

	/** Moving is the left stick's, shown but not rebindable (fixed()); d-pad left/right drink the potions. **/
	static final DEFAULTS:Array<String> = [null, null, null, null, "A", "X", "B", "RB", "DL", "DR", "Y", "RT", "START", "BACK"];

	/** Moving stays on the left stick (and a free d-pad direction): listed, never rebound. **/
	public static function fixed(action:String):Bool {
		return StringTools.startsWith(action, "move_");
	}

	static var sButtons:Array<String>;
	static var sListeners:Array<Void->Void> = [];

	static function load():Void {
		if (sButtons != null) return;
		sButtons = DEFAULTS.copy();
		try {
			var path = file();
			if (sys.FileSystem.exists(path)) {
				var saved:Dynamic = haxe.Json.parse(sys.io.File.getContent(path));
				var missing = [];
				for (i in 0...ACTIONS.length) {
					var button = Reflect.field(saved, ACTIONS[i]);
					if (button != null) sButtons[i] = button == "" ? null : Std.string(button);
					else missing.push(i);
				}
				for (i in 0...ACTIONS.length) if (fixed(ACTIONS[i])) sButtons[i] = null;
				// Actions added since the file was saved keep their default only if no other action has that button
				for (i in missing) {
					var button = sButtons[i];
					if (button == null) continue;
					for (j in 0...ACTIONS.length) if (j != i && sButtons[j] == button) sButtons[i] = null;
				}
			}
		} catch (e:Dynamic) {
			brain.logger.Logger.warn("controller bindings unreadable, using the defaults: " + Std.string(e));
		}
	}

	static function file():String {
		return lime.system.System.applicationStorageDirectory + "pad-bindings.json";
	}

	static function save():Void {
		try {
			var saved:Dynamic = {};
			for (i in 0...ACTIONS.length) Reflect.setField(saved, ACTIONS[i], sButtons[i] == null ? "" : sButtons[i]);
			sys.io.File.saveContent(file(), haxe.Json.stringify(saved, null, "\t"));
		} catch (e:Dynamic) {
			brain.logger.Logger.warn("controller bindings not saved: " + Std.string(e));
		}
		for (listener in sListeners) listener();
	}

	/** Called whenever a binding changes (button hints follow it). **/
	public static function onChange(listener:Void->Void):Void {
		sListeners.push(listener);
	}

	/** The action a button does, or null. **/
	public static function actionFor(button:String):String {
		load();
		var index = sButtons.indexOf(button);
		return index < 0 ? null : ACTIONS[index];
	}

	/** The button that does an action, or null. **/
	public static function buttonFor(action:String):String {
		load();
		var index = ACTIONS.indexOf(action);
		return index < 0 ? null : sButtons[index];
	}

	/** Gives the action this button; an action that had it before gets this action's old button. **/
	public static function bind(action:String, button:String):Void {
		load();
		var index = ACTIONS.indexOf(action);
		if (index < 0 || fixed(action)) return;
		var other = sButtons.indexOf(button);
		// A button moving the hero is not given away to a fixed (move) row
		if (other >= 0 && fixed(ACTIONS[other])) other = -1;
		if (other >= 0 && other != index) sButtons[other] = sButtons[index];
		sButtons[index] = button;
		save();
	}

	public static function reset():Void {
		sButtons = DEFAULTS.copy();
		save();
	}
}
#end
