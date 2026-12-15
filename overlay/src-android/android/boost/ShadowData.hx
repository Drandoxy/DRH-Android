package android.boost;


import starling.extensions.animate.AnimationAtlas;

/**
 * Hide shadows, for animated characters, monsters and props: their shadow is a layer or a part drawn with the
 * multiply blend mode inside the Adobe Animate data, and the animation sets that layer visible again at each
 * keyframe, so hiding it on screen does not last. Those parts are taken out of the loaded animation data instead
 * (every atlas the game has loaded, checked once a second for new ones); switching it off puts every part back.
 */
class ShadowData {
	/** Animate's code for the multiply blend mode. */
	static inline final MULTIPLY = 9;

	var ctx:Context;
	var active = false;
	/** Per changed atlas: [frame data whose element list was replaced, the original lists at the same index]. */
	var patched = new haxe.ds.ObjectMap<AnimationAtlas, Array<Array<Dynamic>>>();
	var reported = false;
	var announced = false;
	var nextCheck = 0;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	public function set(on:Bool):Void {
		if (on == active)
			return;
		active = on;
		nextCheck = 0;
		if (!on)
			restore();
	}

	public function tick():Void {
		if (!active)
			return;
		var now = openfl.Lib.getTimer();
		if (now < nextCheck)
			return;
		nextCheck = now + 1000;
		try {
			var loaded = new haxe.ds.ObjectMap<AnimationAtlas, Bool>();
			var parts = 0;
			for (manager in GlowData.managers(ctx)) {
				var names = manager.getAnimationAtlasNames("", null);
				for (i in 0...names.length) {
					var atlas = manager.getAnimationAtlas(names[i]);
					if (atlas == null || loaded.exists(atlas))
						continue;
					loaded.set(atlas, true);
					if (!patched.exists(atlas)) {
						var changes = stripAtlas(atlas);
						patched.set(atlas, changes);
						parts += changes[0].length;
					}
				}
			}
			for (atlas in [for (a in patched.keys()) a])
				if (!loaded.exists(atlas))
					patched.remove(atlas);
			if (parts > 0 && !announced) {
				announced = true;
				ctx.log("Hide shadows: " + parts + " shadow layers taken out of animation data");
			}
		} catch (error:Dynamic) {
			if (!reported) {
				reported = true;
				ctx.log("Hide shadows could not change animation data: " + Std.string(error));
			}
		}
	}

	function stripAtlas(atlas:AnimationAtlas):Array<Array<Dynamic>> {
		var changes:Array<Array<Dynamic>> = [[], []];
		var names = atlas.getAnimationNames("", null);
		for (i in 0...names.length) {
			var symbol:ASObject = @:privateAccess atlas.getSymbolData(names[i]);
			var timeline:ASObject = symbol == null ? null : symbol.timeline;
			var layers:Array<ASAny> = timeline == null ? null : ASCompat.dynamicAs(timeline.layers, Array);
			if (layers == null)
				continue;
			for (layer in layers) {
				var layerData:ASObject = layer;
				var frames:Array<ASAny> = layerData == null ? null : ASCompat.dynamicAs(layerData.frames, Array);
				if (frames != null)
					for (frame in frames)
						stripFrame(frame, changes);
			}
		}
		return changes;
	}

	/** A multiply frame loses all its parts; any other frame only its multiply parts. */
	function stripFrame(frame:ASObject, changes:Array<Array<Dynamic>>):Void {
		if (frame == null)
			return;
		var elements:Array<ASAny> = ASCompat.dynamicAs(frame.elements, Array);
		if (elements == null || elements.length == 0)
			return;
		var kept:Array<ASAny> = [];
		if (!isMultiply(frame.blend))
			for (element in elements) {
				var elementData:ASObject = element;
				var instance:ASObject = elementData == null ? null : elementData.symbolInstance;
				if (instance == null || !isMultiply(instance.blend))
					kept.push(element);
			}
		if (kept.length == elements.length)
			return;
		changes[0].push(frame);
		changes[1].push(elements);
		ASCompat.setProperty(frame, "elements", kept);
	}

	static function isMultiply(code:ASObject):Bool {
		return code != null && ASCompat.toInt(code) == MULTIPLY;
	}

	public function restore():Void {
		try {
			for (changes in patched)
				for (i in 0...changes[0].length)
					ASCompat.setProperty(changes[0][i], "elements", changes[1][i]);
		} catch (error:Dynamic) {
			ctx.log("Hide shadows restore: " + Std.string(error));
		}
		patched = new haxe.ds.ObjectMap<AnimationAtlas, Array<Array<Dynamic>>>();
		announced = false;
	}
}
