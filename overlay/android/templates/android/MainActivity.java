package ::APP_PACKAGE::;

import android.os.Bundle;

/** Lime's MainActivity, plus the game staying connected in the background (org.drh.steam.Background). */
public class MainActivity extends org.haxe.lime.GameActivity {
	static {
		// Read by SDL when its video starts, so before any native code runs.
		org.drh.steam.Background.beforeSdl();
	}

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
		super.onCreate(state);
	}

	@Override protected void onPause() {
		super.onPause();
		org.drh.steam.Background.paused(this);
	}

	@Override protected void onResume() {
		super.onResume();
		org.drh.steam.Background.resumed(this);
	}
}
