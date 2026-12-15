package openfl.filesystem._internal;

#if android
import lime.system.JNI;

/**
	The APK's assets as a read-only folder for openfl.filesystem.File on Android:
	File.applicationDirectory is ROOT, and paths under it are answered from the APK
	through org.drh.steam.ApkFiles (the game's Java module). File.url gives the relative
	asset path, which Lime's loaders read from the APK.
**/
@:noCompletion class AndroidAssets
{
	public static inline final ROOT = "/android_asset";

	static var jKind:Dynamic;
	static var jList:Dynamic;
	static var jCached:Dynamic;
	static var sKinds = new Map<String, Int>();

	/** The asset path for a native path under ROOT, or null. **/
	public static function relative(path:String):String
	{
		if (path == null) return null;
		path = StringTools.replace(path, "\\", "/");
		if (path == ROOT) return "";
		if (!StringTools.startsWith(path, ROOT + "/")) return null;
		path = haxe.io.Path.normalize(path.substr(ROOT.length + 1));
		while (StringTools.endsWith(path, "/")) path = path.substr(0, path.length - 1);
		return path;
	}

	public static function kind(relativePath:String):Int
	{
		if (relativePath == "") return 2;
		var cached = sKinds.get(relativePath);
		if (cached != null) return cached;
		bind();
		var result:Int = jKind == null ? 0 : jKind(relativePath);
		sKinds.set(relativePath, result);
		return result;
	}

	public static function list(relativePath:String):Array<String>
	{
		bind();
		if (jList == null) return [];
		var names:String = jList(relativePath);
		return names == null || names == "" ? [] : names.split("\n");
	}

	/** A copy on disk for opening by path, or null. **/
	public static function cachedCopy(relativePath:String):String
	{
		bind();
		if (jCached == null) return null;
		var path:String = jCached(relativePath);
		return path == null || path == "" ? null : path;
	}

	static function bind():Void
	{
		if (jKind != null) return;
		try
		{
			jKind = JNI.createStaticMethod("org/drh/steam/ApkFiles", "kind", "(Ljava/lang/String;)I");
			jList = JNI.createStaticMethod("org/drh/steam/ApkFiles", "list", "(Ljava/lang/String;)Ljava/lang/String;");
			jCached = JNI.createStaticMethod("org/drh/steam/ApkFiles", "cached", "(Ljava/lang/String;)Ljava/lang/String;");
		}
		catch (e:Dynamic)
		{
			lime.utils.Log.warn("AndroidAssets: " + e);
		}
	}
}
#end
