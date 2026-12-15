package ::APP_PACKAGE::;

import android.os.Bundle;

/** Lime's MainActivity, plus the game staying connected in the background (org.drh.steam.Background). */
public class MainActivity extends org.haxe.lime.GameActivity {
	static {
		// Read by SDL when its video starts, so before any native code runs.
		org.drh.steam.Background.beforeSdl();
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
