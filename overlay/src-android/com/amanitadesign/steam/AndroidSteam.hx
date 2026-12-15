package com.amanitadesign.steam;

#if android
import lime.system.JNI;

/**
	Android Steam backend behind FRESteamWorks.

	The Steamworks SDK has no Android build, so the phone logs in to Steam itself
	through JavaSteam (org.drh.steam.SteamBridge, in android/java) and makes the same
	kind of ticket the PC game sends: a WebApi auth ticket (type 5) for app 3053950
	with an empty identity, hex-encoded. Everything the game asks Steam for besides
	the account's id, name and that ticket is answered by FRESteamWorks' stub branch.

	Calls go to the Java side through JNI on the game thread. Ticket requests are
	asynchronous: poll() runs from FRESteamWorks.runCallbacks (every 100 ms once
	init() succeeds) and turns a finished request into the STEAM_RESPONSE event
	(req_type 33) that account.SteamAccountInfo waits for.
**/
class AndroidSteam {
	public static inline final APP_ID:Int = 3053950;

	static inline final BRIDGE = "org/drh/steam/SteamBridge";

	public static var ticketHandle(default, null):Int = 0;
	public static var ticketHex(default, null):String = "";

	static var jStart:Dynamic;
	static var jSteamId:Dynamic;
	static var jPersona:Dynamic;
	static var jRequest:Dynamic;
	static var jPoll:Dynamic;
	static var jCancel:Dynamic;
	static var jShutdown:Dynamic;

	static function bind():Bool {
		if (jStart != null)
			return true;
		try {
			jStart = JNI.createStaticMethod(BRIDGE, "start", "()Z");
			jSteamId = JNI.createStaticMethod(BRIDGE, "getSteamId", "()Ljava/lang/String;");
			jPersona = JNI.createStaticMethod(BRIDGE, "getPersonaName", "()Ljava/lang/String;");
			jRequest = JNI.createStaticMethod(BRIDGE, "requestWebApiTicket", "(ILjava/lang/String;)I");
			jPoll = JNI.createStaticMethod(BRIDGE, "pollTicket", "()Ljava/lang/String;");
			jCancel = JNI.createStaticMethod(BRIDGE, "cancelTicket", "(I)Z");
			jShutdown = JNI.createStaticMethod(BRIDGE, "shutdown", "()V");
			return true;
		} catch (e:Dynamic) {
			jStart = null;
			trace("[AndroidSteam] SteamBridge is missing: " + e);
			return false;
		}
	}

	/**
		Starts the Steam session: logs on with the saved token, or opens the login screen over the
		game. True when the backend is there; the id, name and ticket follow once logged on.
	**/
	public static function init():Bool {
		return bind() && (jStart() : Bool);
	}

	public static function getSteamId():String {
		return bind() ? nonNull(jSteamId()) : "";
	}

	public static function getPersonaName():String {
		return bind() ? nonNull(jPersona()) : "";
	}

	/** Starts a ticket request; returns its handle, or 0 when it could not start. **/
	public static function requestWebApiTicket(identity:String):Int {
		if (!bind())
			return 0;
		ticketHandle = 0;
		ticketHex = "";
		return (jRequest(APP_ID, identity == null ? "" : identity) : Int);
	}

	/** Delivers a finished ticket request as the event the game listens for. **/
	public static function poll(target:FRESteamWorks):Void {
		if (!bind())
			return;
		var done:String = jPoll();
		if (done == null || done.length == 0)
			return;
		// "handle|result|hex": result is an EResult (1 = OK).
		var parts = done.split("|");
		var handle = Std.parseInt(parts[0]);
		var result = Std.parseInt(parts[1]);
		if (result == 1) {
			ticketHandle = handle == null ? 0 : handle;
			ticketHex = parts.length > 2 ? parts[2] : "";
		}
		target.dispatchEvent(new SteamEvent(SteamEvent.STEAM_RESPONSE, SteamConstants.RESPONSE_OnGetAuthTicketForWebApiResponse,
			result == null ? 2 : result));
	}

	public static function cancelTicket(handle:Int):Bool {
		if (!bind() || handle == 0)
			return false;
		if (handle == ticketHandle) {
			ticketHandle = 0;
			ticketHex = "";
		}
		return (jCancel(handle) : Bool);
	}

	public static function shutdown():Void {
		if (jShutdown != null)
			jShutdown();
	}

	static inline function nonNull(s:String):String {
		return s == null ? "" : s;
	}
}
#end
