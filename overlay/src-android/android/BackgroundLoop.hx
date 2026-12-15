package android;

import openfl.display.Stage;

/**
	The game in the background: nothing is drawn and the frame rate drops to BACKGROUND_FPS while
	Android lets it run; a graphics context lost meanwhile reloads the game (android.Reload).
**/
class BackgroundLoop {
	static inline final BACKGROUND_FPS = 10;

	static var stage:Stage;
	static var hidden = false;
	static var savedRate = 60.;

	public static function install(s:Stage):Void {
		stage = s;
		var window = lime.app.Application.current.window;
		window.onMinimize.add(onHide);
		window.onRestore.add(onShow);
		window.onFocusIn.add(onShow);
		// Some phones lose the graphics context while the game is in the background: the world and
		// the HUD then come back black or broken. The game reloads straight back in instead.
		window.onRenderContextLost.add(onContextLost);
		window.onRenderContextRestored.add(onContextRestored);
		// Ahead of OpenFL's own render listener: a hidden window draws nothing.
		window.onRender.add(onRender, false, 100000);
	}

	static function onRender(_):Void {
		if (!hidden)
			return;
		lime.app.Application.current.window.onRender.cancel();
		// The game set its frame rate while hidden (its settings load, a menu): that is the rate to go
		// back to, and the background one stays.
		if (stage.frameRate != BACKGROUND_FPS) {
			savedRate = stage.frameRate;
			stage.frameRate = BACKGROUND_FPS;
		}
	}

	static var contextLost = false;

	static function onContextLost():Void {
		trace("background: graphics context lost");
		contextLost = true;
	}

	static function onContextRestored(_):Void {
		if (!contextLost)
			return;
		contextLost = false;
		trace("background: graphics context restored, reloading the game");
		Reload.automatic();
	}

	static function onHide():Void {
		if (hidden)
			return;
		hidden = true;
		savedRate = stage.frameRate;
		stage.frameRate = BACKGROUND_FPS;
		trace("background: running at " + BACKGROUND_FPS + " fps, not drawing");
		// The app may be closed from here without warning: the mods' buffered log lines go to the file now.
		ModLog.flush();
		// Small in the background: a full collection gives the freed heap back to Android, so the
		// game is less likely to be the app it closes when memory runs short. Nothing is on screen.
		try {
			cpp.vm.Gc.run(true);
			cpp.vm.Gc.compact();
		} catch (e:Dynamic) {}
	}

	static function onShow():Void {
		if (!hidden)
			return;
		hidden = false;
		// Only the background rate is undone: a rate the game chose since stays.
		if (stage.frameRate == BACKGROUND_FPS)
			stage.frameRate = savedRate;
		trace("background: back in front at " + savedRate + " fps");
	}
}
