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
	/** dev.json "perfDetail": per listener times, slow listener lines and the profiled windows (objects, caches,
	 * allocations). Off for players: the plain line per window stays. **/
	public static var detail = false;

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
		// Timing each listener and profiling every other window cost the players themselves frames (the
		// profiled windows ran about 20% slower): only with dev.json "perfDetail" on, for diagnosing
		openfl.display._internal.RenderStats.timeListeners = detail;
		treeStage = stage;
		// Drawing time: Lime's render event, around OpenFL's own handler (priority 0).
		var window = stage.window;
		if (window != null) {
			window.onRender.add(function(_) { renderBegin = haxe.Timer.stamp() * 1000; renderCpuBegin = Sys.cpuTime(); heapAtRender = heapNow(); }, false, 1000);
			window.onRender.add(function(_) {
				if (renderBegin >= 0) {
					renderMs += haxe.Timer.stamp() * 1000 - renderBegin;
					renderCpuMs += (Sys.cpuTime() - renderCpuBegin) * 1000;
				}
				renderBegin = -1;
				if (heapAtRender >= 0) {
					var grown = heapNow() - heapAtRender;
					if (grown > 0) allocRender += grown;
				}
				heapAtRender = -1;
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

	/** Heap growth inside the frame logic (enter frame to exit frame: game, mods) and inside drawing. **/
	var allocLogic = 0.;
	var allocRender = 0.;
	var heapAtLogic = -1.;
	var heapAtRender = -1.;

	/** Bytes allocated per game loop stage: real-clock work, logic, physics, pre-render, views, layers, Starling sync. **/
	public static var gameAlloc = [for (i in 0...16) 0.];
	static final GAME_PARTS = ["clock", "logic", "physics", "prerender", "views", "layers", "starling", "(starling layer update", "starling frame)", "[touch", "stage advance", "juggler", "prefork", "stage render", "finish forks", "finish frame]"];

	/** Bytes allocated by Starling enter-frame listeners, by class (profiled windows only). **/
	public static var listenerAlloc = new Map<String, Float>();

	public static inline function heap():Float {
		return cpp.vm.Gc.memInfo64(cpp.vm.Gc.MEM_INFO_CURRENT);
	}

	/** Adds the growth since start to a stage (a shrink is a collection and is skipped); returns the heap now. **/
	public static function alloc(part:Int, start:Float):Float {
		var now = heap();
		if (now > start) gameAlloc[part] += now - start;
		return now;
	}

	static inline function heapNow():Float {
		return cpp.vm.Gc.memInfo64(cpp.vm.Gc.MEM_INFO_CURRENT);
	}

	function begin(_:openfl.events.Event):Void {
		frameBegin = haxe.Timer.stamp() * 1000;
		heapAtLogic = heapNow();
	}

	function end(_:openfl.events.Event):Void {
		if (frameBegin >= 0)
			busy += haxe.Timer.stamp() * 1000 - frameBegin;
		frameBegin = -1;
		if (heapAtLogic >= 0) {
			var grown = heapNow() - heapAtLogic;
			// Shrunk: a collection ran inside, the growth is unknown
			if (grown > 0) allocLogic += grown;
		}
		heapAtLogic = -1;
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
	/** Bytes allocated in the window: heap growth between frames (a collection resets the base). **/
	var allocBytes = 0.;
	var lastCurrent = 0.;
	var gcHitches = 0;
	var gcWorst = 0.;
	/** Longest booster check (ms) in the window, set by Booster. **/
	public static var boostWorst = 0.;
	/** Longest run per booster part: pickup, removed children, orphan attacks, fps booster, potato. **/
	public static var partWorst = [0., 0., 0., 0., 0.];

	/** Per-frame snapshot of the renderer's running totals, to say what a long frame spent its time on. **/
	var hitchSnap = [0., 0., 0., 0., 0., 0., 0.];
	var hitchLines = 0;

	function hitchTotals():Array<Float> {
		var r = openfl.display._internal.RenderStats;
		return [r.displayMs, r.uploadMs, r.uploadCount, r.uploadMegapixels, r.textMs + r.vectorMs, r.textCount + r.vectorCount, renderMs];
	}

	function noteHitch(gap:Float, gc:Bool):Void {
		var now = hitchTotals();
		var d = [for (i in 0...now.length) Math.max(0, now[i] - hitchSnap[i])];
		hitchSnap = now;
		if (gap <= 40 || hitchLines >= 20) return;
		hitchLines++;
		ctx.log("perf hitch: " + Math.round(gap) + " ms, render " + Math.round(d[6]) + " ms (display list " + Math.round(d[0])
			+ "), uploads " + Std.int(d[2]) + " (" + round1(d[3]) + " MP, " + Math.round(d[1]) + " ms), raster " + Std.int(d[5]) + " ("
			+ Math.round(d[4]) + " ms)" + (gc ? ", gc" : "") + ", " + place());
	}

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
					noteHitch(gap, lastHeap > 0 && heap < lastHeap);
					if (lastHeap > 0 && heap < lastHeap) {
						gcRuns++;
						if (gap > 33) {
							gcHitches++;
							if (gap > gcWorst) gcWorst = gap;
						}
					}
					lastHeap = heap;
					// Allocation: growth of the live heap (garbage included); a drop is a collection
					var current = heapNow();
					if (lastCurrent > 0 && current > lastCurrent) allocBytes += current - lastCurrent;
					lastCurrent = current;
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
			allocBytes = 0;
			allocLogic = 0;
			allocRender = 0;
			gcHitches = 0;
			gcWorst = 0;
			hitchLines = 0;
			hitchSnap = hitchTotals();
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
		ctx.log("perf: " + Math.round(elapsed / 1000) + " s" + (openfl.display._internal.RenderStats.profile ? " (profiled)" : "") + ", cpu " + Math.round(cpu) + "% of a core, main loop " + Math.round(busy / elapsed * 100)
			+ "% busy, " + round1(average) + " fps avg, 1% low " + round1(low) + " fps, worst "
			+ Math.round(sorted[0]) + " ms, " + hitches + " hitches >50 ms, " + small + " small hitches 20-50 ms, " + Math.round(Gc.memInfo64(Gc.MEM_INFO_USAGE) / 1048576)
			+ " MB heap, starling " + Math.round(starlingMs / elapsed * 100) + "% of time, render " + Math.round(renderMs / elapsed * 100) + "% of time (cpu " + Math.round(renderCpuMs / elapsed * 100) + "%), " + (drawFrames > 0 ? Math.round(drawCalls / drawFrames) : -1) + " draw calls/frame (" + openfl.display._internal.RenderStats.frameSplit() + "), gc " + gcRuns + " runs, alloc " + Math.round(allocBytes / 1048576 / (elapsed / 1000)) + " MB/s (logic " + Math.round(allocLogic / 1048576 / (elapsed / 1000)) + ", drawing " + Math.round(allocRender / 1048576 / (elapsed / 1000)) + "), " + gcHitches + " in frames >33 ms (worst " + Math.round(gcWorst) + " ms), booster worst " + Math.round(boostWorst) + " ms " + [for (x in partWorst) Math.round(x)].join("/") + ", threads " + starling.rendering.RenderWorkers.threads + " forks " + starling.rendering.RenderWorkers.statForks + " tasks " + starling.rendering.RenderWorkers.statTasks + " inline " + starling.rendering.RenderWorkers.statInline + " deferred " + starling.rendering.RenderWorkers.statDeferred + " mismatch " + starling.rendering.RenderWorkers.statMismatches + ", loading " + Math.round(loadingMs / 1000) + " s (" + loadingHitches + " long frames), " + (status == null ? "" : status() + ", ") + place());
		// Every other window is profiled (objects, cache redraws); the others measure without its own cost
		var profiled = openfl.display._internal.RenderStats.profile;
		ctx.log("perf game alloc MB/s: " + [for (i in 0...gameAlloc.length) GAME_PARTS[i] + " " + Math.round(gameAlloc[i] / 1048576 / (elapsed / 1000) * 10) / 10].join(", "));
		gameAlloc = [for (i in 0...16) 0.];
		var top = [for (k in listenerAlloc.keys()) {k: k, v: listenerAlloc.get(k)}];
		top.sort((a, b) -> b.v > a.v ? 1 : (b.v < a.v ? -1 : 0));
		var flash = openfl.display._internal.RenderStats.topListeners(8, elapsed / 1000);
		if (flash != "")
			ctx.log("perf enter-frame listener alloc MB/s: " + flash);
		if (top.length > 0)
			ctx.log("perf starling listener alloc MB/s: " + [for (i in 0...Std.int(Math.min(8, top.length))) top[i].k + " " + Math.round(top[i].v / 1048576 / (elapsed / 1000) * 10) / 10].join(", "));
		listenerAlloc = new Map();
		ctx.log("perf auto cache: " + openfl.display._internal.AutoCache.summary());
		if (profiled) {
			ctx.log("perf caches redrawn: " + openfl.display._internal.RenderStats.topCaches(8));
			ctx.log("perf objects: " + openfl.display._internal.RenderStats.topNodes(25, frames.length));
		} else
			{ openfl.display._internal.RenderStats.topNodes(0, 1); openfl.display._internal.RenderStats.topCaches(0); }
		openfl.display._internal.RenderStats.profile = detail && !profiled;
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
