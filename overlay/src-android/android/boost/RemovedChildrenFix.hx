package android.boost;


import openfl.display.DisplayObject;
import openfl.display.MovieClip;

/**
 * Town screen memory fix (always on while the mod runs): OpenFL keeps every child removed from a container in a
 * list and only empties it when that container is drawn. The town screen's root clip is not drawn during a
 * dungeon, but clips are still removed from it, so the list (and every removed clip with its drawings and text)
 * grew for as long as the dungeon run went on: over 3000 clips and about 15 MB a minute in testing on back-to-back
 * short maps. The game's fade layer (drawn only during a fade) piles up the same way, more slowly. This empties both
 * lists the same way OpenFL does when it draws.
 */
class RemovedChildrenFix {
	var ctx:Context;
	var failed = false;
	var flushes = 0;
	var freed = 0;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	/** Cheap: two list length checks; call it a few times a minute. */
	public function tick():Void {
		if (failed)
			return;
		try {
			var facade = ctx.core.facade;
			if (facade == null)
				return;
			var town = facade.mainStateMachine == null ? null : @:privateAccess facade.mainStateMachine.mTownState;
			var root:MovieClip = town == null ? null : @:privateAccess town.mTownRoot;
			if (root != null && root.stage == null)
				flush(root, "town screen");
			var scene = @:privateAccess facade.mSceneGraphManager;
			var fade:openfl.display.DisplayObjectContainer = scene == null ? null : @:privateAccess scene.mFadeLayer;
			if (fade != null)
				flush(fade, "fade layer");
		} catch (error:Dynamic) {
			failed = true;
			ctx.log("removed clips fix stopped: " + Std.string(error));
		}
	}

	/**
	 * Empties a container's removed-children list as OpenFL's renderer does: true orphans (no parent, off the
	 * stage) get their drawing caches freed; clips put back somewhere are just dropped from the list.
	 */
	function flush(container:openfl.display.DisplayObjectContainer, what:String):Void {
		var removed = @:privateAccess container.__removedChildren;
		if (removed == null || removed.length == 0)
			return;
		var count = 0;
		for (i in 0...removed.length) {
			var orphan:DisplayObject = removed[i];
			if (orphan != null && orphan.stage == null && orphan.parent == null) {
				@:privateAccess orphan.__cleanup();
				count++;
			}
		}
		removed.length = 0;
		var times = @:privateAccess container.__removedChildrenCleanupAt;
		if (times != null)
			times.length = 0;
		flushes++;
		freed += count;
		if (flushes == 1 || flushes % 100 == 0)
			ctx.log("removed clips: freed " + count + " from the " + what + " (" + freed + " in " + flushes + " flushes)");
	}
}
