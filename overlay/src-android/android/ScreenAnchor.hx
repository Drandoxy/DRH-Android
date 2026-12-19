package android;

#if android
import flash.display.DisplayObject;
import flash.events.Event;
import flash.geom.Point;

/**
	Keeps a UI element as far from its own screen edge as it was from the edge of the 16:9 view it was drawn for,
	so it sits right at the edges on every screen shape (21:9 phones, 16:10 and 4:3 tablets) and the middle stays
	free for the scene. h: -1 left, 0 centre, 1 right. v: -1 top, 0 middle, 1 bottom.

	Works with tweens and timelines that set the element's position: whatever position they set is taken as the
	one in the 16:9 view, and the edge offset goes on top of it.
**/
class ScreenAnchor {
	static var sPins:Array<Pin> = [];
	static var sFacade:brain.facade.Facade;
	static var sListening = false;

	/** Pins what `find` returns, once it exists (UI that loads later, like the friends bar). **/
	public static function pin(facade:brain.facade.Facade, find:Void->DisplayObject, h:Int, v:Int, clearStatusRow = false):Void {
		sFacade = facade;
		sPins.push(new Pin(find, h, v, clearStatusRow));
		if (!sListening && facade.stageRef != null) {
			sListening = true;
			facade.stageRef.addEventListener(Event.ENTER_FRAME, onFrame);
		}
	}

	/** How far the display reaches past the view on the left, in view units (0 when the view fills the width). **/
	public static function leftReach(facade:brain.facade.Facade):Float {
		var root = facade.scalingRoot;
		return root == null || root.scaleX <= 0 ? 0 : Math.max(0, root.x / root.scaleX);
	}

	/** `o`'s y as the game laid it out (without the edge offset a pin added), for tweens that return it there. **/
	public static function layoutY(o:DisplayObject):Float {
		for (p in sPins)
			if (p.target() == o)
				return p.layoutY();
		return o.y;
	}

	/** Puts every pinned element back where its own code placed it. **/
	public static function unpinAll():Void {
		for (p in sPins)
			p.restore();
		sPins = [];
		if (sListening && sFacade != null && sFacade.stageRef != null)
			sFacade.stageRef.removeEventListener(Event.ENTER_FRAME, onFrame);
		sListening = false;
	}

	static function onFrame(_:Event):Void {
		var root = sFacade == null ? null : sFacade.scalingRoot;
		if (root == null || root.stage == null)
			return;
		var done:Array<DisplayObject> = [];
		for (p in sPins) {
			// One pin per element: a second one would add the edge offset again
			var o = p.target();
			if (o != null && done.indexOf(o) >= 0)
				continue;
			p.apply(root, sFacade.viewWidth, sFacade.viewHeight);
			o = p.target();
			if (o != null)
				done.push(o);
		}
	}
}

private class Pin {
	var find:Void->DisplayObject;
	var obj:DisplayObject;
	var h:Int;
	var v:Int;
	/** Full-width top UI (the town header): on screens with no room at the sides it stays under the status row. **/
	var clearStatusRow:Bool;
	var setX = Math.NaN;
	var setY = Math.NaN;
	var baseX = 0.0;
	var baseY = 0.0;

	public function new(find:Void->DisplayObject, h:Int, v:Int, clearStatusRow:Bool) {
		this.clearStatusRow = clearStatusRow;
		this.find = find;
		this.h = h;
		this.v = v;
	}

	public function apply(root:flash.display.Sprite, viewWidth:Float, viewHeight:Float):Void {
		if (obj == null) {
			try {
				obj = find();
			} catch (e:Dynamic) {
				obj = null;
			}
			if (obj == null)
				return;
		}
		var parent = obj.parent;
		if (parent == null || obj.stage == null)
			return;
		// Someone else (a tween, the timeline) placed it: that is its spot in the 16:9 view.
		if (obj.x != setX)
			baseX = obj.x;
		if (obj.y != setY)
			baseY = obj.y;
		var stage = obj.stage;
		var screenA = parent.globalToLocal(new Point(0, 0));
		var screenB = parent.globalToLocal(new Point(stage.stageWidth, stage.stageHeight));
		var viewA = parent.globalToLocal(root.localToGlobal(new Point(0, 0)));
		var viewB = parent.globalToLocal(root.localToGlobal(new Point(viewWidth, viewHeight)));
		var dx = h < 0 ? screenA.x - viewA.x : (h > 0 ? screenB.x - viewB.x : 0.0);
		var dy = v < 0 ? screenA.y - viewA.y : (v > 0 ? screenB.y - viewB.y : 0.0);
		if (clearStatusRow && v < 0 && screenB.x - viewB.x < 1) {
			var row = parent.globalToLocal(new Point(0, FpsCounter.rowBottom())).y - screenA.y;
			dy = Math.min(0, dy + row);
		}
		setX = Math.round(baseX + dx);
		setY = Math.round(baseY + dy);
		if (obj.x != setX)
			obj.x = setX;
		if (obj.y != setY)
			obj.y = setY;
	}

	public function target():DisplayObject {
		return obj;
	}

	public function layoutY():Float {
		return obj != null && obj.y == setY ? baseY : (obj == null ? 0 : obj.y);
	}

	public function restore():Void {
		if (obj == null)
			return;
		if (obj.x == setX)
			obj.x = baseX;
		if (obj.y == setY)
			obj.y = baseY;
	}
}
#end
