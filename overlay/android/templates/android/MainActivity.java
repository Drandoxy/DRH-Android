package ::APP_PACKAGE::;

import android.os.Bundle;

/**
 * Lime's MainActivity. The game no longer keeps running in the background (the player's choice):
 * it pauses like any app and closes normally; a connection lost meanwhile reloads it
 * (SocketErrorState, android.Reload).
 */
public class MainActivity extends org.haxe.lime.GameActivity {

	/** True once the game has started in this process. */
	private static boolean sStarted;

	@Override protected void onCreate(Bundle state) {
		// Opened again while the process lived on (closed from recents with the background service
		// running): the game's native side cannot start twice in one process (old screen objects,
		// lost textures, no touch controls), so start the whole app afresh instead.
		if (sStarted) {
			android.util.Log.w("DRH", "Game opened again in a running process: restarting the app");
			android.content.Intent restart = new android.content.Intent(this, org.drh.steam.RestartActivity.class);
			restart.putExtra("pid", android.os.Process.myPid());
			restart.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK);
			startActivity(restart);
			android.os.Process.killProcess(android.os.Process.myPid());
			return;
		}
		sStarted = true;
		// The loading image and the login and mods screens over the game: portrait, unless auto-rotate
		// is on (Splash); the game turns back to landscape when Play is pressed (Splash.hide).
		org.drh.steam.Splash.orientSplash(this);
		super.onCreate(state);
		// Icon and spinner until the login or mods screen is up, not the empty game surface
		org.drh.steam.Splash.show(this);
	}

	@Override protected void onResume() {
		super.onResume();
		// Back from the background: the screen's high refresh rate again (Android may reset it)
		org.drh.steam.DisplayRate.reapply(this);
	}



	/**
	 * SDL asks for an orientation from the window's shape when it creates it (landscape), which turned a
	 * portrait-locked phone sideways while the launcher was still up. The launcher's rule (Splash) decides
	 * instead: the device's own orientation until Play, landscape from then on (Splash.hide).
	 */
	@Override public void setOrientationBis(int w, int h, boolean resizable, String hint) {}
}
