package android.boost;


import starling.extensions.animate.AnimationAtlas;

/**
 * FPS Booster: the glow, blur and drop-shadow entries are taken out of the loaded animation data itself
 * (every Adobe Animate atlas the game has loaded: skill effects, ultimates, characters). An effect that starts after
 * that never creates those filters at all, so there is no extra drawing and no delay. Colour adjustments ("ACF") are
 * kept; the game folds them into the vertex colours, which costs nothing extra. Atlases loaded later (new floors) are
 * picked up once a second. Switching FPS Booster off puts every entry back; effects already on screen get their
 * glow back at their next keyframe.
 */
class GlowData {
	var ctx:Context;
	var active = false;
	/**
	 * Per changed atlas: [instance data whose filter list was replaced, the original lists at the same index].
	 * An atlas the game has unloaded is dropped at the next check, so its data is not kept alive.
	 */
	var patched = new haxe.ds.ObjectMap<AnimationAtlas, Array<Array<Dynamic>>>();
	/** Filter entries taken out since the last performance line. */
	public var removed = 0;
	var reported = false;
	var announced = false;
	/** For the one diagnostic line: instances looked at, and those that had any filter list. */
	var seen = 0;
	var symbolCount = 0;
	var layerCount = 0;
	var withFilters = 0;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	public function set(on:Bool):Void {
		if (on == active)
			return;
		active = on;
		if (on)
			scan();
		else
			restore();
	}

	/** Once a second: atlases loaded since the last check get their glows taken out too. */
	/** Libraries still left after the last step: the next one should come soon. **/
	public var pending = false;

	public function tick():Void {
		if (active)
			scan();
	}

	/** The shared asset manager plus every floor bundle: effects can sit in a bundle that is not published yet. */
	public static function managers(ctx:Context):Array<starling.extensions.animate.AnimAssetManager> {
		var facade = ctx.core.facade;
		var loading = facade == null ? null : facade.assetLoadingComponent;
		var main = loading == null ? null : loading.mStarlingAssetManager;
		if (main == null)
			return [];
		var result:Array<starling.extensions.animate.AnimAssetManager> = [main];
		var bundles:Dynamic = @:privateAccess loading.mBundleManagers;
		if (bundles != null)
			for (key in Reflect.fields(bundles)) {
				var bundle:Dynamic = Reflect.field(bundles, key);
				if (bundle != null && Std.isOfType(bundle, starling.extensions.animate.AnimAssetManager)) {
					var typed:starling.extensions.animate.AnimAssetManager = bundle;
					result.push(typed);
				}
			}
		return result;
	}

	function scan():Void {
		try {
			var managers = GlowData.managers(ctx);
			if (managers.length == 0)
				return;
			var loaded = new haxe.ds.ObjectMap<AnimationAtlas, Bool>();
			var before = removed;
			var fresh = 0;
			pending = false;
			for (manager in managers) {
				var names = manager.getAnimationAtlasNames("", null);
				for (i in 0...names.length) {
					var atlas = manager.getAnimationAtlas(names[i]);
					if (atlas == null || loaded.exists(atlas))
						continue;
					loaded.set(atlas, true);
					if (!patched.exists(atlas)) {
						// One new library per step (Android): patching several in one frame showed as a stutter.
						if (fresh > 0) {
							pending = true;
							break;
						}
						patched.set(atlas, stripAtlas(atlas));
						fresh++;
					}
				}
				if (pending)
					break;
			}
			if (!pending)
				for (atlas in [for (a in patched.keys()) a])
					if (!loaded.exists(atlas))
						patched.remove(atlas);
			if (fresh > 0 && (!announced || removed > before)) {
				announced = true;
				ctx.log("FPS Booster: checked " + fresh + " animation libraries in " + managers.length + " bundles, "
					+ (removed - before) + " glow, blur and shadow entries taken out (" + symbolCount + " symbols, " + layerCount + " layers, " + seen
					+ " parts, " + withFilters + " with filters)");
			}
		} catch (error:Dynamic) {
			if (!reported) {
				reported = true;
				ctx.log("FPS Booster could not change animation data: " + Std.string(error));
			}
		}
	}

	function stripAtlas(atlas:AnimationAtlas):Array<Array<Dynamic>> {
		var changes:Array<Array<Dynamic>> = [[], []];
		// The atlas keeps its symbols in a dictionary whose string keys sit in a table only the game's own code can
		// see (a mod's copy of the dictionary helpers finds it empty), so the names and data come from the atlas's
		// own functions instead.
		var names = atlas.getAnimationNames("", null);
		for (i in 0...names.length) {
			var value:ASAny = @:privateAccess atlas.getSymbolData(names[i]);
			if (value == null)
				continue;
			symbolCount++;
			stripSymbol(value, changes);
		}
		return changes;
	}

	/** Read the way the game itself reads Animate data (ASObject property access), not through Reflect. */
	function stripSymbol(value:ASAny, changes:Array<Array<Dynamic>>):Void {
		var symbol:ASObject = value;
		if (symbol == null)
			return;
		var timeline:ASObject = symbol.timeline;
		if (timeline == null)
			return;
		var layers:Array<ASAny> = ASCompat.dynamicAs(timeline.layers, Array);
		if (layers == null)
			return;
		for (layer in layers) {
			layerCount++;
			var layerData:ASObject = layer;
			var frames:Array<ASAny> = layerData == null ? null : ASCompat.dynamicAs(layerData.frames, Array);
			if (frames == null)
				continue;
			for (frame in frames) {
				var frameData:ASObject = frame;
				var elements:Array<ASAny> = frameData == null ? null : ASCompat.dynamicAs(frameData.elements, Array);
				if (elements == null)
					continue;
				for (element in elements) {
					var elementData:ASObject = element;
					var instance:ASObject = elementData == null ? null : elementData.symbolInstance;
					if (instance != null)
						stripInstance(instance, changes);
				}
			}
		}
	}

	function stripInstance(instance:ASObject, changes:Array<Array<Dynamic>>):Void {
		seen++;
		var filters:Array<ASAny> = ASCompat.dynamicAs(instance.filters, Array);
		if (filters == null || filters.length == 0)
			return;
		withFilters++;
		var kept:Array<ASAny> = [];
		for (entry in filters) {
			var filter:ASObject = entry;
			if (filter != null && filter.name == "ACF")
				kept.push(entry);
		}
		if (kept.length == filters.length)
			return;
		changes[0].push(instance);
		changes[1].push(filters);
		removed += filters.length - kept.length;
		ASCompat.setProperty(instance, "filters", kept.length == 0 ? null : kept);
	}

	public function restore():Void {
		try {
			for (changes in patched)
				for (i in 0...changes[0].length)
					ASCompat.setProperty(changes[0][i], "filters", changes[1][i]);
		} catch (error:Dynamic) {
			ctx.log("FPS Booster restore: " + Std.string(error));
		}
		patched = new haxe.ds.ObjectMap<AnimationAtlas, Array<Array<Dynamic>>>();
		announced = false;
	}
}
