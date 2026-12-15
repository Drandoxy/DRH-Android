package android;

#if android
/**
	Input event log to logcat (tag "DRHInput"), for diagnosing controls. Off unless built with
	-D input_debug: a log line on every press cost a log write mid-fight. Inlined away when off,
	the message strings are not even built.
**/
class InputDebug {
	public static inline function log(message:String):Void {
		#if input_debug
		trace("DRHInput " + Std.int(haxe.Timer.stamp() * 1000) % 100000 + " " + message);
		#end
	}
}
#end
