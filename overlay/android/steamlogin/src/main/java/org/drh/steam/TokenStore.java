package org.drh.steam;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import android.util.Log;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.SecureRandom;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Keeps the Steam account name, refresh token and Steam Guard data on the phone, encrypted
 * with an AES key that never leaves the Android Keystore. The password is never stored.
 */
final class TokenStore {
	private static final String TAG = "DRHSteam";
	private static final String KEY_ALIAS = "drh_steam_tokens";
	private static final String PREFS = "drh_steam";

	private final SharedPreferences prefs;

	TokenStore(Context context) {
		prefs = context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
	}

	String accountName() {
		return read("account");
	}

	String refreshToken() {
		return read("refresh");
	}

	String guardData() {
		return read("guard");
	}

	/** A random id that is kept, so this phone's Steam session is told from the PC's. */
	int loginId() {
		int id = prefs.getInt("login_id", 0);
		if (id == 0) {
			id = new SecureRandom().nextInt(Integer.MAX_VALUE - 1) + 1;
			prefs.edit().putInt("login_id", id).apply();
		}
		return id;
	}

	void saveSession(String account, String refreshToken) {
		write("account", account);
		write("refresh", refreshToken);
		dropCopiesOfActive();
	}

	/** The same account logged in again (after Add new account): only this newest login is kept. */
	private void dropCopiesOfActive() {
		String name = accountName();
		if (name == null) return;
		for (int slot : slots()) {
			String other = read("s" + slot + "_account");
			if (other != null && other.equalsIgnoreCase(name)) removeSlot(slot);
		}
	}

	void saveGuardData(String guardData) {
		if (guardData != null) write("guard", guardData);
	}

	void savePersona(String persona) {
		if (persona != null && !persona.isEmpty() && !persona.equals(read("persona"))) write("persona", persona);
	}

	/** A saved login: the active one has slot 0, others their own slot number. */
	static final class Account {
		final int slot;
		final String account;
		final String persona;

		Account(int slot, String account, String persona) {
			this.slot = slot;
			this.account = account;
			this.persona = persona;
		}

		String label() {
			return persona != null && !persona.isEmpty() ? persona + "  (" + account + ")" : account;
		}
	}

	/**
	 * Every saved login, the active one first. The active login keeps the original keys (account,
	 * refresh, guard), so a phone with one account is stored exactly as before; others are kept in
	 * numbered slots (s<n>_account, ...), encrypted the same way.
	 */
	java.util.List<Account> accounts() {
		java.util.List<Account> out = new java.util.ArrayList<>();
		String active = accountName();
		if (active != null && refreshToken() != null) {
			// Copies saved before this check existed are cleared here
			dropCopiesOfActive();
			out.add(new Account(0, active, read("persona")));
		}
		for (int slot : slots()) {
			String name = read("s" + slot + "_account");
			if (name != null) out.add(new Account(slot, name, read("s" + slot + "_persona")));
		}
		return out;
	}

	private java.util.List<Integer> slots() {
		java.util.List<Integer> out = new java.util.ArrayList<>();
		for (String s : prefs.getString("slots", "").split(",")) {
			try {
				if (!s.isEmpty()) out.add(Integer.parseInt(s));
			} catch (NumberFormatException ignored) {
				// a damaged list entry is skipped
			}
		}
		return out;
	}

	private void setSlots(java.util.List<Integer> list) {
		StringBuilder b = new StringBuilder();
		for (int s : list) b.append(b.length() == 0 ? "" : ",").append(s);
		prefs.edit().putString("slots", b.toString()).apply();
	}

	/** Moves the active login into a slot of its own (the one already holding that account, if any). */
	private void stashActive() {
		String name = accountName();
		String refresh = refreshToken();
		if (name == null || refresh == null) return;
		java.util.List<Integer> list = slots();
		int slot = 0;
		for (int s : list) {
			if (name.equals(read("s" + s + "_account"))) slot = s;
		}
		if (slot == 0) {
			for (int s : list) slot = Math.max(slot, s);
			slot++;
			list.add(slot);
			setSlots(list);
		}
		copy("", "s" + slot + "_");
	}

	private void copy(String from, String to) {
		for (String key : new String[] {"account", "refresh", "guard", "persona"}) {
			String value = read(from + key);
			if (value != null) write(to + key, value);
			else prefs.edit().remove(to + key).apply();
		}
	}

	private void removeSlot(int slot) {
		java.util.List<Integer> list = slots();
		list.remove(Integer.valueOf(slot));
		setSlots(list);
		SharedPreferences.Editor e = prefs.edit();
		for (String key : new String[] {"account", "refresh", "guard", "persona"}) e.remove("s" + slot + "_" + key);
		e.apply();
	}

	/** Makes a saved login the active one; the previous one is kept in a slot. */
	void activate(int slot) {
		if (slot == 0) return;
		stashActive();
		copy("s" + slot + "_", "");
		removeSlot(slot);
		flush();
	}

	/** Keeps the active login in a slot and empties the active one, so the login screen asks for a new account. */
	void prepareNewAccount() {
		stashActive();
		prefs.edit().remove("account").remove("refresh").remove("guard").remove("persona").apply();
		flush();
	}

	/** Forgets the active login (other saved logins stay). */
	void logOut() {
		prefs.edit().remove("account").remove("refresh").remove("guard").remove("persona").apply();
		flush();
	}

	/** Forgets a saved login (not the active one). */
	void forget(int slot) {
		if (slot == 0) return;
		removeSlot(slot);
		flush();
	}

	/** Writes everything now: the app restarts right after a switch. */
	void flush() {
		prefs.edit().commit();
	}

	/** Forgets the session (keeps Steam Guard data, so the next login asks for fewer codes). */
	void clearSession() {
		prefs.edit().remove("refresh").apply(); // the account name stays, to fill in the login screen
	}

	private SecretKey key() throws Exception {
		KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
		ks.load(null);
		if (ks.containsAlias(KEY_ALIAS)) {
			return ((KeyStore.SecretKeyEntry) ks.getEntry(KEY_ALIAS, null)).getSecretKey();
		}
		KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
		gen.init(new KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
				.setBlockModes(KeyProperties.BLOCK_MODE_GCM)
				.setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
				.setKeySize(256)
				.build());
		return gen.generateKey();
	}

	private void write(String name, String value) {
		try {
			Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
			cipher.init(Cipher.ENCRYPT_MODE, key());
			byte[] iv = cipher.getIV();
			byte[] ct = cipher.doFinal(value.getBytes(StandardCharsets.UTF_8));
			byte[] out = new byte[1 + iv.length + ct.length];
			out[0] = (byte) iv.length;
			System.arraycopy(iv, 0, out, 1, iv.length);
			System.arraycopy(ct, 0, out, 1 + iv.length, ct.length);
			prefs.edit().putString(name, Base64.encodeToString(out, Base64.NO_WRAP)).apply();
		} catch (Exception e) {
			Log.w(TAG, "Could not save " + name + ": " + e);
		}
	}

	private String read(String name) {
		String stored = prefs.getString(name, null);
		if (stored == null) return null;
		try {
			byte[] in = Base64.decode(stored, Base64.NO_WRAP);
			int ivLen = in[0];
			Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
			cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, in, 1, ivLen));
			byte[] pt = cipher.doFinal(in, 1 + ivLen, in.length - 1 - ivLen);
			return new String(pt, StandardCharsets.UTF_8);
		} catch (Exception e) {
			Log.w(TAG, "Could not read " + name + ": " + e);
			prefs.edit().remove(name).apply();
			return null;
		}
	}
}
