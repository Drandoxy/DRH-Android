package android.boost;

import cpp.vm.Gc;


/**
 * One performance line per minute in the game log, to compare settings on the same PC. FPS alone hides the load
 * on a strong PC (it stays at the cap either way), so the line also has the real work done:
 * - cpu: the game process's CPU time over the minute, in percent of one core (all its threads; can pass 100);
 * - main loop: the share of time the game's frame work (from the start of a frame to its end) keeps the main
 *   thread busy, the rest being drawing and waiting for the screen.
 * Then average FPS, 1% low FPS, the worst frame, hitches (frames over 50 ms), the Haxe heap and the graphics
 * settings. FPS and hitches count only frames played (in town or on a floor): loading screens, where the game reads
 * and prepares a map and long frames are expected, are reported apart as their time and their long frames.
 * Cheap: a few time stamps per frame, sorted once a minute.
 */
class PerfLog {
	static inline final WINDOW_MS = 20000;

	var ctx:Context;
	var last = -1.;
	var started = -1.;
	var frames:Array<Float> = [];
	var loadingMs = 0.;
	var loadingHitches = 0;
	var cpuStart = -1.;
	var frameBegin = -1.;
	var busy = 0.;

	/** What the graphics settings really apply right now, for the log line. */
	public var status:Void->String;

	public function new(ctx:Context) {
		this.ctx = ctx;
	}

	/** The frame's work starts (highest priority on the stage) and ends (exit frame, lowest priority). */
	/** Time in the Starling world draw (Facade.syncStarlingWorld), added up by the game. **/
	public static var starlingMs = 0.;

	var renderMs = 0.;
	var renderBegin = -1.;
	var renderCpuBegin = 0.;
	var renderCpuMs = 0.;
	var drawCalls = 0;
	var drawFrames = 0;

	var treeStage:openfl.display.Stage;
	var treeLogged = new Map<String, Bool>();

	public function attach(stage:openfl.display.Stage):Void {
		treeStage = stage;
		// Drawing time: Lime's render event, around OpenFL's own handler (priority 0).
		var window = stage.window;
		if (window != null) {
			window.onRender.add(function(_) { renderBegin = haxe.Timer.stamp() * 1000; renderCpuBegin = Sys.cpuTime(); }, false, 1000);
			window.onRender.add(function(_) {
				if (renderBegin >= 0) {
					renderMs += haxe.Timer.stamp() * 1000 - renderBegin;
					renderCpuMs += (Sys.cpuTime() - renderCpuBegin) * 1000;
				}
				renderBegin = -1;
				var painter = starling.core.Starling.current == null ? null : starling.core.Starling.painter;
				if (painter != null) {
					drawCalls += painter.drawCount;
					drawFrames++;
				}
			}, false, -1000);
		}
		stage.addEventListener(openfl.events.Event.ENTER_FRAME, begin, false, 2000000001);
		stage.addEventListener(openfl.events.Event.EXIT_FRAME, end, false, -2000000001);
	}

	public function detach(stage:openfl.display.Stage):Void {
		stage.removeEventListener(openfl.events.Event.ENTER_FRAME, begin);
		stage.removeEventListener(openfl.events.Event.EXIT_FRAME, end);
	}

	function begin(_:openfl.events.Event):Void {
		frameBegin = haxe.Timer.stamp() * 1000;
	}

	function end(_:openfl.events.Event):Void {
		if (frameBegin >= 0)
			busy += haxe.Timer.stamp() * 1000 - frameBegin;
		frameBegin = -1;
	}

	/** Forgets the current minute, so a log switched back on does not count the time it was off. */
	public function restart():Void {
		last = -1;
		started = -1;
		frames = [];
		loadingMs = 0;
		loadingHitches = 0;
		frameBegin = -1;
		busy = 0;
	}

	var lastHeap = 0.;
	var gcRuns = 0;
	var gcHitches = 0;
	var gcWorst = 0.;
	/** Longest booster check (ms) in the window, set by Booster. **/
	public static var boostWorst = 0.;
	/** Longest run per booster part: pickup, removed children, orphan attacks, fps booster, potato. **/
	public static var partWorst = [0., 0., 0., 0., 0.];

	public function frame():Void {
		var now = haxe.Timer.stamp() * 1000;
		if (last >= 0) {
			var gap = now - last;
			// A gap over 5 s is a minimised window or a debugger, not a frame.
			if (gap < 5000) {
				if (loading()) {
					loadingMs += gap;
					if (gap > 50)
						loadingHitches++;
				} else {
					frames.push(gap);
					// A collection shows as the heap shrinking since the last frame.
					var heap:Float = cpp.vm.Gc.memInfo(cpp.vm.Gc.MEM_INFO_USAGE);
					if (lastHeap > 0 && heap < lastHeap) {
						gcRuns++;
						if (gap > 33) {
							gcHitches++;
							if (gap > gcWorst) gcWorst = gap;
						}
					}
					lastHeap = heap;
				}
			}
		}
		last = now;
		if (started < 0) {
			started = now;
			cpuStart = Sys.cpuTime();
			busy = 0;
		}
		if (now - started >= WINDOW_MS && frames.length > 0) {
			report(now - started);
			renderMs = 0;
			renderCpuMs = 0;
			gcRuns = 0;
			gcHitches = 0;
			gcWorst = 0;
			boostWorst = 0;
			partWorst = [0., 0., 0., 0., 0.];
			starlingMs = 0;
			drawCalls = 0;
			drawFrames = 0;
			started = now;
			frames = [];
			loadingMs = 0;
			loadingHitches = 0;
			cpuStart = Sys.cpuTime();
			busy = 0;
		}
	}

	function report(elapsed:Float):Void {
		var where = place();
		if (treeStage != null && !treeLogged.exists(where)) {
			treeLogged[where] = true;
			ctx.log(TreeStats.describe(treeStage) + ", " + where);
		}
		var total = 0.;
		var hitches = 0;
		var small = 0;
		for (gap in frames) {
			total += gap;
			if (gap > 50)
				hitches++;
			else if (gap > 20)
				small++;
		}
		var sorted = frames.copy();
		sorted.sort(function(a, b) return a < b ? 1 : a > b ? -1 : 0);
		var slowest = sorted.slice(0, Std.int(Math.max(1, sorted.length / 100)));
		var slowTotal = 0.;
		for (gap in slowest)
			slowTotal += gap;
		var average = frames.length * 1000 / total;
		var low = slowest.length * 1000 / slowTotal;
		var cpu = cpuStart < 0 ? -1 : (Sys.cpuTime() - cpuStart) * 1000 / elapsed * 100;
		ctx.log("perf: " + Math.round(elapsed / 1000) + " s, cpu " + Math.round(cpu) + "% of a core, main loop " + Math.round(busy / elapsed * 100)
			+ "% busy, " + round1(average) + " fps avg, 1% low " + round1(low) + " fps, worst "
			+ Math.round(sorted[0]) + " ms, " + hitches + " hitches >50 ms, " + small + " small hitches 20-50 ms, " + Math.round(Gc.memInfo64(Gc.MEM_INFO_USAGE) / 1048576)
			+ " MB heap, starling " + Math.round(starlingMs / elapsed * 100) + "% of time, render " + Math.round(renderMs / elapsed * 100) + "% of time (cpu " + Math.round(renderCpuMs / elapsed * 100) + "%), " + (drawFrames > 0 ? Math.round(drawCalls / drawFrames) : -1) + " draw calls/frame (" + openfl.display._internal.RenderStats.frameSplit() + "), gc " + gcRuns + " runs, " + gcHitches + " in frames >33 ms (worst " + Math.round(gcWorst) + " ms), booster worst " + Math.round(boostWorst) + " ms " + [for (x in partWorst) Math.round(x)].join("/") + ", threads " + starling.rendering.RenderWorkers.threads + " forks " + starling.rendering.RenderWorkers.statForks + " tasks " + starling.rendering.RenderWorkers.statTasks + " inline " + starling.rendering.RenderWorkers.statInline + " deferred " + starling.rendering.RenderWorkers.statDeferred + " mismatch " + starling.rendering.RenderWorkers.statMismatches + ", loading " + Math.round(loadingMs / 1000) + " s (" + loadingHitches + " long frames), " + (status == null ? "" : status() + ", ") + place());
		var top = openfl.display._internal.RenderStats.topRasters(6);
		if (top != "") ctx.log("perf raster: " + top);
		var ups = openfl.display._internal.RenderStats.topUploads(4);
		if (ups != "") ctx.log("perf upload: " + ups);
	}

	/** Between maps: neither in town nor on a floor (a loading screen). */
	public function loading():Bool {
		try {
			return !ctx.state.inTown && ctx.state.floor == null;
		} catch (error:Dynamic) {
			return false;
		}
	}

	function place():String {
		try {
			if (ctx.state.inTown)
				return "town";
			var floor = ctx.state.floor;
			return floor == null ? "loading" : (floor.map == null ? "floor" : floor.map) + " " + floor.number;
		} catch (error:Dynamic) {
			return "unknown";
		}
	}

	static function round1(value:Float):Float {
		return Math.round(value * 10) / 10;
	}
}
