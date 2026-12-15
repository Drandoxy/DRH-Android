package org.drh.steam;

import android.view.InputDevice;

/** Game controllers Android knows about, for the game's controller status icon (android.ControllerStatus). */
public final class Controllers {
	private Controllers() {}

	/** Connected game controllers, one "name" per line (keyboards with a d-pad are left out). */
	public static String list() {
		StringBuilder out = new StringBuilder();
		for (int id : InputDevice.getDeviceIds()) {
			InputDevice device = InputDevice.getDevice(id);
			if (device == null || device.isVirtual()) continue;
			int sources = device.getSources();
			boolean gamepad = (sources & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD;
			boolean joystick = (sources & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK;
			if (!gamepad && !joystick) continue;
			if (out.length() > 0) out.append('\n');
			out.append(device.getName());
		}
		return out.toString();
	}

	/**
	 * Input devices that are not game controllers (keyboards, touch screens...), one name per
	 * line. SDL also opens keyboards that have a d-pad (the emulator's "qwerty2") as controllers;
	 * the game ignores controllers with these names.
	 */
	public static String others() {
		StringBuilder out = new StringBuilder();
		for (int id : InputDevice.getDeviceIds()) {
			InputDevice device = InputDevice.getDevice(id);
			if (device == null) continue;
			int sources = device.getSources();
			if ((sources & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD) continue;
			if ((sources & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK) continue;
			if (out.length() > 0) out.append('\n');
			out.append(device.getName());
		}
		return out.toString();
	}

	/** Asks SDL to look for controllers again (connects new ones, drops gone ones). */
	public static void rescan() {
		try {
			Class.forName("org.libsdl.app.SDLControllerManager").getMethod("pollInputDevices").invoke(null);
		} catch (Exception e) {
			android.util.Log.w("DRHPad", "Controller rescan failed: " + e);
		}
	}
}
