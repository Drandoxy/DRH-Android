package org.drh.steam;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.concurrent.CompletableFuture;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;

import in.dragonbra.javasteam.steam.authentication.IAuthenticator;

/**
 * Steam login on the phone. Left: account name and password (Steam then asks the Steam Mobile app
 * to approve, or for a Steam Guard code). Right: a QR code for the Steam Mobile app on another
 * device. Shown over the game, which waits on "WAITING FOR STEAM..." until a ticket is ready.
 */
public final class LoginActivity extends Activity {
	static final String EXTRA_MESSAGE = "message";

	interface Listener {
		void onLoggedOn();

		void onFailed(String message);

		/** QR login: the URL to show as a QR code. */
		default void onQrCode(String url) {}
	}

	// Steam-like colours
	private static final int BG_TOP = Color.rgb(23, 26, 33);
	private static final int BG_BOTTOM = Color.rgb(27, 40, 56);
	private static final int CARD = Color.rgb(32, 44, 60);
	private static final int CARD_EDGE = Color.rgb(48, 70, 94);
	private static final int FIELD = Color.rgb(50, 64, 82);
	private static final int FIELD_FOCUS = Color.rgb(102, 192, 244);
	private static final int ACCENT = Color.rgb(102, 192, 244);
	private static final int TEXT = Color.rgb(222, 230, 238);
	private static final int TEXT_DIM = Color.rgb(143, 160, 178);
	private static final int ERROR = Color.rgb(255, 120, 110);

	private EditText user;
	private EditText password;
	private EditText code;
	private TextView status;
	private Button button;
	private Button qrButton;
	private ImageView qrImage;
	private TextView qrHint;
	private Button openApp;
	private Button approveInApp;
	private String qrUrl;
	private boolean finishedByLogin;

	/** Set when the user backs out; other closes (the game coming to the front) keep the login running. */
	private boolean closedByUser;

	/** Completed when the user submits a Steam Guard code. */
	private CompletableFuture<String> pendingCode;

	@Override
	protected void onCreate(Bundle savedInstanceState) {
		super.onCreate(savedInstanceState);

		LinearLayout page = new LinearLayout(this);
		page.setOrientation(LinearLayout.VERTICAL);
		page.setGravity(Gravity.CENTER); // fits the screen: centred, no scrolling needed
		page.setPadding(dp(20), dp(24), dp(20), dp(24));

		// Header: game icon, title, Steam note
		LinearLayout header = new LinearLayout(this);
		header.setOrientation(LinearLayout.HORIZONTAL);
		header.setGravity(Gravity.CENTER_VERTICAL);
		ImageView icon = new ImageView(this);
		try {
			icon.setImageDrawable(getPackageManager().getApplicationIcon(getPackageName()));
		} catch (Exception ignored) {
			icon.setVisibility(View.GONE);
		}
		header.addView(icon, new LinearLayout.LayoutParams(dp(44), dp(44)));
		LinearLayout titles = new LinearLayout(this);
		titles.setOrientation(LinearLayout.VERTICAL);
		titles.setPadding(dp(14), 0, 0, 0);
		TextView title = label("Sign in with Steam", 22, TEXT, true);
		titles.addView(title);
		header.addView(titles, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		page.addView(header, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

		// Two cards side by side
		LinearLayout cards = new LinearLayout(this);
		cards.setOrientation(LinearLayout.VERTICAL); // portrait: account first, QR below
		LinearLayout.LayoutParams cardsLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		cardsLp.topMargin = dp(16);
		page.addView(cards, cardsLp);

		LinearLayout left = card();
		left.addView(label("STEAM ACCOUNT", 12, ACCENT, true));
		// A plain text field: the earlier "visible password" type made autofill take the account name for a password.
		user = field("Account name", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
		user.setImeOptions(EditorInfo.IME_ACTION_NEXT | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
		// Lets Google Password Manager / Chrome's saved Steam login fill these in (fields report the
		// Steam store as their web page, see field()); tapping the name field asks for suggestions at once.
		if (android.os.Build.VERSION.SDK_INT >= 26) {
			user.setAutofillHints(View.AUTOFILL_HINT_USERNAME);
			user.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_YES);
			user.setOnFocusChangeListener((v, has) -> {
				if (!has) return;
				android.view.autofill.AutofillManager af = getSystemService(android.view.autofill.AutofillManager.class);
				if (af != null && af.isEnabled()) af.requestAutofill(v);
			});
		}
		password = field("Password", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD);
		password.setImeOptions(EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
		if (android.os.Build.VERSION.SDK_INT >= 26) {
			password.setAutofillHints(View.AUTOFILL_HINT_PASSWORD);
			password.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_YES);
		}
		code = field("Steam Guard code", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS);
		code.setImeOptions(EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
		code.setVisibility(View.GONE);
		if (android.os.Build.VERSION.SDK_INT >= 26) code.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
		left.addView(user);
		String lastAccount = SteamSession.get(this).lastAccountName();
		if (lastAccount != null) user.setText(lastAccount);
		left.addView(password);
		left.addView(code);
		button = primaryButton("Sign in");
		button.setOnClickListener(v -> submit());
		left.addView(button);
		TextView forgot = label("Forgot password?", 14, ACCENT, false);
		forgot.setGravity(Gravity.CENTER);
		forgot.setPadding(0, dp(10), 0, 0);
		forgot.setOnClickListener(v -> {
			try {
				startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("https://help.steampowered.com/en/wizard/HelpWithLoginInfo")));
			} catch (ActivityNotFoundException ignored) {
			}
		});
		left.addView(forgot);
		// Shown once the password is accepted: Steam then waits for Approve in the Steam app.
		approveInApp = primaryButton("Open Steam app to approve");
		approveInApp.setVisibility(View.GONE);
		approveInApp.setOnClickListener(v -> launchSteamApp());
		LinearLayout.LayoutParams approveParams = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
		approveParams.topMargin = dp(12);
		left.addView(approveInApp, approveParams);
		password.setOnEditorActionListener((v, id, e) -> {
			if (id == EditorInfo.IME_ACTION_DONE) submit();
			return false;
		});
		code.setOnEditorActionListener((v, id, e) -> {
			if (id == EditorInfo.IME_ACTION_DONE) submit();
			return false;
		});

		LinearLayout right = card();
		right.setGravity(Gravity.CENTER_HORIZONTAL);
		right.addView(label("STEAM MOBILE APP", 12, ACCENT, true));
		FrameLayout qrBox = new FrameLayout(this);
		GradientDrawable qrBg = new GradientDrawable();
		qrBg.setColor(FIELD);
		qrBg.setCornerRadius(dp(12));
		qrBox.setBackground(qrBg);
		qrBox.setPadding(dp(8), dp(8), dp(8), dp(8));
		qrImage = new ImageView(this);
		qrImage.setVisibility(View.GONE);
		qrBox.addView(qrImage, new FrameLayout.LayoutParams(dp(150), dp(150), Gravity.CENTER));
		qrHint = label("QR code", 13, TEXT_DIM, false);
		qrHint.setGravity(Gravity.CENTER);
		qrHint.setPadding(dp(10), 0, dp(10), 0);
		qrBox.addView(qrHint, new FrameLayout.LayoutParams(dp(150), dp(150), Gravity.CENTER));
		LinearLayout.LayoutParams qrLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		qrLp.topMargin = dp(8);
		right.addView(qrBox, qrLp);
		qrButton = secondaryButton("Show QR code");
		qrButton.setOnClickListener(v -> startQr());
		right.addView(qrButton);
		openApp = primaryButton("Open Steam app");
		openApp.setVisibility(View.GONE);
		openApp.setOnClickListener(v -> openInSteamApp());
		right.addView(openApp);

		LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		LinearLayout.LayoutParams rightLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		rightLp.topMargin = dp(16);
		cards.addView(left, leftLp);
		cards.addView(right, rightLp);

		status = label("", 14, TEXT, false);
		status.setGravity(Gravity.CENTER);
		LinearLayout.LayoutParams statusLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		statusLp.topMargin = dp(12);
		page.addView(status, statusLp);
		String message = getIntent().getStringExtra(EXTRA_MESSAGE);
		if (message != null) setStatus(message, true);

		ScrollView scroll = new ScrollView(this);
		scroll.setFillViewport(true);
		// Scrolls only when it must (keyboard open, very small screens), with no bar or glow.
		scroll.setVerticalScrollBarEnabled(false);
		scroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
		GradientDrawable bg = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[] {BG_TOP, BG_BOTTOM});
		scroll.setBackground(bg);
		scroll.addView(page);
		// Android 15+ draws apps edge to edge: keep the content clear of the status bar, the
		// navigation bar, camera cutouts and the keyboard (adjustResize alone no longer does it).
		scroll.setOnApplyWindowInsetsListener((v, insets) -> {
			int l, t, r, b;
			if (android.os.Build.VERSION.SDK_INT >= 30) {
				android.graphics.Insets i = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
				l = i.left;
				t = i.top;
				r = i.right;
				b = i.bottom;
			} else {
				l = insets.getSystemWindowInsetLeft();
				t = insets.getSystemWindowInsetTop();
				r = insets.getSystemWindowInsetRight();
				b = insets.getSystemWindowInsetBottom();
			}
			v.setPadding(l, t, r, b);
			return insets;
		});
		setContentView(scroll);

		// Reopened while a login runs (see SteamSession): pick it up where it was.
		SteamSession session = SteamSession.get(this);
		session.loginScreenOpen = true;
		String activeQr = session.activeQrUrl();
		if (activeQr != null) {
			session.attach(listener());
			showQr(activeQr);
		} else if (session.loginPending() && session.state == SteamSession.STATE_CONNECTING) {
			session.attach(listener());
			busy("Waiting for Steam...");
		}
	}

	@Override
	public void onBackPressed() {
		closedByUser = true;
		super.onBackPressed();
	}

	private void submit() {
		if (approveInApp != null) approveInApp.setVisibility(View.GONE);
		if (pendingCode != null) {
			String value = code.getText().toString().trim();
			if (value.isEmpty()) return;
			CompletableFuture<String> f = pendingCode;
			pendingCode = null;
			busy("Checking the code...");
			f.complete(value);
			return;
		}
		String name = user.getText().toString().trim();
		String pass = password.getText().toString();
		if (name.isEmpty() || pass.isEmpty()) {
			setStatus("Enter name and password.", true);
			return;
		}
		hideQr();
		busy("Signing in...");
		password.setText("");
		SteamSession.get(this).loginWithPassword(name, pass, new Authenticator(), listener());
	}

	/** QR login: scan with the Steam Mobile app on another device. */
	private void startQr() {
		qrButton.setEnabled(false);
		setStatus("", false);
		SteamSession.get(this).loginWithQr(listener());
	}

	/** The Steam Mobile app's package (Google Play and Valve's own APK). */
	private static final String STEAM_APP = "com.valvesoftware.android.steam.community";

	/**
	 * Hands the QR code's s.team link straight to the Steam Mobile app, the same link its scanner
	 * reads. Whether the app approves it from a link is up to the app; the QR login keeps waiting
	 * meanwhile, so coming back here and scanning still works.
	 */
	private void launchSteamApp() {
		Intent open = getPackageManager().getLaunchIntentForPackage("com.valvesoftware.android.steam.community");
		if (open == null) {
			setStatus("Steam app is not installed.", true);
			return;
		}
		open.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
		try {
			startActivity(open);
		} catch (ActivityNotFoundException e) {
			setStatus("Steam app could not be opened.", true);
		}
	}

	private void openInSteamApp() {
		if (qrUrl == null) return;
		Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(qrUrl));
		intent.setPackage(STEAM_APP);
		intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
		try {
			startActivity(intent);
			setStatus("Approve in Steam, then come back.", false);
		} catch (ActivityNotFoundException e) {
			setStatus("Steam app could not open it. Use account sign-in.", true);
		}
	}

	private boolean steamAppInstalled() {
		try {
			getPackageManager().getPackageInfo(STEAM_APP, 0);
			return true;
		} catch (Exception e) {
			return false;
		}
	}

	private void showQr(String url) {
		qrUrl = url;
		try {
			int size = dp(150);
			BitMatrix m = new QRCodeWriter().encode(url, BarcodeFormat.QR_CODE, size, size);
			Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.RGB_565);
			for (int y = 0; y < size; y++)
				for (int x = 0; x < size; x++)
					bmp.setPixel(x, y, m.get(x, y) ? Color.BLACK : Color.WHITE);
			qrImage.setImageBitmap(bmp);
			qrImage.setVisibility(View.VISIBLE);
			qrHint.setVisibility(View.GONE);
		} catch (Exception e) {
			qrImage.setVisibility(View.GONE);
		}
		qrButton.setEnabled(true);
		qrButton.setText("New QR code");
		// The Steam app opens s.team/q links but does not approve them; only its scanner does.
		openApp.setVisibility(View.GONE);
		setStatus("", false);
	}

	private void hideQr() {
		qrUrl = null;
		qrImage.setVisibility(View.GONE);
		qrHint.setVisibility(View.VISIBLE);
		openApp.setVisibility(View.GONE);
		qrButton.setText("Show QR code");
	}

	private Listener listener() {
		return new Listener() {
			@Override
			public void onLoggedOn() {
				runOnUiThread(() -> {
					finishedByLogin = true;
					// No "Save password?" prompt: the login comes from Steam's own saved token next time.
					if (android.os.Build.VERSION.SDK_INT >= 26) {
						android.view.autofill.AutofillManager af = getSystemService(android.view.autofill.AutofillManager.class);
						if (af != null) af.cancel();
					}
					finish();
				});
			}

			@Override
			public void onFailed(String message) {
				runOnUiThread(() -> approveInApp.setVisibility(View.GONE));
				runOnUiThread(() -> {
					pendingCode = null;
					code.setVisibility(View.GONE);
					user.setEnabled(true);
					password.setEnabled(true);
					button.setEnabled(true);
					button.setText("Sign in");
					qrButton.setEnabled(true);
					hideQr();
					setStatus(message, true);
				});
			}

			@Override
			public void onQrCode(String url) {
				runOnUiThread(() -> showQr(url));
			}
		};
	}

	/** Password login running: lock its fields. The QR side stays usable. */
	private void busy(String message) {
		setStatus(message, false);
		user.setEnabled(false);
		password.setEnabled(false);
		button.setEnabled(false);
	}

	private void setStatus(String message, boolean error) {
		status.setText(message);
		status.setTextColor(error ? ERROR : TEXT);
	}

	/** Asks for Steam Guard codes on the screen; JavaSteam waits on the returned futures. */
	private final class Authenticator implements IAuthenticator {
		@Override
		public CompletableFuture<String> getDeviceCode(boolean previousCodeWasIncorrect) {
			return askCode((previousCodeWasIncorrect ? "That code was not right. " : "")
					+ "Enter the code from your Steam Mobile app (Steam Guard).");
		}

		@Override
		public CompletableFuture<String> getEmailCode(String email, boolean previousCodeWasIncorrect) {
			return askCode((previousCodeWasIncorrect ? "That code was not right. " : "")
					+ "Enter the Steam Guard code Steam emailed to " + (email == null ? "you" : email) + ".");
		}

		@Override
		public CompletableFuture<Boolean> acceptDeviceConfirmation() {
			// Steam sends an "Approve sign-in?" prompt to the Steam Mobile app (works on this same
			// phone); JavaSteam waits until it is approved.
			runOnUiThread(() -> {
				setStatus("Password OK. Open the Steam app and tap Approve.", false);
				approveInApp.setVisibility(View.VISIBLE);
			});
			return CompletableFuture.completedFuture(true);
		}
	}

	private CompletableFuture<String> askCode(String prompt) {
		CompletableFuture<String> f = new CompletableFuture<>();
		runOnUiThread(() -> {
			pendingCode = f;
			code.setText("");
			code.setVisibility(View.VISIBLE);
			code.setEnabled(true);
			code.requestFocus();
			button.setEnabled(true);
			button.setText("Submit code");
			setStatus(prompt, false);
		});
		return f;
	}

	@Override
	protected void onDestroy() {
		super.onDestroy();
		SteamSession session = SteamSession.get(this);
		session.loginScreenOpen = false;
		if (!finishedByLogin && closedByUser) {
			if (pendingCode != null) pendingCode.cancel(true);
			session.loginCancelled();
		}
	}

	private LinearLayout card() {
		LinearLayout c = new LinearLayout(this);
		c.setOrientation(LinearLayout.VERTICAL);
		c.setPadding(dp(18), dp(14), dp(18), dp(14));
		GradientDrawable d = new GradientDrawable();
		d.setColor(CARD);
		d.setCornerRadius(dp(14));
		d.setStroke(dp(1), CARD_EDGE);
		c.setBackground(d);
		return c;
	}

	private TextView label(String value, int sp, int color, boolean bold) {
		TextView t = new TextView(this);
		t.setText(value);
		t.setTextColor(color);
		t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
		if (bold) t.setTypeface(Typeface.DEFAULT_BOLD);
		t.setPadding(0, dp(3), 0, dp(3));
		return t;
	}

	/** The page the saved Steam logins belong to: autofill matches the fields to it. */
	private static final String STEAM_LOGIN_DOMAIN = "store.steampowered.com";

	private EditText field(String hint, int type) {
		EditText e = new EditText(this) {
			@Override
			public void onProvideAutofillStructure(android.view.ViewStructure structure, int flags) {
				super.onProvideAutofillStructure(structure, flags);
				if (android.os.Build.VERSION.SDK_INT >= 28) structure.setWebDomain(STEAM_LOGIN_DOMAIN);
			}
		};
		e.setHint(hint);
		e.setInputType(type);
		e.setSingleLine(true);
		e.setTypeface(Typeface.DEFAULT); // password input types switch to monospace
		e.setTextColor(Color.WHITE);
		e.setHintTextColor(TEXT_DIM);
		e.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
		e.setPadding(dp(14), dp(10), dp(14), dp(10));
		e.setFocusable(true);
		e.setFocusableInTouchMode(true);
		StateListDrawable bg = new StateListDrawable();
		bg.addState(new int[] {android.R.attr.state_focused}, rounded(FIELD, dp(8), FIELD_FOCUS));
		bg.addState(new int[] {}, rounded(FIELD, dp(8), 0));
		e.setBackground(bg);
		LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		lp.topMargin = dp(8);
		e.setLayoutParams(lp);
		return e;
	}

	private Button primaryButton(String text) {
		Button b = baseButton(text);
		GradientDrawable on = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, new int[] {Color.rgb(71, 191, 255), Color.rgb(26, 68, 194)});
		on.setCornerRadius(dp(8));
		GradientDrawable off = rounded(Color.rgb(61, 76, 93), dp(8), 0);
		StateListDrawable bg = new StateListDrawable();
		bg.addState(new int[] {-android.R.attr.state_enabled}, off);
		bg.addState(new int[] {}, on);
		b.setBackground(bg);
		return b;
	}

	private Button secondaryButton(String text) {
		Button b = baseButton(text);
		StateListDrawable bg = new StateListDrawable();
		bg.addState(new int[] {android.R.attr.state_pressed}, rounded(Color.rgb(74, 92, 112), dp(8), 0));
		bg.addState(new int[] {}, rounded(Color.rgb(61, 76, 93), dp(8), 0));
		b.setBackground(bg);
		return b;
	}

	private Button baseButton(String text) {
		Button b = new Button(this);
		b.setText(text);
		b.setAllCaps(false);
		b.setTextColor(Color.WHITE);
		b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
		b.setTypeface(Typeface.DEFAULT_BOLD);
		b.setStateListAnimator(null);
		LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(46));
		lp.topMargin = dp(10);
		b.setLayoutParams(lp);
		return b;
	}

	private GradientDrawable rounded(int fill, int radius, int stroke) {
		GradientDrawable d = new GradientDrawable();
		d.setColor(fill);
		d.setCornerRadius(radius);
		if (stroke != 0) d.setStroke(dp(2), stroke);
		return d;
	}

	private int dp(int v) {
		return Math.round(v * getResources().getDisplayMetrics().density);
	}
}
