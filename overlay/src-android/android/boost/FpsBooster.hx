package android.boost;


import starling.filters.FilterChain;
import starling.filters.FragmentFilter;
import starling.filters.BlurFilter;
import starling.filters.DropShadowFilter;
import starling.filters.GlowFilter;

/**
 * FPS Booster: skill effects, ultimates, characters and projectiles carry glow, blur and drop-shadow filters, and
 * each one redraws its object once per blur pass. Starling halves the blur per pass, so a blur of 24 (the Berserker
 * ultimate's fire aura) costs about 11 passes per frame for every part. When on, those filters are taken out of the
 * loaded animation data (GlowData), so effects never create them and each part is drawn once; anything that still
 * carries one on screen (made before the switch, or not from animation data) loses it within a second. Colour
 * tints, text and text outlines are never touched. Switching it off puts the animation data back.
 */
class FpsBooster {
	var ctx:Context;
	var on = false;
	var reported = false;

	/** Layers whose glows are taken off: characters, monsters, projectiles, effects (sorted, foreground). */
	static final EFFECT_LAYERS = [20, 30];

	var nextCheck = 0;
	/** Glows taken off on screen since the last performance line. */
	public var stripped = 0;
	/** Glows taken out of the animation data, so new effects never create them. */
	var glowData:GlowData;

	public function new(ctx:Context) {
		this.ctx = ctx;
		glowData = new GlowData(ctx);
	}

	public function set(value:Bool):Void {
		on = value;
		nextCheck = 0;
		glowData.set(on);
	}

	/** For the performance log: what is really applied right now. */
	public function status():String {
		var text = "fps booster " + (on ? "on" : "off");
		if (on)
			text += " (" + stripped + " glows off on screen, " + glowData.removed + " taken out of animation data)";
		stripped = 0;
		glowData.removed = 0;
		return text;
	}

	/** Once a second: new animation libraries are cleaned and leftover glows on screen are taken off. */
	var walkTurn = false;

	public function tick():Void {
		if (!on)
			return;
		var now = openfl.Lib.getTimer();
		if (now < nextCheck)
			return;
		// The library check and the world walk take turns, so they never share a frame.
		walkTurn = !walkTurn;
		if (walkTurn && !glowData.pending) {
			stripScreen();
			nextCheck = now + 1000;
		} else {
			glowData.tick();
			nextCheck = now + (glowData.pending ? 200 : 1000);
		}
	}

	/** The game's own Starling instance (Starling.current can be empty outside Starling's own frame). */
	function instance():starling.core.Starling {
		var facade = ctx.core.facade;
		var manager = facade == null ? null : facade.starlingLayerManager;
		var engine = manager == null ? null : manager.starlingInstance;
		return engine != null ? engine : starling.core.Starling.current;
	}

	function stripScreen():Void {
		try {
			// Glows sit on characters, monsters and effects: walk only the world layers, not menus and HUD.
			var facade = ctx.core.facade;
			var manager = facade == null ? null : facade.starlingLayerManager;
			if (manager == null)
				return;
			for (index in EFFECT_LAYERS) {
				var layer:starling.display.DisplayObject = manager.getLayer(index);
				if (layer != null)
					walk(layer);
			}
			for (extra in extraScenes())
				walk(extra);
		} catch (error:Dynamic) {
			if (!reported) {
				reported = true;
				ctx.log("FPS Booster could not take glows off: " + Std.string(error));
			}
		}
	}

	/**
	 * Hidden objects are skipped: they are not drawn, so a glow on them costs nothing, and the next check (a second
	 * later) catches it once it shows. Text checks run only for containers and for objects that carry a filter.
	 */
	function walk(node:starling.display.DisplayObject):Void {
		if (!node.visible)
			return;
		if (Std.isOfType(node, starling.display.DisplayObjectContainer)) {
			if (isText(node))
				return;
			if (node.filter != null && !holdsText(node))
				strip(node);
			var container:starling.display.DisplayObjectContainer = cast node;
			for (i in 0...container.numChildren)
				walk(container.getChildAt(i));
		} else if (node.filter != null && !isText(node))
			strip(node);
	}

	/**
	 * Glows, blurs and shadows are taken off (each one costs its object at least 3 extra draws per frame). In a chain
	 * only those are removed, so the colour filters around them stay. The animation's own filter is just detached,
	 * never disposed: the animation still owns it and swaps it at its next keyframe as usual.
	 */
	function strip(node:starling.display.DisplayObject):Void {
		var value = node.filter;
		if (isGlow(value)) {
			node.filter = null;
			stripped++;
			return;
		}
		if (!Std.isOfType(value, FilterChain))
			return;
		var chain:FilterChain = cast value;
		var i = chain.numFilters - 1;
		while (i >= 0) {
			if (isGlow(chain.getFilterAt(i))) {
				chain.removeFilterAt(i, false);
				stripped++;
			}
			i--;
		}
		if (chain.numFilters == 0)
			node.filter = null;
	}

	static function isGlow(value:FragmentFilter):Bool {
		return Std.isOfType(value, GlowFilter) || Std.isOfType(value, BlurFilter) || Std.isOfType(value, DropShadowFilter);
	}

	/** Text inside this object (a text field anywhere below it): its outline or glow is part of the text. */
	static function holdsText(node:starling.display.DisplayObject):Bool {
		if (isText(node))
			return true;
		if (Std.isOfType(node, starling.display.DisplayObjectContainer)) {
			var container:starling.display.DisplayObjectContainer = cast node;
			for (i in 0...container.numChildren)
				if (holdsText(container.getChildAt(i)))
					return true;
		}
		return false;
	}

	/**
	 * Scenes drawn straight on the Starling stage next to the game's root, such as the Benchmark mod's animation
	 * test surface: treated like the game world, so a benchmark shows what this setting does.
	 */
	function extraScenes():Array<starling.display.DisplayObject> {
		var result:Array<starling.display.DisplayObject> = [];
		var engine = instance();
		if (engine == null || engine.stage == null)
			return result;
		var stage = engine.stage;
		for (i in 0...stage.numChildren) {
			var child = stage.getChildAt(i);
			if (child != engine.root && child.visible)
				result.push(child);
		}
		return result;
	}

	/** The game's text objects: Starling text fields, baked glyph text and the HUD's text. */
	static function isText(node:starling.display.DisplayObject):Bool {
		return Std.isOfType(node, starling.text.TextField) || Std.isOfType(node, brain.starling.swfConverter.BakedGlyphText)
			|| Std.isOfType(node, uI.hud.starlingConverted.StarlingGlyphText) || Std.isOfType(node, uI.hud.starlingConverted.StarlingText);
	}

	public function dispose():Void {
		glowData.restore();
	}
}
