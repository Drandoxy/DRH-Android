package android.boost;



/**
 * Lighter scenery (setting id potatoMode): switches off the game's optional extras that cost CPU in fights and in town, through the game's own
 * feature flags (the same switches its settings menu and launcher options use). The override is held in memory
 * only, nothing is saved: switching it off puts back each flag's value from before.
 *
 * Useful information (damage numbers, numbers on the health bars) is never touched: only scenery and animations.
 * - want-town-animations: the animated town scenery.
 * - want-buster-background-fade: the background fade during ultimates.
 * (The pickup pop is kept off by PickupPopFix whatever this setting is: it leaks memory.)
 * Rarity backgrounds stay: they show an item's rarity.
 *
 * Map pictures that do not move (decorations such as grass, rocks, ice patches and spiked pits) are never hidden:
 * they cost little to draw and some of them show the player where the map is passable. Only animations are cut.
 */
class PotatoMode {
	static final FLAGS = [
		"want-town-animations",
		"want-buster-background-fade"
	];

	var ctx:Context;
	var on = false;
	var applied = false;
	var before:Array<Bool> = [];
	/** "Freeze background animations", its own switch: looping map animations stopped on their current frame. */
	var freezeOn = false;
	var frozen:Array<starling.extensions.animate.Animation> = [];
	/** The same animations, for a quick "already frozen" check (a prop the game plays again stays playing). */
	var frozenSet = new haxe.ds.ObjectMap<starling.extensions.animate.Animation, Bool>();
	var frozenTotal = 0;
	/** Animations paused as they appeared, since the last scenery line. */
	var early = 0;
	/** "Hide shadows", its own switch: the multiply-blend shadows under characters, monsters and props. */
	var shadowsOn = false;
	/** Shadows inside animations (characters, monsters, animated props), taken out of the animation data. */
	var shadowData:ShadowData;
	var shadows:Array<starling.display.DisplayObject> = [];
	/** "Lighter ultimates", its own switch: the effect steps taken out of the ultimates, to put back in place. */
	var ultimatesWanted = false;
	var ultimatesCut = false;
	var cutLists:Array<Array<Dynamic>> = [];
	var cutSteps:Array<Dynamic> = [];
	var cutPlaces:Array<Int> = [];
	var nextScan = 0.;
	var reported = 0;
	var lastFloor:Dynamic = null;

	public function new(ctx:Context) {
		this.ctx = ctx;
		shadowData = new ShadowData(ctx);
	}

	public function set(value:Bool):Void {
		on = value;
		nextScan = 0;
		apply();
	}

	/**
	 * Lighter ultimates (on by default): the heroes' ultimates (the attacks named TM_DBUSTER_...) play without their big
	 * effects. Their effect steps are taken out of the game's loaded attack data once, so it costs nothing per frame;
	 * the attack, its damage, projectiles, sound and camera shake stay. Weapons made before the change keep their
	 * effects until the next floor.
	 */
	public function setUltimates(value:Bool):Void {
		ultimatesWanted = value;
		if (value && !ultimatesCut)
			cutUltimates();
		else if (!value && ultimatesCut)
			restoreUltimates();
	}

	function cutUltimates():Void {
		var facade = ctx.core.facade;
		if (facade == null)
			return;
		var factory = facade.timelineFactory;
		if (factory == null)
			return;
		ultimatesCut = true;
		try {
			var asset = @:privateAccess factory.mJsonAsset;
			var json:Dynamic = asset.json;
			var attacks:Array<Dynamic> = json.attacks;
			var ultimates = 0;
			for (attack in attacks) {
				var name:String = attack.attackName;
				if (name == null || name.indexOf("TM_DBUSTER_") != 0)
					continue;
				ultimates++;
				var frames:Array<Dynamic> = attack.frames;
				if (frames == null)
					continue;
				for (frame in frames) {
					var actions:Array<Dynamic> = frame.actions;
					if (actions == null)
						continue;
					var i = actions.length - 1;
					while (i >= 0) {
						var type:String = actions[i].type;
						if (type == "attackEffect" || type == "effect") {
							cutLists.push(actions);
							cutSteps.push(actions[i]);
							cutPlaces.push(i);
							actions.splice(i, 1);
						}
						i--;
					}
				}
			}
			ctx.log("lighter ultimates: " + cutSteps.length + " effect steps left out of " + ultimates + " ultimates");
		} catch (error:Dynamic) {
			ctx.log("lighter ultimates could not be applied: " + Std.string(error));
		}
	}

	/** Puts the effect steps back where they were (last taken out first, so places stay right). */
	function restoreUltimates():Void {
		var i = cutSteps.length - 1;
		while (i >= 0) {
			cutLists[i].insert(cutPlaces[i], cutSteps[i]);
			i--;
		}
		cutLists = [];
		cutSteps = [];
		cutPlaces = [];
		ultimatesCut = false;
	}

	/** Hide shadows (on by default): each shadow is a draw call of its own and an extra pass of pixels. */
	public function setShadows(value:Bool):Void {
		shadowsOn = value;
		nextScan = 0;
		shadowData.set(value);
		if (!value) {
			if (!freezeOn)
				stopWatching();
			for (node in shadows)
				if (node != null)
					node.visible = true;
			shadows = [];
		}
	}

	/** Freeze background animations (on by default): arena crowds, torches and banners stop on their current frame. */
	public function setFreeze(value:Bool):Void {
		freezeOn = value;
		nextScan = 0;
		if (!value) {
			if (!shadowsOn)
				stopWatching();
			playAll();
		}
	}

	function newFloor():Void {
		lastFloor = ctx.state.floor;
		frozen = [];
		frozenSet = new haxe.ds.ObjectMap();
		shadows = [];
		nextScan = 0;
	}

	/** The Starling stage whose "added" events stop map animations as they appear, before their first frame. */
	var watched:starling.display.DisplayObjectContainer;

	function watch():Void {
		if (watched != null)
			return;
		var stage = starlingStage();
		if (stage == null)
			return;
		watched = stage;
		watched.addEventListener(starling.events.Event.ADDED, onAdded);
	}

	function stopWatching():Void {
		if (watched != null)
			watched.removeEventListener(starling.events.Event.ADDED, onAdded);
		watched = null;
	}

	/**
	 * A map prop starts its looping animation as it is added to its view: it is paused right there, so it never
	 * plays. A shadow is hidden as it is added, so it never shows. The 5 s walk still catches anything missed.
	 */
	function onAdded(event:starling.events.Event):Void {
		if ((!freezeOn && !shadowsOn) || ctx.state.floor == null)
			return;
		var target:Dynamic = event.target;
		if (ctx.state.floor != lastFloor)
			newFloor();
		if (shadowsOn && Std.isOfType(target, starling.display.DisplayObject))
			hideShadows(cast target, 0);
		if (!freezeOn)
			return;
		// The animation joins its view, or a view (or a group of them) joins the map with its animation already in.
		if (Std.isOfType(target, starling.extensions.animate.Animation)) {
			var animation:starling.extensions.animate.Animation = cast target;
			if (Std.isOfType(animation.parent, starling.StarlingView))
				pauseEarly(cast animation.parent);
		} else if (Std.isOfType(target, starling.display.DisplayObjectContainer))
			pauseViews(cast target, 0);
	}

	function hideShadows(node:starling.display.DisplayObject, depth:Int):Void {
		if (node.visible && node.blendMode == "multiply") {
			node.visible = false;
			shadows.push(node);
			return;
		}
		if (depth >= 3 || !Std.isOfType(node, starling.display.DisplayObjectContainer))
			return;
		var container:starling.display.DisplayObjectContainer = cast node;
		for (i in 0...container.numChildren)
			hideShadows(container.getChildAt(i), depth + 1);
	}

	function pauseViews(node:starling.display.DisplayObjectContainer, depth:Int):Void {
		if (Std.isOfType(node, starling.StarlingView)) {
			pauseEarly(cast node);
			return;
		}
		if (depth >= 2)
			return;
		for (i in 0...node.numChildren) {
			var child = node.getChildAt(i);
			if (Std.isOfType(child, starling.display.DisplayObjectContainer))
				pauseViews(cast child, depth + 1);
		}
	}

	/** Animations that warn of danger keep playing: the pulsing explosive barrel, bombs and traps. */
	static final KEEP = ["BARREL", "BOMB", "EXPLOS", "TNT", "KEG", "POWDER", "TRAP"];

	/** Pauses a map prop's looping animation, unless it is one that warns of danger. True when it was paused here. */
	function freezeView(view:starling.StarlingView):Bool {
		var animation:starling.extensions.animate.Animation = @:privateAccess view.mAnimation;
		if (animation == null || !animation.isPlaying || animation.numFrames < 2 || frozenSet.exists(animation))
			return false;
		var name = view.name == null ? "" : view.name.toUpperCase();
		for (word in KEEP)
			if (name.indexOf(word) >= 0)
				return false;
		animation.pause();
		frozen.push(animation);
		frozenSet.set(animation, true);
		return true;
	}

	function pauseEarly(view:starling.StarlingView):Void {
		if (freezeView(view))
			early++;
	}


	/** Called every frame until the game's flags exist; cheap once applied. */
	public function tick():Void {
		if (on != applied)
			apply();
		// The attack data loads with the game: cut as soon as it exists.
		if (ultimatesWanted && !ultimatesCut)
			cutUltimates();
		if ((freezeOn || shadowsOn) && watched == null)
			watch();
		shadowData.tick();
		if (!freezeOn && !shadowsOn)
			return;
		if (ctx.state.floor == null)
			return;
		// A new floor: the old floor's scenery went with it; holding it here would keep it alive.
		if (ctx.state.floor != lastFloor)
			newFloor();
		var now = haxe.Timer.stamp();
		if (now < nextScan)
			return;
		nextScan = now + 5;
		try {
			var stage = starlingStage();
			if (stage == null)
				return;
			var beforeFrozen = frozen.length;
			walk(stage, 0);
			var stopped = frozen.length - beforeFrozen;
			stopped += early;
			early = 0;
			frozenTotal += stopped;
			if (stopped > 0 && (reported < 3 || reported % 50 == 0))
				ctx.log("scenery: froze " + stopped + " background animations (" + frozenTotal + " frozen so far)");
			if (stopped > 0)
				reported++;
		} catch (error:Dynamic) {
			nextScan = now + 60;
			ctx.log("Lighter scenery: scenery check failed: " + Std.string(error));
		}
	}

	function starlingStage():starling.display.DisplayObjectContainer {
		var facade:brain.facade.Facade = ctx.core.facade;
		var backend = facade == null ? null : @:privateAccess facade.mStarlingRenderingBackend;
		var layers = backend == null ? null : backend.starlingLayerManager;
		var instance:starling.core.Starling = layers == null ? null : @:privateAccess layers.mStarling;
		return instance == null ? null : instance.stage;
	}

	function walk(node:starling.display.DisplayObject, depth:Int):Void {
		if (node == null || depth > 40)
			return;
		// Looping map animations (arena crowds, torches, banners: props drawn as a StarlingView with an animation) stop
		// on their current frame. A prop the game tells to play again (one that breaks when hit) still plays.
		if (freezeOn && Std.isOfType(node, starling.StarlingView))
			freezeView(cast node);
		if (shadowsOn && node.visible && node.blendMode == "multiply") {
			node.visible = false;
			shadows.push(node);
			return;
		}
		if (Std.isOfType(node, starling.display.DisplayObjectContainer)) {
			var container:starling.display.DisplayObjectContainer = cast node;
			for (i in 0...container.numChildren)
				walk(container.getChildAt(i), depth + 1);
		}
	}

	function playAll():Void {
		for (animation in frozen)
			if (animation != null)
				animation.play();
		frozen = [];
		frozenSet = new haxe.ds.ObjectMap();
	}

	function apply():Void {
		var facade = ctx.core.facade;
		if (facade == null || facade.featureFlags == null)
			return;
		try {
			var flags = facade.featureFlags;
			if (on && !applied) {
				before = [for (name in FLAGS) flags.getFlagValue(name)];
				for (name in FLAGS)
					flags.setFlagOverrideValue(name, false);
				applied = true;
				ctx.log("Lighter scenery on: " + FLAGS.join(", ") + " off");
			} else if (!on && applied) {
				for (i in 0...FLAGS.length)
					flags.setFlagOverrideValue(FLAGS[i], before[i]);
				applied = false;
				ctx.log("Lighter scenery off: game extras restored");
			}
		} catch (error:Dynamic) {
			// Keep the game running as it is; report once and stop trying.
			applied = on;
			ctx.log("Lighter scenery could not switch the game's extras: " + Std.string(error));
		}
	}

	public function dispose():Void {
		setShadows(false);
		setUltimates(false);
		setFreeze(false);
		set(false);
	}
}
