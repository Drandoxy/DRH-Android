package android.boost;

import openfl.events.Event;

/**
 * Game Booster's FPS parts, always on in the Android build (a phone has far less GPU and CPU than
 * a PC): FPS Booster (glow/blur/shadow filters out of skills and ultimates) and no multiply-blend
 * shadow layers, plus its leak fixes and memory clean-up. Animations themselves are never cut.
 */
class Booster {
	static var sStarted = false;
	static var ctx:Context;
	static var booster:FpsBooster;
	static var potato:PotatoMode;
	static var pickupPop:PickupPopFix;
	static var removedChildren:RemovedChildrenFix;
	static var orphanAttacks:OrphanAttackFix;
	static var perf:PerfLog;
	static var stageRef:openfl.display.Stage;
	static var nextWork = 0;
	static var nextRemovedCheck = 0;
	/** The Game Booster mod runs: the parts it has too stay off here. */
	static var modBooster = false;

	public static function start(facade:facade.DBFacade, stage:openfl.display.Stage):Void {
		if (sStarted || facade == null || stage == null)
			return;
		sStarted = true;
		stageRef = stage;
		android.DevFlags.load();
		android.DevFlags.test(facade, stage);
		ctx = new Context(facade);
		requestHighRefresh();
		startPerfHints(stage);
		// The Game Booster mod does these same parts, with its own settings: two copies would fight
		// (its off switches would be undone here every 0.1 s), so with the mod running they are left to it.
		modBooster = modding.Host.isRunning("game_booster");
		if (modBooster)
			ctx.log("Game Booster mod running: its FPS parts and fixes are used instead of the built-in ones");
		else try {
			pickupPop = new PickupPopFix(ctx);
			pickupPop.apply();
			removedChildren = new RemovedChildrenFix(ctx);
			orphanAttacks = new OrphanAttackFix(ctx);
			booster = new FpsBooster(ctx);
			booster.set(true);
			// Only the shading comes out (glow, blur and drop-shadow filters above, multiply-blend shadow layers
			// here): every animation plays, ultimates in full, scenery and town animations moving. Freezing
			// or cutting them is the Game Booster mod's, for players who choose it.
			potato = new PotatoMode(ctx);
			potato.setShadows(true);
		} catch (e:Dynamic) {
			ctx.log("start failed: " + Std.string(e));
		}
		// A performance line every 20 s in logcat (tag trace, "boost: perf:"), for measuring.
		perf = new PerfLog(ctx);
		if (booster != null)
			perf.status = booster.status;
		perf.attach(stage);
		stage.addEventListener(Event.ENTER_FRAME, onFrame);
	}

	/** The screen's highest refresh rate (requestHighRefresh), 0 until known. */
	public static var topRefreshRate:Float = 0;

	/** High refresh screens (the 11T Pro has 120 Hz): unlock them so FPS settings above 60 work. */
	static function requestHighRefresh():Void {
		try {
			var request = lime.system.JNI.createStaticMethod("org/drh/steam/DisplayRate", "requestHighest", "()F");
			var hz:Float = request();
			if (hz > 0) topRefreshRate = hz;
			ctx.log("display refresh up to " + hz + " Hz");
		} catch (e:Dynamic) {
			ctx.log("display refresh request failed: " + Std.string(e));
		}
	}

	static var hintReport:Dynamic;
	static var hintTarget:Dynamic;
	static var hintFps = 0.;
	static var frameStart = -1.;

	/** Android performance hints (ADPF): reports the game thread's work per frame against the frame budget. **/
	static var hintSkipped:Int = 0;

	static function startPerfHints(stage:openfl.display.Stage):Void {
		try {
			var start = lime.system.JNI.createStaticMethod("org/drh/steam/PerfHint", "start", "(I)Z");
			hintFps = stage.frameRate;
			if (!start(Math.round(Math.min(hintFps, 240))))
				return;
			hintReport = lime.system.JNI.createStaticMethod("org/drh/steam/PerfHint", "report", "(I)V");
			hintTarget = lime.system.JNI.createStaticMethod("org/drh/steam/PerfHint", "target", "(I)V");
			stage.addEventListener(openfl.events.Event.ENTER_FRAME, function(_) frameStart = haxe.Timer.stamp(), false, 100000);
			stage.window.onRender.add(function(_) {
				if (frameStart < 0)
					return;
				var micros = Math.round((haxe.Timer.stamp() - frameStart) * 1000000);
				frameStart = -1;
				// A frame with time to spare says little: one in eight of those, and every one that comes near the limit
				if (micros * hintFps > 700000 || (++hintSkipped & 7) == 0)
					hintReport(micros);
				if (stage.frameRate != hintFps) {
					hintFps = stage.frameRate;
					hintTarget(Math.round(Math.min(hintFps, 240)));
				}
			}, false, -2000);
			ctx.log("performance hints on");
		} catch (e:Dynamic) {
			ctx.log("performance hints failed: " + Std.string(e));
		}
	}

	static var checkTurn = false;
	static var wasLoading = false;

	static inline function timed(part:Int, f:() -> Void):Void {
		var t = haxe.Timer.stamp();
		f();
		var ms = (haxe.Timer.stamp() - t) * 1000;
		if (ms > PerfLog.partWorst[part])
			PerfLog.partWorst[part] = ms;
	}

	/** A full collection while a loading screen is up, so the next floor starts with a clean heap. The score screen
		has no floor either, but nothing hides a pause there: it froze for up to 70 ms as it opened. **/
	static function gcOnLoad():Void {
		var loading = perf.loading()
			&& (!distributedObjects.DistributedDungeonSummary.showing || ctx.core.facade.mainStateMachine.currentStateName == "LoadingScreenState");
		if (loading && !wasLoading) {
			var t = haxe.Timer.stamp();
			cpp.vm.Gc.run(true);
			ctx.log("collected during loading: " + Math.round((haxe.Timer.stamp() - t) * 1000) + " ms");
		}
		wasLoading = loading;
	}

	static function onFrame(_):Void {
		perf.frame();
		var now = openfl.Lib.getTimer();
		if (now < nextWork)
			return;
		nextWork = now + 100;
		var t0 = haxe.Timer.stamp();
		try {
			if (modBooster) {
				gcOnLoad();
				return;
			}
			timed(0, () -> pickupPop.apply());
			// The two tree checks take turns, 2.5 s apart, so they never land in the same frame.
			if (now >= nextRemovedCheck) {
				nextRemovedCheck = now + 2500;
				checkTurn = !checkTurn;
				if (checkTurn)
					timed(1, () -> removedChildren.tick());
				else
					timed(2, () -> orphanAttacks.tick());
			}
			timed(3, () -> booster.tick());
			timed(4, () -> potato.tick());
			gcOnLoad();
		} catch (e:Dynamic) {
			ctx.log("tick failed: " + Std.string(e));
		}
		var took = (haxe.Timer.stamp() - t0) * 1000;
		if (took > PerfLog.boostWorst) PerfLog.boostWorst = took;
	}
}
