package android;

#if android
import openfl.display.DisplayObject;
import openfl.display.InteractiveObject;
import openfl.display.Stage;
import openfl.events.MouseEvent;

/**
	Touch screens have no mouse wheel: a mod's list or menu that scrolls by MOUSE_WHEEL only could not be
	scrolled at all. A vertical swipe that starts on a mod's display object (under the mods' layer) with a
	MOUSE_WHEEL listener sends it wheel steps instead, one per WHEEL_STEP units moved; the CLICK that would end
	the swipe is dropped so a row is not picked by scrolling. Game UI and thin scroll bars (which drag on their
	own) are left alone. Costs nothing until a finger moves.
**/
class TouchScroll {
	/** Units of the mods' layer per wheel step (about one row). **/
	static inline final WHEEL_STEP = 40.0;

	/** Movement before a press counts as a swipe, in the same units. **/
	static inline final SLOP = 14.0;

	static var sStage:Stage;
	static var sLayer:DisplayObject;
	static var sTarget:InteractiveObject;
	static var sLastY = 0.0;
	static var sStartY = 0.0;
	static var sSwiping = false;
	static var sDropClick = false;

	public static function start(stage:Stage, layer:DisplayObject):Void {
		if (sStage != null || stage == null || layer == null)
			return;
		sStage = stage;
		sLayer = layer;
		stage.addEventListener(MouseEvent.MOUSE_DOWN, down, true, 1000);
		stage.addEventListener(MouseEvent.MOUSE_MOVE, move, true, 1000);
		stage.addEventListener(MouseEvent.MOUSE_UP, up, true, 1000);
		stage.addEventListener(MouseEvent.CLICK, click, true, 1000);
	}

	/** The nearest object from `o` up to the mods' layer that listens for the wheel; null outside the layer. **/
	static function wheelTarget(o:DisplayObject):InteractiveObject {
		var found:InteractiveObject = null;
		while (o != null) {
			if (o == sLayer)
				return found;
			if (found == null && Std.isOfType(o, InteractiveObject) && o.hasEventListener(MouseEvent.MOUSE_WHEEL))
				found = cast o;
			o = o.parent;
		}
		return null;
	}

	static function down(e:MouseEvent):Void {
		sSwiping = false;
		sDropClick = false;
		sTarget = null;
		var target = Std.isOfType(e.target, DisplayObject) ? wheelTarget(cast e.target) : null;
		// A scroll bar's track is thin: its thumb is dragged by the mod itself
		if (target == null || target.width * scale() < 30)
			return;
		sTarget = target;
		sStartY = sLastY = e.stageY / scale();
	}

	static function move(e:MouseEvent):Void {
		if (sTarget == null || !e.buttonDown)
			return;
		var y = e.stageY / scale();
		if (!sSwiping) {
			if (Math.abs(y - sStartY) < SLOP)
				return;
			sSwiping = true;
			sLastY = y;
			return;
		}
		var steps = Std.int((y - sLastY) / WHEEL_STEP);
		if (steps == 0 || sTarget.stage == null)
			return;
		sLastY += steps * WHEEL_STEP;
		var local = sTarget.globalToLocal(new openfl.geom.Point(e.stageX, e.stageY));
		// Finger up (steps < 0) moves the list up, as a wheel turned towards the player
		sTarget.dispatchEvent(new MouseEvent(MouseEvent.MOUSE_WHEEL, true, false, local.x, local.y, null, false, false, false, false, steps));
	}

	static function up(e:MouseEvent):Void {
		sDropClick = sSwiping;
		sSwiping = false;
		sTarget = null;
	}

	static function click(e:MouseEvent):Void {
		if (sDropClick) {
			sDropClick = false;
			e.stopImmediatePropagation();
		}
	}

	/** Stage pixels per unit of the mods' layer. **/
	static function scale():Float {
		var s = sLayer == null ? 1.0 : sLayer.parent == null ? sLayer.scaleY : sLayer.parent.scaleY * sLayer.scaleY;
		return s > 0 ? s : 1;
	}
}
#end
