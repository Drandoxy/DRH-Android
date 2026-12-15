package org.drh.steam;

import android.util.Log;

import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicInteger;

import in.dragonbra.javasteam.steam.handlers.steamauthticket.TicketInfo;

import org.haxe.extension.Extension;

/**
 * JNI surface for com.amanitadesign.steam.AndroidSteam (Haxe). Called on the game thread;
 * nothing here blocks it.
 *
 *   start()                          logs on with the saved token, or opens LoginActivity
 *   getSteamId() / getPersonaName()  SteamID64 as decimal text / persona name ("" until logged on)
 *   requestWebApiTicket(app, id)     starts a request, returns a handle > 0, or 0
 *   pollTicket()                     "" while pending, else "handle|EResult|lowercase hex"
 *   cancelTicket(handle)             drops the ticket from Steam's active auth list
 *   shutdown()                       logs off
 */
public final class SteamBridge {
	private static final String TAG = "DRHSteam";
	private static final int RESULT_OK = 1;
	private static final int RESULT_FAIL = 2;

	private static final AtomicInteger nextHandle = new AtomicInteger(1);
	private static final Map<Integer, TicketInfo> tickets = new ConcurrentHashMap<>();
	private static final ConcurrentLinkedQueue<String> finished = new ConcurrentLinkedQueue<>();

	private SteamBridge() {}

	public static boolean start() {
		if (Extension.mainContext == null) return false;
		SteamSession.get(Extension.mainContext).start();
		return true;
	}

	public static String getSteamId() {
		SteamSession s = SteamSession.peek();
		return s == null ? "" : s.steamId;
	}

	public static String getPersonaName() {
		SteamSession s = SteamSession.peek();
		return s == null ? "" : s.personaName;
	}

	public static int requestWebApiTicket(int appId, String identity) {
		SteamSession session = SteamSession.peek();
		if (session == null) return 0;
		int handle = nextHandle.getAndIncrement();
		Thread t = new Thread(() -> {
			try {
				// The game asks right away; wait while the user logs in on LoginActivity.
				// A failed or closed login is not the end: the login screen comes back with the
				// error, and the game keeps waiting ("WAITING FOR STEAM...") until the user logs in.
				while (session.state != SteamSession.STATE_LOGGED_ON) {
					if (session.state == SteamSession.STATE_FAILED && session.cancelledByUser) {
						throw new IllegalStateException(session.lastError);
					}
					if (session.state == SteamSession.STATE_FAILED && !session.loginScreenOpen) {
						session.showLogin(session.lastError);
					}
					Thread.sleep(250);
				}
				// The persona name comes in its own message just after logon; the game reads it
				// together with the ticket.
				for (int i = 0; i < 20 && (session.personaName == null || session.personaName.isEmpty()); i++) Thread.sleep(150);
				// Right after the first login Steam can take a moment before it hands out tickets.
				TicketInfo info = null;
				for (int attempt = 1; info == null; attempt++) {
					try {
						info = session.requestTicket(appId, identity);
					} catch (Exception e) {
						if (attempt >= 5) throw e;
						Log.w(TAG, "Auth ticket attempt " + attempt + " failed, retrying: " + SteamSession.rootMessage(e));
						Thread.sleep(2000);
						while (session.state != SteamSession.STATE_LOGGED_ON) Thread.sleep(250);
					}
				}
				tickets.put(handle, info);
				finished.add(handle + "|" + RESULT_OK + "|" + hex(SteamSession.trimTicket(info.getTicket())));
			} catch (Exception e) {
				Log.w(TAG, "Auth ticket failed: " + SteamSession.rootMessage(e));
				finished.add(handle + "|" + RESULT_FAIL + "|");
			}
		}, "DRH-Steam-ticket");
		t.setDaemon(true);
		t.start();
		return handle;
	}

	public static String pollTicket() {
		String done = finished.poll();
		return done == null ? "" : done;
	}

	public static boolean cancelTicket(int handle) {
		TicketInfo info = tickets.remove(handle);
		if (info == null) return false;
		info.close();
		return true;
	}

	public static void shutdown() {
		for (TicketInfo info : tickets.values()) info.close();
		tickets.clear();
		SteamSession s = SteamSession.peek();
		if (s != null) s.shutdown();
	}

	private static String hex(byte[] bytes) {
		char[] digits = "0123456789abcdef".toCharArray();
		char[] out = new char[bytes.length * 2];
		for (int i = 0; i < bytes.length; i++) {
			out[i * 2] = digits[(bytes[i] >> 4) & 0xF];
			out[i * 2 + 1] = digits[bytes[i] & 0xF];
		}
		return new String(out);
	}
}
