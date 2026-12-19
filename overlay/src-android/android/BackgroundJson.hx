package android;

#if android
import flash.events.Event;
import sys.thread.Deque;
import sys.thread.Thread;

private typedef Job = {
	text:String,
	value:Dynamic,
	error:Dynamic,
	done:Dynamic->Dynamic->Void
}

/**
	Reads big server replies on a thread. An account reply is the whole inventory, up to 1 MB of text: read on the
	main thread it held up the game at every chest opened or weapon sold. Replies are handed over in the order they
	came, on the main thread, at the start of a frame.
**/
class BackgroundJson {
	/** Shorter replies are read at once (under 1 ms). **/
	public static inline final MIN_CHARS = 40000;

	static var jobs:Deque<Job>;
	static final finished:Deque<Job> = new Deque();
	static var waiting = 0;

	/** `done(value, error)` is called on the main thread. **/
	public static function decode(text:String, done:Dynamic->Dynamic->Void):Void {
		if (jobs == null) {
			jobs = new Deque();
			Thread.create(loop);
		}
		if (waiting++ == 0)
			flash.Lib.current.stage.addEventListener(Event.ENTER_FRAME, deliver);
		jobs.add({text: text, value: null, error: null, done: done});
	}

	static function loop():Void {
		while (true) {
			var job = jobs.pop(true);
			try {
				job.value = json.JsonCodec.decode(job.text);
			} catch (e:Dynamic) {
				job.error = e == null ? "unreadable reply" : e;
			}
			job.text = null;
			finished.add(job);
		}
	}

	/** One reply a frame: what the game does with it (the inventory, the screens) is work of its own. **/
	static function deliver(_:Event):Void {
		var job = finished.pop(false);
		if (job == null)
			return;
		if (--waiting == 0)
			flash.Lib.current.stage.removeEventListener(Event.ENTER_FRAME, deliver);
		job.done(job.value, job.error);
	}
}
#end
