package android;

#if android
import flash.display.DisplayObject;
import flash.display.DisplayObjectContainer;
import flash.text.TextField;

/** Logs the loading screen's display tree once (alpha, blend, text layout), for diagnosing. **/
class LoadingScreenDebug {
	static var sDone = false;

	public static function dump(root:DisplayObject):Void {
		if (sDone || root == null) return;
		sDone = true;
		walk(root, 0);
	}

	static function walk(o:DisplayObject, depth:Int):Void {
		if (depth > 7) return;
		var line = StringTools.lpad("", " ", depth * 2) + o.name + " " + Type.getClassName(Type.getClass(o)) + " a=" + o.alpha + " vis="
			+ o.visible + " blend=" + o.blendMode + " pos=" + Math.round(o.x) + "," + Math.round(o.y) + " size=" + Math.round(o.width) + "x"
			+ Math.round(o.height) + (o.filters != null && o.filters.length > 0 ? " filters=" + o.filters.length : "")
			+ (o.cacheAsBitmap ? " cab" : "");
		if (Std.isOfType(o, TextField)) {
			var t:TextField = cast o;
			var f = t.getTextFormat();
			line += " text='" + t.text + "' font=" + f.font + " size=" + f.size + " align=" + f.align + " embed=" + t.embedFonts + " autoSize="
				+ t.autoSize + " textH=" + Math.round(t.textHeight) + " lines=" + t.numLines + " wrap=" + t.wordWrap;
		}
		trace("LOADDBG " + line);
		if (Std.isOfType(o, DisplayObjectContainer)) {
			var c:DisplayObjectContainer = cast o;
			for (i in 0...c.numChildren) walk(c.getChildAt(i), depth + 1);
		}
	}
}
#end
