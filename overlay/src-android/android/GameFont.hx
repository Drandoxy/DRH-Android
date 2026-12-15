package android;

#if android
import flash.text.Font;
import flash.text.TextField;
import flash.text.TextFormat;

/**
	The game's own fonts for the Android-only UI (touch controls, bindings, layout editor): Fat
	Rhino, the chunky font of its buttons and headers, and Futura PT Bold, its body text. They
	come from the game's SWFs (SwfAsset registers them); until then "_sans" is used.
**/
class GameFont {
	static var sTitle:String;
	static var sBody:String;

	static function look():Void {
		if (sTitle != null && sBody != null) return;
		try {
			for (font in Font.enumerateFonts(false)) {
				var name = font.fontName;
				if (name == null) continue;
				var lower = name.toLowerCase();
				if (sTitle == null && lower.indexOf("rhino") >= 0) sTitle = name;
				if (lower.indexOf("futura") >= 0 && (sBody == null || lower.indexOf("pt") >= 0)) sBody = name;
			}
		} catch (e:Dynamic) {}
	}

	/** Sets a text field's format in the game's title (Fat Rhino) or body (Futura) font. **/
	public static function style(field:TextField, title:Bool, size:Float, color:Int):Void {
		look();
		// Everything in Fat Rhino, written in capitals (the player's choice); Futura is not used: the
		// game's export of it only holds the letters the game itself used
		var name = sTitle;
		field.embedFonts = name != null;
		field.defaultTextFormat = new TextFormat(name != null ? name : "_sans", Std.int(size), color, name == null);
		// Re-apply to the current text, which keeps the format it was set with
		field.text = field.text;
	}
}
#end
