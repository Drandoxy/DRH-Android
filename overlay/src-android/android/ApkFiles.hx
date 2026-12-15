package android;

#if android
import lime.system.JNI;

/**
	The folder that stands in for the program folder on Android: the APK's lib/ bundles and
	Resources/ffdec_fonts/, copied to internal storage by org.drh.steam.ApkFiles on first use.
**/
class ApkFiles {
	static var sRoot:String;

	public static function root():String {
		if (sRoot == null) {
			try {
				var extract:Dynamic = JNI.createStaticMethod("org/drh/steam/ApkFiles", "extract", "()Ljava/lang/String;");
				sRoot = extract();
			} catch (e:Dynamic) {
				brain.logger.Logger.error("ApkFiles: " + Std.string(e));
			}
			if (sRoot == null) sRoot = "";
		}
		return sRoot;
	}
}
#end
