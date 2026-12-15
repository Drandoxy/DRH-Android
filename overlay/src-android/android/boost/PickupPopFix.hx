package android.boost;



/**
 * Pickup pop memory fix (always on while the mod runs): every pickup makes the game pop its XP bar and profile box
 * (scaled by 1.08, then easing back). The HUD bakes its icons into a picture cache keyed by their on-screen scale
 * (to 0.001), and nothing ever empties that cache, so every icon drawn while a box is mid-pop is baked again at a
 * new scale and kept. With many pickups and changing buff icons this grew memory by about 20 MB a minute in testing
 * (1.2 GB more in an hour), and it stopped with the pop off. The game's own switch for the pop
 * (want-pickup-ui-pop, the same one its settings use) is held off in memory only; nothing is saved, and the value
 * from before comes back when the mod stops.
 */
class PickupPopFix {
	static inline final FLAG = "want-pickup-ui-pop";

	var ctx:Context;
	var applied = false;
	var failed = false;
	var before = true;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	/** Holds the pop off; cheap to call every frame until the game's flags exist. */
	public function apply():Void {
		if (applied || failed)
			return;
		var facade = ctx.core.facade;
		if (facade == null || facade.featureFlags == null)
			return;
		try {
			before = facade.featureFlags.getFlagValue(FLAG);
			facade.featureFlags.setFlagOverrideValue(FLAG, false);
			applied = true;
			ctx.log("pickup pop off (its HUD icon bakes are never freed)");
		} catch (error:Dynamic) {
			failed = true;
			ctx.log("pickup pop fix could not switch the game's flag: " + Std.string(error));
		}
	}

	public function dispose():Void {
		if (!applied)
			return;
		applied = false;
		try {
			var facade = ctx.core.facade;
			if (facade != null && facade.featureFlags != null)
				facade.featureFlags.setFlagOverrideValue(FLAG, before);
		} catch (error:Dynamic) {
			ctx.log("pickup pop fix could not restore the game's flag: " + Std.string(error));
		}
	}
}
