package android.boost;

import combat.CombatGameObject;


/**
 * Old dungeon floor memory fix (always on while the mod runs): an attack's hit area is a game object that its attack
 * removes when the swing ends. When a floor ends in the middle of a swing, the swing never ends, so the hit area stays
 * registered with the game for the rest of the session, and through it the whole old floor (map, physics and art)
 * and the hero who swung. In testing about a dozen old floors piled up per hour this way. This removes hit areas
 * whose floor is already gone; hit areas on the current floor are never touched.
 */
class OrphanAttackFix {
	var ctx:Context;
	var failed = false;
	var removed = 0;
	var sweeps = 0;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	/** Walks the game's object list (a few thousand entries); call it every few seconds. */
	public function tick():Void {
		if (failed)
			return;
		try {
			var facade = ctx.core.facade;
			if (facade == null || facade.gameObjectManager == null)
				return;
			var objects:Array<Dynamic> = @:privateAccess facade.gameObjectManager.mGameObjects.toArray();
			var count = 0;
			for (raw in objects) {
				var attack = Std.downcast(raw, CombatGameObject);
				if (attack == null || attack.isDestroyed)
					continue;
				var floor = @:privateAccess attack.mDistributedDungeonFloor;
				if (floor == null || floor.isDestroyed) {
					attack.destroy();
					count++;
				}
			}
			if (count == 0)
				return;
			sweeps++;
			removed += count;
			if (sweeps == 1 || sweeps % 50 == 0)
				ctx.log("old floor fix: removed " + count + " leftover attack hit areas (" + removed + " in " + sweeps + " sweeps)");
		} catch (error:Dynamic) {
			failed = true;
			ctx.log("old floor fix stopped: " + Std.string(error));
		}
	}
}
