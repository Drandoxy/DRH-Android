package org.drh.steam;

import android.app.Activity;
import android.app.Application;
import android.content.Context;
import android.os.Bundle;
import android.content.Intent;
import android.util.Log;

import java.io.Closeable;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.TimeUnit;

import in.dragonbra.javasteam.enums.EResult;
import in.dragonbra.javasteam.steam.authentication.AuthPollResult;
import in.dragonbra.javasteam.steam.authentication.AuthSessionDetails;
import in.dragonbra.javasteam.steam.authentication.AuthenticationException;
import in.dragonbra.javasteam.steam.authentication.CredentialsAuthSession;
import in.dragonbra.javasteam.steam.authentication.AuthSession;
import in.dragonbra.javasteam.steam.authentication.IAuthenticator;
import in.dragonbra.javasteam.steam.authentication.QrAuthSession;
import in.dragonbra.javasteam.steam.handlers.steamauthticket.SteamAuthTicket;
import in.dragonbra.javasteam.steam.handlers.steamauthticket.TicketInfo;
import in.dragonbra.javasteam.steam.handlers.steamuser.LogOnDetails;
import in.dragonbra.javasteam.steam.handlers.steamuser.SteamUser;
import in.dragonbra.javasteam.steam.handlers.steamuser.callback.AccountInfoCallback;
import in.dragonbra.javasteam.steam.handlers.steamuser.callback.LoggedOffCallback;
import in.dragonbra.javasteam.steam.handlers.steamuser.callback.LoggedOnCallback;
import in.dragonbra.javasteam.networking.steam3.ProtocolTypes;
import in.dragonbra.javasteam.steam.discovery.ServerRecord;
import in.dragonbra.javasteam.steam.steamclient.SteamClient;
import in.dragonbra.javasteam.steam.steamclient.configuration.SteamConfiguration;
import in.dragonbra.javasteam.steam.steamclient.callbackmgr.CallbackManager;
import in.dragonbra.javasteam.steam.steamclient.callbacks.ConnectedCallback;
import in.dragonbra.javasteam.steam.steamclient.callbacks.DisconnectedCallback;
import in.dragonbra.javasteam.util.log.LogListener;
import in.dragonbra.javasteam.util.log.LogManager;

/**
 * One Steam client session for the game, made with JavaSteam.
 *
 * The phone logs in to Steam as the user, the way the Steam client does: with the username and
 * password once (plus Steam Guard), then with the refresh token Steam gives back. While the game
 * runs the session stays connected, because Steam checks a ticket against the live session that
 * registered it. Only the account id, persona name and WebApi auth tickets are used.
 */
final class SteamSession {
	private static final String TAG = "DRHSteam";

	static final int STATE_IDLE = 0;
	static final int STATE_CONNECTING = 1;
	static final int STATE_NEEDS_LOGIN = 2;
	static final int STATE_LOGGED_ON = 3;
	static final int STATE_FAILED = 4;

	private static SteamSession instance;

	private final Context context;
	private final TokenStore store;
	private SteamClient client;
	private CallbackManager manager;
	private final List<Closeable> subscriptions = new ArrayList<>();
	private Thread loop;
	private volatile boolean running;

	volatile int state = STATE_IDLE;
	volatile String lastError = "";
	volatile String steamId = "";
	volatile String personaName = "";

	/** Credentials typed in LoginActivity, used on the next connect. */
	private volatile String pendingUser;
	private String pendingPassword;
	private IAuthenticator pendingAuthenticator;
	private volatile boolean pendingQr;
	private LoginActivity.Listener loginListener;

	/** The QR code's URL while a QR login is waiting for the Steam Mobile app. */
	private volatile String qrUrl;

	/** True from showLogin until the login screen is closed. */
	volatile boolean loginScreenOpen;

	/** True while a password or QR login waits for Steam: a reconnect then keeps it, not a new one. */
	private volatile boolean authInProgress;

	/** Bumped by every new login attempt; an older QR wait sees it and stops quietly. */
	private volatile int loginGen;

	private static final class LoginReplaced extends Exception {
		LoginReplaced() {
			super("replaced by a newer login");
		}
	}

	private SteamSession(Context context) {
		// JavaSteam's own log, in logcat under DRHSteam (debug output only in debug builds).
		LogManager.addListener(new LogListener() {
			@Override
			public void onLog(Class<?> clazz, String message, Throwable throwable) {
				Log.d(TAG, clazz.getSimpleName() + ": " + message, throwable);
			}

			@Override
			public void onError(Class<?> clazz, String message, Throwable throwable) {
				Log.e(TAG, clazz.getSimpleName() + ": " + message, throwable);
			}
		});
		this.context = context.getApplicationContext();
		this.store = new TokenStore(this.context);
		// The game's activity is singleTask: going back to it (app icon, recents) closes the login
		// screen above it. The login keeps running; this brings the screen back, same QR code.
		NetBoost.hold(this.context, true); // the game is already in front when this is made
		if (this.context instanceof Application) {
			((Application) this.context).registerActivityLifecycleCallbacks(new Application.ActivityLifecycleCallbacks() {
				@Override
				public void onActivityResumed(Activity activity) {
					NetBoost.hold(activity, true);
					if (!(activity instanceof LoginActivity) && loginPending() && !loginScreenOpen) showLogin(null);
				}

				@Override public void onActivityCreated(Activity a, Bundle b) {}
				@Override public void onActivityStarted(Activity a) {}
				@Override public void onActivityPaused(Activity a) { NetBoost.hold(a, false); }
				@Override public void onActivityStopped(Activity a) {}
				@Override public void onActivitySaveInstanceState(Activity a, Bundle b) {}
				@Override public void onActivityDestroyed(Activity a) {}
			});
		}
	}

	/** The user has to finish logging in: no login yet, or a password or QR login under way. */
	boolean loginPending() {
		return state == STATE_NEEDS_LOGIN || (state == STATE_CONNECTING && (pendingQr || pendingUser != null));
	}

	/** Saved logins, the active one first (Accounts on the mods screen). */
	java.util.List<TokenStore.Account> accounts() {
		return store.accounts();
	}

	/** Switches to a saved login (or, with slot -1, to a new one) and restarts the app to log on with it. */
	void switchAccount(int slot) {
		if (slot < 0) store.prepareNewAccount();
		else store.activate(slot);
		ModLauncher.restart();
	}

	/** Forgets the active login on this device and restarts the app to the login screen. */
	void logOut() {
		store.logOut();
		ModLauncher.restart();
	}

	void forgetAccount(int slot) {
		store.forget(slot);
	}

	/** The account last logged in on this phone, to fill in the login screen. */
	String lastAccountName() {
		return store.accountName();
	}

	/** The QR code to show again, while a QR login is still waiting. */
	String activeQrUrl() {
		return state == STATE_CONNECTING && pendingQr ? qrUrl : null;
	}

	/** A reopened login screen takes over the running login's results. */
	void attach(LoginActivity.Listener listener) {
		loginListener = listener;
	}

	static synchronized SteamSession get(Context context) {
		if (instance == null) instance = new SteamSession(context);
		return instance;
	}

	static synchronized SteamSession peek() {
		return instance;
	}

	/** Logs on with the saved token, or opens the login screen when there is none. */
	synchronized void start() {
		if (state == STATE_CONNECTING || state == STATE_LOGGED_ON) return;
		if (store.refreshToken() != null && store.accountName() != null) {
			connect();
		} else {
			showLogin(null);
		}
	}

	void showLogin(String message) {
		if (state != STATE_CONNECTING) state = STATE_NEEDS_LOGIN;
		cancelledByUser = false;
		loginScreenOpen = true;
		Intent intent = new Intent(context, LoginActivity.class);
		intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
		if (message != null) intent.putExtra(LoginActivity.EXTRA_MESSAGE, message);
		context.startActivity(intent);
		if (state == STATE_NEEDS_LOGIN) warmUp();
	}

	/** Called by LoginActivity: connects and logs in with a password and Steam Guard. */
	synchronized void loginWithPassword(String user, String password, IAuthenticator authenticator,
			LoginActivity.Listener listener) {
		pendingUser = user;
		pendingPassword = password;
		pendingAuthenticator = authenticator;
		pendingQr = false;
		authInProgress = false;
		qrUrl = null;
		loginGen++;
		loginListener = listener;
		connect();
	}

	/**
	 * Called by LoginActivity: logs in by scanning a QR code with the Steam Mobile app.
	 * listener.onQrCode gets the code's URL, and again each time Steam changes it.
	 */
	synchronized void loginWithQr(LoginActivity.Listener listener) {
		pendingUser = null;
		pendingPassword = null;
		pendingQr = true;
		authInProgress = false;
		qrUrl = null;
		loginGen++;
		loginListener = listener;
		connect();
	}

	/** Called by LoginActivity when the user closes it without logging in. */
	/** The user backed out of the login screen: the game then stops waiting for Steam. */
	volatile boolean cancelledByUser;

	void loginCancelled() {
		// Add account, then the login screen closed: back to the login used before, instead of none
		if (store.refreshToken() == null) {
			java.util.List<TokenStore.Account> saved = store.accounts();
			if (!saved.isEmpty()) {
				store.activate(saved.get(saved.size() - 1).slot);
				ModLauncher.restart();
				return;
			}
		}
		cancelledByUser = true;
		pendingQr = false;
		authInProgress = false;
		if (state != STATE_LOGGED_ON) {
			state = STATE_FAILED;
			lastError = "Steam login was cancelled";
		}
	}

	private synchronized void makeClient() {
		if (client == null) {
			client = new SteamClient(SteamConfiguration.create(c -> c.withConnectionTimeout(CONNECT_TIMEOUT_MS)));
			manager = new CallbackManager(client);
			subscriptions.add(manager.subscribe(ConnectedCallback.class, this::onConnected));
			subscriptions.add(manager.subscribe(DisconnectedCallback.class, this::onDisconnected));
			subscriptions.add(manager.subscribe(LoggedOnCallback.class, this::onLoggedOn));
			subscriptions.add(manager.subscribe(LoggedOffCallback.class, this::onLoggedOff));
			subscriptions.add(manager.subscribe(AccountInfoCallback.class, this::onAccountInfo));
			running = true;
			loop = new Thread(() -> {
				while (running) manager.runWaitCallbacks(1000L);
			}, "DRH-Steam");
			loop.setDaemon(true);
			loop.start();
		}
	}

	/** The login screen is open: connects already, so that signing in does not have to wait for a server. */
	private void warmUp() {
		makeClient();
		if (!client.isConnected() && !connecting()) connectLater(0);
	}

	private void connect() {
		state = STATE_CONNECTING;
		makeClient();
		connectSince = System.currentTimeMillis();
		if (client.isConnected()) {
			// Already connected (a new QR code, or password after QR): start the login right away.
			new Thread(this::logOn, "DRH-Steam-logon").start();
			return;
		}
		// A connection already on its way goes on: onConnected then starts the login
		if (!connecting()) connectLater(0);
	}

	/** The library's own connect gets this long to answer. */
	private static final long CONNECT_TIMEOUT_MS = 6000L;
	/** A server has to answer the side by side check in this time. */
	private static final int CHECK_TIMEOUT_MS = 2500;
	/** A first login keeps trying this long before it says that Steam can't be reached. */
	private static final long CONNECT_GIVE_UP_MS = 40000L;
	/**
	 * Servers on port 443 around the world, checked together with those of Steam's own list. The other ports
	 * (27015 and up) are blocked on some networks.
	 */
	private static final String[] FIRST_SERVERS = {
		"cmp1-fra1.steamserver.net:443", "cmp1-vie1.steamserver.net:443", "cmp1-ams1.steamserver.net:443",
		"ext1-par1.steamserver.net:443", "cmp1-waw2.steamserver.net:443", "cmp1-mad1.steamserver.net:443",
		"cmp1-sto1.steamserver.net:443", "cmp1-iad1.steamserver.net:443", "cmp1-ord1.steamserver.net:443",
		"cmp1-dfw2.steamserver.net:443", "cmp1-lax1.steamserver.net:443", "cmp1-sea1.steamserver.net:443",
		"ext1-scl1.steamserver.net:443"
	};

	private final Object connectLock = new Object();
	private volatile long connectSince;
	/** When the connection now on its way was started, 0 when there is none. */
	private volatile long connectingAt;
	/** Connects since the last good connection. */
	private volatile int serverTry;
	/** Servers that answered the check and then did not connect. */
	private final java.util.Set<String> badServers = java.util.Collections.synchronizedSet(new java.util.HashSet<>());
	/** Only the newest planned connect runs. */
	private final java.util.concurrent.atomic.AtomicInteger connectPlan = new java.util.concurrent.atomic.AtomicInteger();

	private boolean connecting() {
		long at = connectingAt;
		return at != 0 && System.currentTimeMillis() - at < CHECK_TIMEOUT_MS * 2 + CONNECT_TIMEOUT_MS + 2000L;
	}

	private boolean wantsConnection() {
		return running && (state == STATE_CONNECTING || (state == STATE_NEEDS_LOGIN && loginScreenOpen));
	}

	/** Connects after a delay, off the UI thread. */
	private void connectLater(long delayMs) {
		final int plan = connectPlan.incrementAndGet();
		new Thread(() -> {
			try {
				Thread.sleep(delayMs);
			} catch (InterruptedException ignored) {
				return;
			}
			if (plan == connectPlan.get() && wantsConnection()) connectNext();
		}, "DRH-Steam-connect").start();
	}

	/** While a login waits for Steam: connects again, unless a connection is up or on its way. */
	private void reconnectIfNeeded() {
		SteamClient c = client;
		if (c != null && !c.isConnected() && !connecting()) connectNext();
	}

	/** Connects to the server that answers first; with none, leaves the choice to the library. */
	private void connectNext() {
		synchronized (connectLock) {
			SteamClient c = client;
			if (c == null || c.isConnected() || connecting()) return;
			connectingAt = System.currentTimeMillis();
			serverTry++;
			String server = null;
			try {
				server = fastestServer(c);
			} catch (Exception e) {
				Log.w(TAG, "Checking the Steam servers failed: " + e);
			}
			Log.i(TAG, "Steam server " + server + " after " + (System.currentTimeMillis() - connectingAt) + " ms");
			if (server != null) {
				badServers.add(server); // until it has connected
				c.connect(ServerRecord.createWebSocketServer(server));
			} else {
				badServers.clear();
				c.connect();
			}
		}
	}

	/**
	 * Opens a secure connection to several servers at once and returns the first that answers, which is also a
	 * near one: the last good server and those known from the last time at once, the ones of Steam's current list
	 * as soon as it is there.
	 */
	private String fastestServer(SteamClient c) throws InterruptedException {
		final java.util.concurrent.BlockingQueue<String> answered = new java.util.concurrent.LinkedBlockingQueue<>();
		final java.util.Set<String> asked = java.util.Collections.synchronizedSet(new java.util.HashSet<>());
		final java.util.Set<java.net.Socket> open = java.util.Collections.synchronizedSet(new java.util.HashSet<>());
		String last = prefs().getString("server", null);
		if (last != null) check(last, asked, answered, open);
		String known = prefs().getString("known", null);
		for (String s : FIRST_SERVERS) check(s, asked, answered, open);
		if (known != null) for (String s : known.split(",")) check(s, asked, answered, open);
		Thread list = new Thread(() -> {
			try {
				List<String> fresh = new ArrayList<>();
				for (ServerRecord r : c.getServers().getAllEndPoints())
					if (r.getPort() == 443 && r.getProtocolTypes().contains(ProtocolTypes.WEB_SOCKET))
						fresh.add(r.getEndpoint().getHostString() + ":443");
				if (fresh.size() >= 3) prefs().edit().putString("known", android.text.TextUtils.join(",", fresh)).apply();
				if (answered.isEmpty()) for (String s : fresh) check(s, asked, answered, open);
			} catch (Exception e) {
				Log.w(TAG, "Reading Steam's server list failed: " + e);
			}
		}, "DRH-Steam-list");
		list.setDaemon(true);
		list.start();
		String first = answered.poll(CHECK_TIMEOUT_MS + 500, TimeUnit.MILLISECONDS);
		answered.add(""); // the list coming in later checks nothing more
		synchronized (open) {
			for (java.net.Socket s : open) {
				try {
					s.close();
				} catch (Exception ignored) {
					// only a check
				}
			}
		}
		return first;
	}

	private void check(String server, java.util.Set<String> asked, java.util.Queue<String> answered, java.util.Set<java.net.Socket> open) {
		if (server.isEmpty() || asked.size() >= 24 || badServers.contains(server) || !asked.add(server)) return;
		Thread t = new Thread(() -> {
			java.net.Socket plain = new java.net.Socket();
			open.add(plain);
			try {
				int colon = server.lastIndexOf(':');
				String host = server.substring(0, colon);
				int port = Integer.parseInt(server.substring(colon + 1));
				plain.connect(new java.net.InetSocketAddress(host, port), CHECK_TIMEOUT_MS);
				plain.setSoTimeout(CHECK_TIMEOUT_MS);
				((javax.net.ssl.SSLSocket) ((javax.net.ssl.SSLSocketFactory) javax.net.ssl.SSLSocketFactory.getDefault())
						.createSocket(plain, host, port, true)).startHandshake();
				answered.add(server);
			} catch (Exception ignored) {
				// this one does not answer: the others may
			} finally {
				try {
					plain.close();
				} catch (Exception ignored) {
					// only a check
				}
			}
		}, "DRH-Steam-check");
		t.setDaemon(true);
		t.start();
	}

	private android.content.SharedPreferences prefs() {
		return context.getSharedPreferences("steam_server", Context.MODE_PRIVATE);
	}

	/** Remembers the server that answered, for the next start. */
	private void rememberServer() {
		connectingAt = 0;
		serverTry = 0;
		badServers.clear();
		java.net.InetSocketAddress at = client == null ? null : client.getCurrentEndpoint();
		if (at != null && at.getHostString().endsWith(".steamserver.net"))
			prefs().edit().putString("server", at.getHostString() + ":" + at.getPort()).apply();
	}

	private void onConnected(ConnectedCallback callback) {
		rememberServer();
		if (authInProgress) {
			// Reconnected while the QR code waits: its polling goes on over the new connection.
			Log.i(TAG, "Reconnected to Steam during login");
			return;
		}
		if (state != STATE_CONNECTING) return; // connected ahead of time: the login starts when the player signs in
		// Runs on the callback thread; the password flow blocks while Steam Guard waits for a code.
		new Thread(this::logOn, "DRH-Steam-logon").start();
	}

	private void logOn() {
		final int gen = loginGen;
		String account;
		String refreshToken;
		try {
			if (pendingUser != null || pendingQr) {
				AuthSessionDetails details = new AuthSessionDetails();
				details.persistentSession = true;
				details.deviceFriendlyName = "Dungeon Rampage Haxe (Android)";
				AuthSession auth;
				authInProgress = true;
				if (pendingQr) {
					QrAuthSession qr = begin(() -> client.getAuthentication().beginAuthSessionViaQR(details).get(30, TimeUnit.SECONDS), gen);
					LoginActivity.Listener listener = loginListener;
					qrUrl = qr.getChallengeUrl();
					Log.i(TAG, "QR code ready " + (System.currentTimeMillis() - connectSince) + " ms after it was asked for");
					if (listener != null) listener.onQrCode(qrUrl);
					qr.setChallengeUrlChanged(changed -> {
						if (changed == null || gen != loginGen) return;
						qrUrl = changed.getChallengeUrl();
						LoginActivity.Listener l = loginListener;
						if (l != null) l.onQrCode(qrUrl);
					});
					auth = qr;
				} else {
					details.username = pendingUser;
					details.password = pendingPassword;
					details.guardData = store.guardData();
					details.authenticator = pendingAuthenticator;
					CredentialsAuthSession credentials = begin(() -> client.getAuthentication().beginAuthSessionViaCredentials(details).get(30, TimeUnit.SECONDS), gen);
					auth = credentials;
				}
				AuthPollResult result = auth instanceof QrAuthSession ? pollQr((QrAuthSession) auth, gen) : pollPassword(auth, gen);
				authInProgress = false;
				pendingQr = false;
				store.saveGuardData(result.getNewGuardData());
				store.saveSession(result.getAccountName(), result.getRefreshToken());
				pendingPassword = null;
				pendingUser = null; // from here on the saved login is used, also after a lost connection
			}
			account = store.accountName();
			refreshToken = store.refreshToken();
		} catch (LoginReplaced e) {
			return;
		} catch (Exception e) {
			if (gen != loginGen) return; // a newer login took over
			authInProgress = false;
			Log.w(TAG, "Steam authentication failed: " + e);
			failLogin(friendlyError(e));
			return;
		}
		LogOnDetails details = new LogOnDetails();
		details.setUsername(account);
		details.setAccessToken(refreshToken);
		details.setShouldRememberPassword(true);
		details.setLoginID(store.loginId());
		client.getHandler(SteamUser.class).logOn(details);
	}

	private void onLoggedOn(LoggedOnCallback callback) {
		if (callback.getResult() != EResult.OK) {
			Log.w(TAG, "Steam logon failed: " + callback.getResult());
			if (callback.getResult() == EResult.AccessDenied || callback.getResult() == EResult.InvalidPassword
					|| callback.getResult() == EResult.Expired || callback.getResult() == EResult.Revoked) {
				store.clearSession();
				pendingUser = null;
				showLogin("Your Steam login has expired. Please log in again.");
			} else if (retryLater(callback.getResult())) {
				return;
			} else {
				failLogin("Steam logon failed: " + callback.getResult());
			}
			return;
		}
		outageRetries = 0;
		steamId = Long.toUnsignedString(callback.getClientSteamID().convertToUInt64());
		state = STATE_LOGGED_ON;
		pendingUser = null;
		pendingQr = false;
		qrUrl = null;
		Log.i(TAG, "Logged on to Steam");
		LoginActivity.Listener listener = loginListener;
		loginListener = null;
		if (listener != null) listener.onLoggedOn();
	}

	/** Saved-login retries during a Steam outage (Tuesday maintenance), since the last good logon. */
	private int outageRetries;

	/**
	 * Steam itself is down or busy: with the saved login, keeps waiting and logs on again every 30 s
	 * (up to 30 minutes) instead of asking for the password. True when a retry was scheduled.
	 */
	private boolean retryLater(EResult result) {
		boolean outage = result == EResult.ServiceUnavailable || result == EResult.TryAnotherCM || result == EResult.Busy
				|| result == EResult.Timeout || result == EResult.ServiceReadOnly || result == EResult.NoConnection;
		boolean savedLogin = pendingUser == null && pendingPassword == null && !pendingQr && store.refreshToken() != null;
		if (!outage || !savedLogin || outageRetries >= 60) return false;
		outageRetries++;
		state = STATE_CONNECTING;
		final String message = "Steam is unavailable (" + result + "), maybe maintenance. Retrying in 30 s...";
		lastError = message;
		new android.os.Handler(android.os.Looper.getMainLooper()).post(() ->
				android.widget.Toast.makeText(context, message, android.widget.Toast.LENGTH_LONG).show());
		if (client != null) client.disconnect();
		new Thread(() -> {
			try {
				Thread.sleep(30000);
			} catch (InterruptedException ignored) {
				return;
			}
			if (running && state == STATE_CONNECTING) connectNext();
		}, "DRH-Steam-outage").start();
		return true;
	}

	private void onAccountInfo(AccountInfoCallback callback) {
		personaName = callback.getPersonaName();
		store.savePersona(personaName);
	}

	/** Steam's own answer (wrong password, expired, denied) in an exception, or null when the connection failed. */
	private static AuthenticationException steamAnswer(Throwable e) {
		while (e != null && !(e instanceof AuthenticationException)) e = e.getCause();
		return (AuthenticationException) e;
	}

	private void checkLogin(int gen) throws LoginReplaced {
		if (!running || gen != loginGen || cancelledByUser) throw new LoginReplaced();
	}

	/** Asks Steam to start a login; a connection lost meanwhile is made again (up to a minute). */
	private <T> T begin(java.util.concurrent.Callable<T> ask, int gen) throws Exception {
		long until = System.currentTimeMillis() + 60000L;
		while (true) {
			checkLogin(gen);
			try {
				if (client.isConnected()) return ask.call();
			} catch (Exception e) {
				AuthenticationException answer = steamAnswer(e);
				if (answer != null) throw answer;
				if (System.currentTimeMillis() > until) throw e;
				Log.w(TAG, "Login: no answer from Steam, trying again (" + rootMessage(e) + ")");
			}
			if (System.currentTimeMillis() > until) throw new java.io.IOException(UNREACHABLE);
			reconnectIfNeeded();
			Thread.sleep(1000);
		}
	}

	/**
	 * Waits for Steam Guard and the result of a password login. A lost connection (the phone switching to the
	 * Steam app to approve, Wi-Fi blips) does not end it: the login stays open on Steam's side.
	 */
	private AuthPollResult pollPassword(AuthSession auth, int gen) throws Exception {
		long lastOk = System.currentTimeMillis();
		boolean lost = false;
		while (true) {
			checkLogin(gen);
			try {
				if (client.isConnected()) {
					if (lost) {
						// Maybe approved meanwhile: then there is nothing left to ask
						AuthPollResult done = auth.pollAuthSessionStatus().get(20, TimeUnit.SECONDS);
						if (done != null) return done;
						lost = false;
						lastOk = System.currentTimeMillis();
					}
					return auth.pollingWaitForResult().get();
				}
			} catch (Exception e) {
				AuthenticationException answer = steamAnswer(e);
				if (answer != null) throw answer;
				checkLogin(gen);
				// Waiting for the player's code can take long: only the time without Steam counts
				if (!lost) lastOk = System.currentTimeMillis();
				Log.w(TAG, "Login: Steam not reachable, trying again (" + rootMessage(e) + ")");
			}
			lost = true;
			if (System.currentTimeMillis() - lastOk > 2 * 60 * 1000L) throw new java.io.IOException(UNREACHABLE);
			reconnectIfNeeded();
			Thread.sleep(2000);
		}
	}

	private static final String UNREACHABLE = "Could not reach Steam. Check your internet connection, or try another network.";

	/**
	 * Waits for the Steam Mobile app to approve the QR code. Unlike pollingWaitForResult, a lost
	 * connection (the phone switching to the Steam app, Wi-Fi blips) does not end the login: the
	 * code stays valid on Steam's side, so polling goes on once the connection is back.
	 */
	private AuthPollResult pollQr(QrAuthSession qr, int gen) throws Exception {
		long interval = Math.max(1000L, (long) (qr.getPollingInterval() * 1000));
		long lastOk = System.currentTimeMillis();
		while (running) {
			if (gen != loginGen || !pendingQr) throw new LoginReplaced();
			try {
				AuthPollResult result = qr.pollAuthSessionStatus().get(20, TimeUnit.SECONDS);
				lastOk = System.currentTimeMillis();
				if (result != null) return result;
			} catch (Exception e) {
				Throwable cause = e.getCause() != null ? e.getCause() : e;
				if (cause instanceof AuthenticationException) throw (AuthenticationException) cause; // expired or denied
				if (System.currentTimeMillis() - lastOk > 5 * 60 * 1000L) throw e;
				Log.w(TAG, "QR login: Steam not reachable, retrying (" + rootMessage(e) + ")");
				reconnectIfNeeded();
			}
			Thread.sleep(interval);
		}
		throw new LoginReplaced();
	}

	private void onLoggedOff(LoggedOffCallback callback) {
		Log.w(TAG, "Logged off from Steam: " + callback.getResult());
		if (state == STATE_LOGGED_ON) state = STATE_CONNECTING;
	}

	private void onDisconnected(DisconnectedCallback callback) {
		Log.w(TAG, "Disconnected from Steam (user initiated: " + callback.isUserInitiated() + ", state " + state + ")");
		if (!running || callback.isUserInitiated()) return;
		connectingAt = 0;
		if (authInProgress) return; // the waiting login reconnects and goes on
		boolean canReconnect = store.refreshToken() != null && (state == STATE_LOGGED_ON || state == STATE_CONNECTING);
		if (canReconnect) {
			// Steam drops idle connections now and then; log on again with the token.
			state = STATE_CONNECTING;
			connectLater(serverTry == 0 ? 5000L : Math.min(5000L, 500L * serverTry));
		} else if (state == STATE_CONNECTING && System.currentTimeMillis() - connectSince < CONNECT_GIVE_UP_MS) {
			// A first login: this server did not answer, the next one may
			LoginActivity.Listener listener = loginListener;
			if (listener != null && serverTry > 1) listener.onStatus("Connecting to Steam...");
			connectLater(Math.min(2000L, 300L * serverTry));
		} else if (state == STATE_NEEDS_LOGIN) {
			// The connection made ahead of time: kept while the login screen is open
			if (loginScreenOpen) connectLater(Math.min(30000L, 1000L << Math.min(serverTry, 5)));
		} else {
			failLogin(UNREACHABLE);
		}
	}

	private void failLogin(String message) {
		lastError = message;
		authInProgress = false;
		pendingQr = false;
		pendingUser = null;
		qrUrl = null;
		// Start the next attempt from a fresh connection.
		if (client != null) client.disconnect();
		LoginActivity.Listener listener = loginListener;
		loginListener = null;
		if (listener != null) {
			state = STATE_NEEDS_LOGIN;
			listener.onFailed(message);
			connectingAt = 0;
			connectLater(1000);
		} else {
			state = STATE_FAILED;
		}
	}

	/**
	 * Makes a WebApi auth ticket for appId, as ISteamUser::GetAuthTicketForWebApi does, and
	 * returns its bytes without JavaSteam's padding. Blocks; call it off the game thread.
	 */
	TicketInfo requestTicket(int appId, String identity) throws Exception {
		SteamAuthTicket tickets = client.getHandler(SteamAuthTicket.class);
		Exception last = null;
		// Game connect tokens arrive shortly after logon; the first request may come before them.
		for (int attempt = 0; attempt < 5; attempt++) {
			try {
				return tickets.getAuthTicketForWebApi(appId, identity == null ? "" : identity).get(30, TimeUnit.SECONDS);
			} catch (Exception e) {
				last = e;
				Thread.sleep(1000);
			}
		}
		throw last;
	}

	/**
	 * JavaSteam pads a WebApi ticket to 2560 bytes; the Steamworks SDK reports the real length
	 * (gc token, session header, app ticket), and that is what SteamWrap hex-encodes on PC.
	 */
	static byte[] trimTicket(byte[] ticket) {
		ByteBuffer b = ByteBuffer.wrap(ticket).order(ByteOrder.LITTLE_ENDIAN);
		int offset = 4 + b.getInt(0);
		offset += 4 + b.getInt(offset);
		int appTicketLength = b.getInt(offset);
		int length = offset + 4 + appTicketLength;
		if (length <= 0 || length > ticket.length) return ticket;
		byte[] out = new byte[length];
		System.arraycopy(ticket, 0, out, 0, length);
		return out;
	}

	void shutdown() {
		running = false;
		if (client != null) {
			SteamUser user = client.getHandler(SteamUser.class);
			if (user != null && state == STATE_LOGGED_ON) user.logOff();
			client.disconnect();
		}
		for (Closeable c : subscriptions) {
			try {
				c.close();
			} catch (Exception ignored) {
				// Closing a callback subscription only unregisters it.
			}
		}
		subscriptions.clear();
		client = null;
		manager = null;
		state = STATE_IDLE;
	}

	/** What the login screen says when Steam turns the sign-in down. */
	static String friendlyError(Throwable e) {
		Throwable t = e;
		while (t != null && !(t instanceof AuthenticationException)) t = t.getCause();
		EResult result = t == null ? null : ((AuthenticationException) t).getResult();
		if (result == EResult.InvalidPassword || result == EResult.InvalidName || result == EResult.AccountNotFound)
			return "Wrong account name or password.";
		if (result == EResult.RateLimitExceeded || result == EResult.AccountLoginDeniedThrottle)
			return "Too many tries. Wait a few minutes.";
		if (result == EResult.FileNotFound || result == EResult.Expired || result == EResult.Timeout)
			return "Sign-in expired. Try again.";
		if (result == EResult.AccessDenied)
			return "Sign-in was denied in the Steam app.";
		if (result != null) return "Steam said: " + result;
		if (UNREACHABLE.equals(rootMessage(e))) return UNREACHABLE;
		return "Steam login failed: " + rootMessage(e);
	}

	static String rootMessage(Throwable e) {
		while (e.getCause() != null) e = e.getCause();
		String m = e.getMessage();
		return m == null || m.isEmpty() ? e.getClass().getSimpleName() : m;
	}
}
