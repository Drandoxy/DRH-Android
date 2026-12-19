package org.drh.steam;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.text.Editable;
import android.text.InputType;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.inputmethod.EditorInfo;
import android.widget.CompoundButton;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;

import java.io.File;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The mods screen, shown after the Steam login and before the game boots: DRH-Launcher's Mods
 * page on the phone. Installed: enable, order, update, remove, and how each mod did last run.
 * Browse: the mods index (the same list DRH-Launcher reads), install with dependencies.
 * Play hands enabled.json's folder to the game (ModLauncher).
 */
public final class LauncherActivity extends Activity {
	// DRH Launcher 0.6.0's theme (ui/theme.slint), so the phone's mods screen looks like the PC's.
	private static final int BG = Color.rgb(0x0f, 0x10, 0x14);
	private static final int PANEL = 0xd9151419;
	private static final int SURFACE_RAISED = Color.rgb(0x20, 0x17, 0x1a);
	private static final int SURFACE_SELECTED = Color.rgb(0x3a, 0x1f, 0x1b);
	private static final int SURFACE_ACCENT = Color.rgb(0x2b, 0x18, 0x16);
	private static final int BORDER_MUTED = Color.rgb(0x34, 0x27, 0x24);
	private static final int BORDER_ACCENT = Color.rgb(0x74, 0x33, 0x25);
	private static final int BORDER_ACCENT_MUTED = Color.rgb(0x6d, 0x33, 0x27);
	private static final int BORDER_NEUTRAL = Color.rgb(0x8a, 0x75, 0x68);
	private static final int ACCENT = Color.rgb(0xc7, 0x33, 0x25);
	private static final int ACCENT_WARM = Color.rgb(0xf0, 0x7a, 0x37);
	private static final int GOLD = Color.rgb(0xf2, 0xb6, 0x4a);
	private static final int TEXT = Color.rgb(0xff, 0xf1, 0xdd);
	private static final int TEXT_TITLE = Color.rgb(0xff, 0xe6, 0xc5);
	private static final int TEXT_MUTED = Color.rgb(0xcb, 0xb8, 0xab);
	private static final int TEXT_SECONDARY = Color.rgb(0xc4, 0x8a, 0x66);
	private static final int TEXT_DIM = Color.rgb(0xa9, 0x9b, 0x91);
	private static final int WARN = Color.rgb(0xd9, 0xc2, 0x7e);
	private static final int ERROR = Color.rgb(0xff, 0x6b, 0x7a);
	private static final int OK = GOLD;

	private Typeface bodyFont;
	private Typeface boldFont;
	private Typeface heavyFont;
	private Typeface titleFont;

	private final ExecutorService worker = Executors.newSingleThreadExecutor();
	private ModStore store;
	private Map<String, ModStore.Entry> installed = Collections.emptyMap();
	private List<String> enabled = new ArrayList<>();
	private Map<String, ModStore.RunResult> lastRun = Collections.emptyMap();
	private boolean indexLoaded;
	private String indexError;
	private boolean browsing;
	private boolean busy;
	private final Set<String> expanded = new HashSet<>();

	private LinearLayout list;
	private TextView status;
	/** The page whose padding follows the insets and the screen width (re-applied when it turns). */
	private View pageView;

	@Override
	public void onConfigurationChanged(android.content.res.Configuration newConfig) {
		super.onConfigurationChanged(newConfig);
		if (pageView != null) pageView.requestApplyInsets();
		fitDock();
	}

	private LinearLayout dock;
	private LinearLayout more;

	/**
	 * A low screen (a phone turned sideways) gets a slim dock: Play beside the install links instead
	 * of a tall Play over them, so the mods list keeps most of the height.
	 */
	private void fitDock() {
		if (dock == null) return;
		android.content.res.Configuration c = getResources().getConfiguration();
		boolean low = c.screenHeightDp < 480 && c.screenWidthDp > c.screenHeightDp;
		dock.setOrientation(low ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
		dock.setGravity(low ? Gravity.CENTER_VERTICAL : Gravity.NO_GRAVITY);
		LinearLayout.LayoutParams linkLp = low
			? new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
			: matchWrap();
		if (low) linkLp.rightMargin = dp(12);
		else linkLp.bottomMargin = dp(12);
		linkRow.setLayoutParams(linkLp);
		play.setLayoutParams(low ? new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f) : matchWrap());
		play.setMinimumHeight(dp(low ? 48 : 72));
		playLabel.setTextSize(TypedValue.COMPLEX_UNIT_SP, low ? 20 : 26);
		more.setOrientation(low ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
		more.setPadding(low ? dp(16) : 0, low ? 0 : dp(8), 0, 0);
		// The dot between the links only reads in a row
		if (more.getChildCount() > 1) more.getChildAt(1).setVisibility(low ? View.GONE : View.VISIBLE);
		more.setLayoutParams(low ? new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT) : matchWrap());
	}
	private TextView tabInstalled;
	private TextView tabBrowse;
	private LinearLayout updateBanner;
	private LinearLayout appUpdateBanner;
	private TextView appUpdateText;
	private Updater.Release appUpdate;
	/** The auto mod update popup while it runs (Play waits for it). */
	private android.app.Dialog modsDialog;
	/** "Update all (N)": only there while installed mods have updates. */
	private TextView updateAllButton;
	private TextView updateText;
	private EditText search;
	private LinearLayout linkRow;
	private EditText link;
	private TextView linkToggle;
	private LinearLayout play;
	private TextView playLabel;
	private TextView playDetail;

	@Override
	protected void onCreate(Bundle savedInstanceState) {
		super.onCreate(savedInstanceState);
		Splash.orient(this);
		ModLauncher.launcherOpen = true;
		store = new ModStore(ModLauncher.modsDir(this));

		// Edge to edge (forced from Android 15): the bars' space is added as padding below, so nothing
		// sits under the status bar, a notch, the navigation bar or the keyboard, on any phone.
		getWindow().setStatusBarColor(Color.TRANSPARENT);
		getWindow().setNavigationBarColor(Color.TRANSPARENT);
		if (android.os.Build.VERSION.SDK_INT >= 30) {
			getWindow().setDecorFitsSystemWindows(false);
		} else {
			getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
					| View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
		}

		loadFonts();
		android.widget.FrameLayout root = new android.widget.FrameLayout(this);
		root.setBackgroundColor(BG);
		// As the launcher: the game's illustration behind the page, under a scrim that is darkest at the top.
		ImageView art = new ImageView(this);
		art.setScaleType(ImageView.ScaleType.CENTER_CROP);
		try (java.io.InputStream in = getAssets().open("Resources/Art2D/background/left.jpg")) {
			android.graphics.BitmapFactory.Options o = new android.graphics.BitmapFactory.Options();
			o.inSampleSize = 2;
			o.inPreferredConfig = android.graphics.Bitmap.Config.RGB_565;
			art.setImageBitmap(android.graphics.BitmapFactory.decodeStream(in, null, o));
		} catch (Exception ignored) {
			// plain background
		}
		root.addView(art, new android.widget.FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
		View scrim = new View(this);
		scrim.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
				new int[] {0xe60f1014, 0xd40f1014, 0xa80f1014}));
		root.addView(scrim, new android.widget.FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

		LinearLayout page = new LinearLayout(this);
		page.setOrientation(LinearLayout.VERTICAL);
		root.addView(page, new android.widget.FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

		LinearLayout content = new LinearLayout(this);
		content.setOrientation(LinearLayout.VERTICAL);
		page.addView(content, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

		// Header, as the launcher's sidebar top: icon, title in the title font, the game's name.
		LinearLayout header = new LinearLayout(this);
		header.setGravity(Gravity.CENTER_VERTICAL);
		ImageView icon = new ImageView(this);
		try {
			icon.setImageDrawable(getPackageManager().getApplicationIcon(getPackageName()));
			header.addView(icon, new LinearLayout.LayoutParams(dp(44), dp(44)));
		} catch (Exception ignored) {
			// no icon
		}
		LinearLayout titles = new LinearLayout(this);
		titles.setOrientation(LinearLayout.VERTICAL);
		titles.setPadding(dp(12), 0, 0, 0);
		TextView title = text("Mods", 22, TEXT_TITLE, titleFont);
		titles.addView(title);
		SteamSession session = SteamSession.peek();
		String who = session == null ? "" : session.personaName;
		// Game and version, then the Steam account: its name with a down arrow opens the account menu
		// A narrow (portrait) screen puts the account on its own line: in one row it was squeezed to a sliver
		boolean narrow = getResources().getConfiguration().screenWidthDp < 600;
		LinearLayout sub = new LinearLayout(this);
		sub.setOrientation(narrow ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
		sub.setGravity(narrow ? Gravity.START : Gravity.CENTER_VERTICAL);
		sub.addView(text("Dungeon Rampage Haxe  ·  v" + Updater.current(this) + (narrow ? "" : "  ·  "), 12, TEXT_SECONDARY, boldFont));
		LinearLayout chip = new LinearLayout(this);
		chip.setGravity(Gravity.CENTER_VERTICAL);
		chip.setPadding(dp(6), dp(4), dp(4), dp(4));
		chip.setBackground(new RippleDrawable(ColorStateList.valueOf(0x40F07A37), null, round(Color.WHITE, 8)));
		TextView name = text(who == null || who.isEmpty() ? "Steam account" : who, 12, TEXT_SECONDARY, boldFont);
		name.setSingleLine(true);
		name.setEllipsize(android.text.TextUtils.TruncateAt.END);
		chip.addView(name);
		ImageView chevron = new ImageView(this);
		chevron.setImageResource(R.drawable.lucide_chevron_down);
		chevron.setImageTintList(ColorStateList.valueOf(TEXT_SECONDARY));
		LinearLayout.LayoutParams chevronLp = new LinearLayout.LayoutParams(dp(14), dp(14));
		chevronLp.leftMargin = dp(3);
		chip.addView(chevron, chevronLp);
		chip.setClickable(true);
		chip.setFocusable(true);
		chip.setContentDescription("Steam accounts");
		chip.setOnClickListener(v -> showAccountMenu(v));
		if (narrow) {
			LinearLayout.LayoutParams chipLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
			chipLp.leftMargin = -dp(6);
			sub.addView(chip, chipLp);
		} else
			sub.addView(chip);
		titles.addView(sub);
		header.addView(titles, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		TextView log = link("Log");
		log.setOnClickListener(v -> showLog());
		header.addView(log);
		// Check for updates: mods and the game itself (Lucide's refresh-cw)
		ImageView refresh = new ImageView(this);
		refresh.setImageResource(R.drawable.lucide_refresh_cw);
		refresh.setImageTintList(ColorStateList.valueOf(TEXT_MUTED));
		refresh.setPadding(dp(10), dp(10), dp(10), dp(10));
		refresh.setBackground(new RippleDrawable(ColorStateList.valueOf(0x40F07A37), null, round(Color.WHITE, 20)));
		refresh.setContentDescription("Check for updates");
		refresh.setClickable(true);
		refresh.setFocusable(true);
		refresh.setOnClickListener(v -> checkForUpdates());
		LinearLayout.LayoutParams refreshLp = new LinearLayout.LayoutParams(dp(42), dp(42));
		refreshLp.leftMargin = dp(2);
		header.addView(refresh, refreshLp);
		// Settings: Lucide's cog
		ImageView gear = new ImageView(this);
		gear.setImageResource(R.drawable.lucide_settings);
		gear.setImageTintList(ColorStateList.valueOf(TEXT_MUTED));
		gear.setPadding(dp(9), dp(9), dp(9), dp(9));
		gear.setBackground(new RippleDrawable(ColorStateList.valueOf(0x40F07A37), null, round(Color.WHITE, 20)));
		gear.setContentDescription("Settings");
		gear.setClickable(true);
		gear.setFocusable(true);
		gear.setOnClickListener(v -> showSettings());
		LinearLayout.LayoutParams gearLp = new LinearLayout.LayoutParams(dp(42), dp(42));
		gearLp.leftMargin = dp(6);
		header.addView(gear, gearLp);
		content.addView(header);

		// A newer version of the app (Updater): shown only when there is one
		appUpdateBanner = new LinearLayout(this);
		appUpdateBanner.setGravity(Gravity.CENTER_VERTICAL);
		appUpdateBanner.setPadding(dp(12), dp(8), dp(8), dp(8));
		GradientDrawable updateShape = round(SURFACE_ACCENT, 8);
		updateShape.setStroke(dp(1), BORDER_ACCENT);
		appUpdateBanner.setBackground(updateShape);
		appUpdateText = text("", 13, TEXT, boldFont);
		appUpdateBanner.addView(appUpdateText, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		TextView updateApp = button("Update", true);
		updateApp.setOnClickListener(v -> updateApp());
		appUpdateBanner.addView(updateApp);
		appUpdateBanner.setVisibility(View.GONE);
		LinearLayout.LayoutParams appUpdateLp = matchWrap();
		appUpdateLp.topMargin = dp(12);
		content.addView(appUpdateBanner, appUpdateLp);

		// Tabs, as the launcher's: two buttons, the selected one red-bordered and lit.
		LinearLayout tabs = new LinearLayout(this);
		tabInstalled = tab("Installed");
		tabBrowse = tab("Catalog");
		tabInstalled.setOnClickListener(v -> setBrowsing(false));
		tabBrowse.setOnClickListener(v -> setBrowsing(true));
		LinearLayout.LayoutParams tabLp = new LinearLayout.LayoutParams(0, dp(40), 1f);
		tabLp.rightMargin = dp(8);
		tabs.addView(tabInstalled, tabLp);
		tabs.addView(tabBrowse, new LinearLayout.LayoutParams(0, dp(40), 1f));
		LinearLayout.LayoutParams tabsLp = matchWrap();
		tabsLp.topMargin = dp(18);
		tabsLp.bottomMargin = dp(12);
		content.addView(tabs, tabsLp);

		search = new EditText(this);
		styleField(search, "Search name or GitHub account");
		search.setImeOptions(EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
		search.addTextChangedListener(new TextWatcher() {
			@Override public void beforeTextChanged(CharSequence s, int a, int b, int c) {}
			@Override public void onTextChanged(CharSequence s, int a, int b, int c) {}
			@Override public void afterTextChanged(Editable s) { render(); }
		});
		LinearLayout.LayoutParams searchLp = matchWrap();
		searchLp.bottomMargin = dp(10);
		content.addView(search, searchLp);

		// Updates: the launcher's "Update all (n)", only while there are any.
		updateBanner = new LinearLayout(this);
		updateBanner.setGravity(Gravity.CENTER_VERTICAL);
		updateText = text("", 13, ACCENT_WARM, boldFont);
		updateBanner.addView(updateText, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		updateAllButton = button("Update all", true);
		updateAllButton.setOnClickListener(v -> updateAll());
		updateBanner.addView(updateAllButton);
		updateBanner.setVisibility(View.GONE);
		LinearLayout.LayoutParams bannerLp = matchWrap();
		bannerLp.bottomMargin = dp(10);
		content.addView(updateBanner, bannerLp);

		status = text("", 13, TEXT_MUTED, bodyFont);
		status.setPadding(dp(2), 0, dp(2), dp(8));
		status.setVisibility(View.GONE);
		content.addView(status);

		ScrollView scroll = new ScrollView(this);
		scroll.setVerticalFadingEdgeEnabled(true);
		scroll.setFadingEdgeLength(dp(12));
		list = new LinearLayout(this);
		list.setOrientation(LinearLayout.VERTICAL);
		list.setPadding(0, 0, 0, dp(8));
		scroll.addView(list);
		content.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

		// The dock: the launcher's Play button, large, and the other ways to add a mod under it.
		dock = new LinearLayout(this);
		dock.setOrientation(LinearLayout.VERTICAL);
		GradientDrawable dockShape = new GradientDrawable();
		dockShape.setColor(0xf2121116);
		dockShape.setStroke(dp(1), BORDER_MUTED);
		dock.setBackground(dockShape);

		linkRow = new LinearLayout(this);
		linkRow.setGravity(Gravity.CENTER_VERTICAL);
		link = new EditText(this);
		styleField(link, "github.com/owner/DRH-Mod-Name");
		link.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
		TextView add = button("Install", true);
		add.setOnClickListener(v -> installLink());
		LinearLayout.LayoutParams linkFieldLp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
		linkFieldLp.rightMargin = dp(8);
		linkRow.addView(link, linkFieldLp);
		linkRow.addView(add);
		linkRow.setVisibility(View.GONE);
		LinearLayout.LayoutParams linkLp = matchWrap();
		linkLp.bottomMargin = dp(12);
		dock.addView(linkRow, linkLp);

		play = new LinearLayout(this);
		play.setOrientation(LinearLayout.VERTICAL);
		play.setGravity(Gravity.CENTER);
		GradientDrawable playShape = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT,
				new int[] {Color.rgb(0xc2, 0x2f, 0x24), Color.rgb(0xd4, 0x41, 0x2a), Color.rgb(0xec, 0x6a, 0x32)});
		playShape.setCornerRadius(dp(8));
		play.setBackground(new RippleDrawable(ColorStateList.valueOf(0x40FFFFFF), playShape, null));
		play.setElevation(dp(8));
		if (android.os.Build.VERSION.SDK_INT >= 28) {
			play.setOutlineAmbientShadowColor(0xffe1502f);
			play.setOutlineSpotShadowColor(0xffe1502f);
		}
		play.setClickable(true);
		play.setFocusable(true);
		playLabel = text("PLAY", 26, Color.rgb(0xff, 0xf7, 0xed), titleFont);
		playLabel.setGravity(Gravity.CENTER);
		playDetail = text("", 12, 0xd9fff7ed, boldFont);
		playDetail.setGravity(Gravity.CENTER);
		play.addView(playLabel, matchWrap());
		play.addView(playDetail, matchWrap());
		play.setOnClickListener(v -> play());
		play.setMinimumHeight(dp(72));
		dock.addView(play, matchWrap());

		more = new LinearLayout(this);
		more.setGravity(Gravity.CENTER);
		more.setPadding(0, dp(8), 0, 0);
		TextView zip = link("Install from a zip");
		zip.setOnClickListener(v -> pickZip());
		linkToggle = link("Install from GitHub");
		linkToggle.setOnClickListener(v -> {
			boolean open = linkRow.getVisibility() != View.VISIBLE;
			linkRow.setVisibility(open ? View.VISIBLE : View.GONE);
			linkToggle.setText(open ? "Close" : "Install from GitHub");
			if (open) link.requestFocus();
		});
		more.addView(zip);
		more.addView(text("·", 13, TEXT_DIM, bodyFont));
		more.addView(linkToggle);
		dock.addView(more, matchWrap());
		page.addView(dock, matchWrap());

		// System bars, cutouts and the keyboard become padding: content below the status bar, the
		// dock above the navigation bar (its colour runs behind the bar) or the keyboard.
		page.setOnApplyWindowInsetsListener((v, insets) -> {
			int left, top, right, bottom;
			if (android.os.Build.VERSION.SDK_INT >= 30) {
				android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
				android.graphics.Insets ime = insets.getInsets(WindowInsets.Type.ime());
				left = bars.left;
				top = bars.top;
				right = bars.right;
				bottom = Math.max(bars.bottom, ime.bottom);
			} else {
				left = insets.getSystemWindowInsetLeft();
				top = insets.getSystemWindowInsetTop();
				right = insets.getSystemWindowInsetRight();
				bottom = insets.getSystemWindowInsetBottom();
			}
			// Landscape fills the whole width; a wide portrait screen keeps the list at a readable width, centred
			android.content.res.Configuration cfg = getResources().getConfiguration();
			int side = cfg.screenWidthDp > cfg.screenHeightDp ? 0
				: Math.max(0, (dp(cfg.screenWidthDp) - left - right - dp(760)) / 2);
			content.setPadding(left + side + dp(16), top + dp(16), right + side + dp(16), 0);
			dock.setPadding(left + side + dp(16), dp(14), right + side + dp(16), bottom + dp(10));
			return android.os.Build.VERSION.SDK_INT >= 30 ? WindowInsets.CONSUMED : insets.consumeSystemWindowInsets();
		});

		setContentView(root);
		pageView = page;
		fitDock();
		// Android 13+ (predictive back) never calls onBackPressed: Back plays here too.
		if (android.os.Build.VERSION.SDK_INT >= 33) {
			getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
					android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::play);
		}
		setBrowsing(false);
		refreshLocal(true);
		checkAppUpdate();
	}

	@Override
	protected void onDestroy() {
		ModLauncher.launcherOpen = false;
		worker.shutdown();
		super.onDestroy();
		// Closed some other way before Play (not a rotation): the game is still waiting, so back it comes.
		if (!ModLauncher.played && !isChangingConfigurations()) ModLauncher.show(getApplicationContext());
	}

	@Override
	public void onBackPressed() {
		play();
	}

	// ---- actions

	private void play() {
		if (busy || modsDialog != null) return;
		if (Updater.autoUpdateMods(this)) autoUpdateThenPlay();
		else startGame();
	}

	private void startGame() {
		try {
			// Only installed ids, in the player's order.
			List<String> keep = new ArrayList<>();
			for (String id : enabled) if (installed.containsKey(id)) keep.add(id);
			store.writeEnabled(keep);
		} catch (Exception e) {
			setStatus("Could not save the mod list: " + e.getMessage(), ERROR);
			return;
		}
		ModLauncher.played = true;
		finish();
	}

	private void setBrowsing(boolean on) {
		browsing = on;
		styleTab(tabInstalled, !on);
		styleTab(tabBrowse, on);
		if (on && !indexLoaded) loadIndex();
		render();
	}

	private void refreshLocal(boolean loadIndexToo) {
		run(null, () -> {
			Map<String, ModStore.Entry> have = store.installed();
			List<String> on = store.enabledIds();
			Map<String, ModStore.RunResult> report = store.lastRun();
			runOnUiThread(() -> {
				installed = have;
				enabled = on;
				lastRun = report;
				render();
			});
			if (loadIndexToo) fetchIndex();
		});
	}

	private void loadIndex() {
		run("Loading the mods list...", this::fetchIndex);
	}

	private void fetchIndex() {
		try {
			store.loadIndex();
			runOnUiThread(() -> {
				indexLoaded = true;
				indexError = null;
				render();
			});
		} catch (Exception e) {
			runOnUiThread(() -> {
				indexError = "Could not load the mods list: " + message(e);
				render();
			});
		}
	}

	/** Mods being installed or updated right now: their row shows a spinner instead of the button. */
	private final Set<String> working = Collections.synchronizedSet(new HashSet<>());

	private void install(ModStore.Entry entry) {
		working.add(entry.id);
		render();
		run("Installing " + entry.name + "...", () -> {
			try {
				List<String> on = new ArrayList<>(enabled);
				List<String> notes = store.install(entry, on);
				working.remove(entry.id);
				done(notes.isEmpty() ? entry.name + " " + entry.version + " installed." : TextUtils.join("\n", notes), notes.isEmpty() ? OK : WARN);
			} finally {
				if (working.remove(entry.id)) runOnUiThread(this::render);
			}
		});
	}

	/** "Installing..." with a small spinner, in place of a row's Install or Update button. */
	private View workingMarker(String label) {
		LinearLayout box = new LinearLayout(this);
		box.setGravity(Gravity.CENTER_VERTICAL);
		android.widget.ProgressBar spin = new android.widget.ProgressBar(this, null, android.R.attr.progressBarStyleSmall);
		spin.setIndeterminate(true);
		spin.setIndeterminateTintList(ColorStateList.valueOf(ACCENT));
		box.addView(spin, new LinearLayout.LayoutParams(dp(18), dp(18)));
		TextView t = text(label, 12, GOLD, boldFont);
		t.setPadding(dp(6), 0, 0, 0);
		box.addView(t);
		box.setMinimumHeight(dp(34));
		return box;
	}

	private void updateAll() {
		List<ModStore.Entry> updates = updates();
		if (updates.isEmpty()) return;
		for (ModStore.Entry e : updates) working.add(e.id);
		render();
		run("Updating " + updates.size() + " mods...", () -> {
			List<String> on = new ArrayList<>(enabled);
			List<String> notes = new ArrayList<>();
			for (ModStore.Entry e : updates) {
				boolean wasOn = on.contains(e.id);
				try {
					notes.addAll(store.install(e, on));
				} finally {
					working.remove(e.id);
				}
				if (!wasOn) on.remove(e.id);
			}
			store.writeEnabled(on);
			done(notes.isEmpty() ? "All mods up to date." : TextUtils.join("\n", notes), notes.isEmpty() ? OK : WARN);
		});
	}

	private void remove(ModStore.Entry entry) {
		run("Removing " + entry.name + "...", () -> {
			List<String> on = new ArrayList<>(enabled);
			store.remove(entry.id, on);
			done(entry.name + " removed. Its settings are kept.", TEXT_DIM);
		});
	}

	private void setEnabled(ModStore.Entry entry, boolean on) {
		List<String> next = new ArrayList<>(enabled);
		String note = null;
		if (on) {
			// Its dependencies too; missing ones are installed from the mods list.
			boolean missing = false;
			for (String dep : entry.needs().keySet()) {
				if (installed.containsKey(dep)) {
					if (!next.contains(dep)) next.add(dep);
				} else {
					missing = true;
				}
			}
			if (!next.contains(entry.id)) next.add(entry.id);
			if (missing) {
				ModStore.Entry e = entry;
				run("Installing what " + entry.name + " needs...", () -> {
					if (!indexLoaded) store.loadIndex();
					List<String> notes = store.install(e, next);
					done(notes.isEmpty() ? "" : TextUtils.join("\n", notes), WARN);
				});
				return;
			}
		} else {
			next.remove(entry.id);
			// Mods needing it stop with it, or the game would fail them.
			boolean changed = true;
			List<String> stopped = new ArrayList<>();
			while (changed) {
				changed = false;
				for (ModStore.Entry e : installed.values()) {
					if (next.contains(e.id)) {
						for (String dep : e.needs().keySet()) {
							if (!next.contains(dep)) {
								next.remove(e.id);
								stopped.add(e.name);
								changed = true;
								break;
							}
						}
					}
				}
			}
			if (!stopped.isEmpty()) note = "Also turned off (they need it): " + TextUtils.join(", ", stopped);
		}
		try {
			store.writeEnabled(next);
			enabled = next;
		} catch (Exception e) {
			note = "Could not save: " + message(e);
		}
		render();
		if (note != null) setStatus(note, WARN);
	}

	private void move(String id, int by) {
		int i = enabled.indexOf(id);
		int j = i + by;
		if (i < 0 || j < 0 || j >= enabled.size()) return;
		List<String> next = new ArrayList<>(enabled);
		Collections.swap(next, i, j);
		try {
			store.writeEnabled(next);
			enabled = next;
		} catch (Exception e) {
			setStatus("Could not save: " + message(e), ERROR);
		}
		render();
	}

	private void installLink() {
		String text = link.getText().toString();
		if (text.trim().isEmpty()) return;
		run("Reading the repository's latest release...", () -> {
			ModStore.Entry e = store.fromRepository(text);
			if (!indexLoaded) {
				try {
					store.loadIndex();
				} catch (Exception ignored) {
					// dependencies then come from what is installed
				}
			}
			List<String> on = new ArrayList<>(enabled);
			List<String> notes = store.install(e, on);
			runOnUiThread(() -> {
				link.setText("");
				linkRow.setVisibility(View.GONE);
			});
			done(e.name + " " + e.version + " installed (not reviewed by the mods list)."
					+ (notes.isEmpty() ? "" : "\n" + TextUtils.join("\n", notes)), notes.isEmpty() ? OK : WARN);
		});
	}

	private static final int PICK_ZIP = 41;

	/** The system file picker, zips only (some file apps call them octet-stream). */
	private void pickZip() {
		if (busy) return;
		Intent pick = new Intent(Intent.ACTION_OPEN_DOCUMENT);
		pick.addCategory(Intent.CATEGORY_OPENABLE);
		pick.setType("*/*");
		pick.putExtra(Intent.EXTRA_MIME_TYPES, new String[] {"application/zip", "application/x-zip-compressed", "application/octet-stream"});
		try {
			startActivityForResult(pick, PICK_ZIP);
		} catch (Exception e) {
			setStatus("No file picker on this phone.", ERROR);
		}
	}

	@Override
	protected void onActivityResult(int request, int result, Intent data) {
		super.onActivityResult(request, result, data);
		if (request != PICK_ZIP || result != RESULT_OK || data == null || data.getData() == null) return;
		Uri uri = data.getData();
		run("Reading the zip...", () -> {
			String fileName = displayName(uri);
			byte[] bytes;
			try (java.io.InputStream in = getContentResolver().openInputStream(uri)) {
				if (in == null) throw new java.io.IOException("Cannot open " + fileName);
				java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
				byte[] buf = new byte[65536];
				int n;
				while ((n = in.read(buf)) > 0) {
					out.write(buf, 0, n);
					if (out.size() > (64 << 20)) throw new java.io.IOException(fileName + " is over 64 MB: not a mod zip");
				}
				bytes = out.toByteArray();
			}
			ModStore.Entry e = ModStore.fromZip(bytes, fileName);
			if (!indexLoaded) {
				try {
					store.loadIndex();
				} catch (Exception ignored) {
					// dependencies then come from what is installed
				}
			}
			List<String> on = new ArrayList<>(enabled);
			List<String> notes = store.install(e, on);
			done(e.name + " " + e.version + " installed from " + fileName + " (not reviewed by the mods list)."
					+ (notes.isEmpty() ? "" : "\n" + TextUtils.join("\n", notes)), notes.isEmpty() ? OK : WARN);
		});
	}

	private String displayName(Uri uri) {
		try (android.database.Cursor c = getContentResolver().query(uri, new String[] {android.provider.OpenableColumns.DISPLAY_NAME}, null, null, null)) {
			if (c != null && c.moveToFirst() && !c.isNull(0)) return c.getString(0);
		} catch (Exception ignored) {
			// no name
		}
		String last = uri.getLastPathSegment();
		return last == null ? "the zip" : last;
	}

	private interface Job {
		void run() throws Exception;
	}

	private void run(String message, Job job) {
		if (message != null) {
			busy = true;
			setStatus(message, TEXT_DIM);
			setPlayEnabled(false);
		}
		worker.execute(() -> {
			try {
				job.run();
			} catch (Exception e) {
				runOnUiThread(() -> setStatus(message(e), ERROR));
			} finally {
				if (message != null) runOnUiThread(() -> {
					busy = false;
					setPlayEnabled(true);
				});
			}
		});
	}

	/** After an install, update or remove: reread the folder, then show the outcome. */
	private void done(String message, int colour) {
		Map<String, ModStore.Entry> have = store.installed();
		List<String> on = store.enabledIds();
		runOnUiThread(() -> {
			installed = have;
			enabled = on;
			render();
			setStatus(message, colour);
		});
	}

	private List<ModStore.Entry> updates() {
		List<ModStore.Entry> out = new ArrayList<>();
		if (!indexLoaded) return out;
		for (ModStore.Entry have : installed.values()) {
			ModStore.Entry best = store.best(have.id, null);
			if (best != null && ModStore.compare(best.version, have.version) > 0) out.add(best);
		}
		return out;
	}

	// ---- app updates and settings

	/** The refresh button: the mods list and the app's own update, checked again now. */
	private void checkForUpdates() {
		if (busy) return;
		run("Checking for updates...", () -> {
			store.loadIndex();
			Updater.Release r = Updater.check(getApplicationContext());
			runOnUiThread(() -> {
				if (isFinishing()) return;
				indexLoaded = true;
				indexError = null;
				appUpdate = r;
				if (r != null) {
					appUpdateText.setText("New version v" + r.version + (r.dev ? " (dev build)" : "") + "  ·  you have v" + Updater.current(this));
					appUpdateBanner.setVisibility(View.VISIBLE);
				} else {
					appUpdateBanner.setVisibility(View.GONE);
				}
				render();
				int mods = updates().size();
				String what = (r != null ? "New game version v" + r.version : "")
						+ (r != null && mods > 0 ? "  ·  " : "")
						+ (mods > 0 ? mods + (mods == 1 ? " mod update" : " mod updates") : "");
				setStatus(what.isEmpty() ? "Everything is up to date" : what, OK);
			});
		});
	}

	private void checkAppUpdate() {
		new Thread(() -> {
			Updater.Release r = Updater.check(getApplicationContext());
			runOnUiThread(() -> {
				if (isFinishing()) return;
				appUpdate = r;
				if (r == null) {
					appUpdateBanner.setVisibility(View.GONE);
					return;
				}
				appUpdateText.setText("New version v" + r.version + (r.dev ? " (dev build)" : "") + "  ·  you have v" + Updater.current(this));
				appUpdateBanner.setVisibility(View.VISIBLE);
			});
		}, "DRH update check").start();
	}

	private void updateApp() {
		Updater.Release r = appUpdate;
		if (r == null) return;
		if (!Updater.mayInstall(this)) {
			setStatus("Allow installing from this app, then tap Update again.", WARN);
			try {
				startActivity(Updater.allowInstallsScreen(this));
			} catch (Exception ignored) {
				// no such screen
			}
			return;
		}
		final boolean[] cancelled = {false};
		LinearLayout box = dialogBox("Updating to v" + r.version + (r.dev ? " (dev build)" : ""));
		TextView line = text("Downloading...", 13, TEXT_MUTED, bodyFont);
		box.addView(line);
		android.widget.ProgressBar bar = progressBar();
		box.addView(bar, barLp());
		TextView cancel = button("Cancel", false);
		box.addView(buttonRow(cancel));
		android.app.Dialog dialog = showDialog(box, false);
		cancel.setOnClickListener(v -> {
			cancelled[0] = true;
			dialog.dismiss();
		});
		new Thread(() -> {
			try {
				Updater.install(getApplicationContext(), r, (done, total) -> runOnUiThread(() -> {
					if (total > 0) {
						bar.setIndeterminate(false);
						bar.setProgress((int) (done * 1000 / total));
					}
					line.setText("Downloading... " + (done >> 20) + (total > 0 ? " / " + (total >> 20) : "") + " MB");
				}), () -> cancelled[0]);
				runOnUiThread(() -> {
					dialog.dismiss();
					setStatus("Downloaded: confirm the update in Android's installer.", OK);
				});
			} catch (Exception e) {
				runOnUiThread(() -> {
					dialog.dismiss();
					if (!cancelled[0]) setStatus("Update failed: " + message(e), ERROR);
				});
			}
		}, "DRH update").start();
	}

	/** The gear: Auto update mods, Install dev builds; Save or Cancel. */
	/**
	 * The account menu under the account name: saved Steam logins (the active one ticked; tap another to
	 * switch, which restarts the app), Add new account, and Log out in red.
	 */
	private void showAccountMenu(View anchor) {
		SteamSession session = SteamSession.peek();
		if (session == null) return;
		LinearLayout box = new LinearLayout(this);
		box.setOrientation(LinearLayout.VERTICAL);
		box.setPadding(dp(6), dp(6), dp(6), dp(6));
		GradientDrawable shape = round(SURFACE_RAISED, 10);
		shape.setStroke(dp(1), BORDER_ACCENT);
		box.setBackground(shape);
		final android.widget.PopupWindow[] popup = {null};
		for (TokenStore.Account a : session.accounts()) {
			LinearLayout row = menuRow();
			TextView name = text(a.label(), 14, a.slot == 0 ? TEXT : TEXT_MUTED, boldFont);
			row.addView(name, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
			if (a.slot == 0) {
				row.addView(text("\u2713", 15, GOLD, boldFont));
			} else {
				row.setOnClickListener(v -> session.switchAccount(a.slot));
				TextView remove = text("\u2715", 13, TEXT_DIM, boldFont);
				remove.setPadding(dp(12), dp(4), dp(4), dp(4));
				remove.setContentDescription("Remove " + a.account);
				remove.setOnClickListener(v -> {
					session.forgetAccount(a.slot);
					if (popup[0] != null) popup[0].dismiss();
					showAccountMenu(anchor);
				});
				row.addView(remove);
			}
			box.addView(row);
		}
		View line = new View(this);
		line.setBackgroundColor(BORDER_MUTED);
		LinearLayout.LayoutParams lineLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1));
		lineLp.topMargin = dp(4);
		lineLp.bottomMargin = dp(4);
		box.addView(line, lineLp);
		LinearLayout add = menuRow();
		add.addView(text("Add new account", 14, TEXT, boldFont));
		add.setOnClickListener(v -> session.switchAccount(-1));
		box.addView(add);
		LinearLayout out = menuRow();
		out.addView(text("Log out", 14, ERROR, boldFont));
		out.setOnClickListener(v -> session.logOut());
		box.addView(out);
		popup[0] = new android.widget.PopupWindow(box, dp(300), ViewGroup.LayoutParams.WRAP_CONTENT, true);
		popup[0].setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(Color.TRANSPARENT));
		popup[0].setOutsideTouchable(true);
		popup[0].setElevation(dp(8));
		popup[0].showAsDropDown(anchor, 0, dp(4));
	}

	private LinearLayout menuRow() {
		LinearLayout row = new LinearLayout(this);
		row.setGravity(Gravity.CENTER_VERTICAL);
		row.setPadding(dp(12), dp(10), dp(12), dp(10));
		row.setMinimumHeight(dp(44));
		row.setBackground(new RippleDrawable(ColorStateList.valueOf(0x40F07A37), null, round(Color.WHITE, 8)));
		row.setClickable(true);
		return row;
	}

	private void showSettings() {
		LinearLayout box = dialogBox("Settings");
		final boolean[] mods = {Updater.autoUpdateMods(this)};
		final boolean[] dev = {Updater.devBuilds(this)};
		box.addView(settingRow("Auto update mods", "Installs mod updates when you press Play, then starts the game.", mods));
		box.addView(settingRow("Install dev builds", "Test versions count as updates too, not only stable ones.", dev));
		TextView cancel = button("Cancel", false);
		TextView save = button("Save", true);
		box.addView(buttonRow(cancel, save));
		android.app.Dialog dialog = showDialog(box, true);
		cancel.setOnClickListener(v -> dialog.dismiss());
		save.setOnClickListener(v -> {
			boolean devChanged = dev[0] != Updater.devBuilds(this);
			Updater.prefs(this).edit().putBoolean(Updater.KEY_AUTO_MODS, mods[0]).putBoolean(Updater.KEY_DEV, dev[0]).apply();
			// The image resolution setting was removed (no measured gain): a saved lower value goes back to full
			Updater.setImageScale(this, 1f);
			dialog.dismiss();
			if (devChanged) checkAppUpdate();
		});
	}

	private View settingRow(String name, String detail, boolean[] value) {
		LinearLayout row = new LinearLayout(this);
		row.setGravity(Gravity.CENTER_VERTICAL);
		row.setPadding(0, dp(8), 0, dp(8));
		LinearLayout box = new LinearLayout(this);
		box.addView(check(value[0]));
		row.addView(box);
		LinearLayout words = new LinearLayout(this);
		words.setOrientation(LinearLayout.VERTICAL);
		words.addView(text(name, 15, TEXT, boldFont));
		words.addView(text(detail, 12, TEXT_DIM, bodyFont));
		row.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		row.setClickable(true);
		row.setOnClickListener(v -> {
			value[0] = !value[0];
			box.removeAllViews();
			box.addView(check(value[0]));
		});
		return row;
	}

	/** A setting with a few choices, as a row of buttons; the chosen one lit. */
	private View choiceRow(String name, String detail, String[] labels, float[] values, float[] value) {
		LinearLayout row = new LinearLayout(this);
		row.setOrientation(LinearLayout.VERTICAL);
		row.setPadding(0, dp(8), 0, dp(8));
		row.addView(text(name, 15, TEXT, boldFont));
		row.addView(text(detail, 12, TEXT_DIM, bodyFont));
		LinearLayout buttons = new LinearLayout(this);
		buttons.setPadding(0, dp(8), 0, 0);
		TextView[] all = new TextView[labels.length];
		Runnable paint = () -> {
			for (int i = 0; i < all.length; i++) styleTab(all[i], Math.abs(values[i] - value[0]) < 0.01f);
		};
		for (int i = 0; i < labels.length; i++) {
			final int n = i;
			all[i] = tab(labels[i]);
			all[i].setOnClickListener(v -> {
				value[0] = values[n];
				paint.run();
			});
			LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(36), 1f);
			if (i > 0) lp.leftMargin = dp(8);
			buttons.addView(all[i], lp);
		}
		paint.run();
		row.addView(buttons);
		return row;
	}

	/**
	 * Play with "Auto update mods" on: every installed mod with an update is installed first, with a
	 * progress popup; the game starts only once all of them succeeded.
	 */
	private void autoUpdateThenPlay() {
		LinearLayout box = dialogBox("Updating mods");
		TextView line = text("Checking for mod updates...", 13, TEXT_MUTED, bodyFont);
		box.addView(line);
		android.widget.ProgressBar bar = progressBar();
		box.addView(bar, barLp());
		LinearLayout buttons = new LinearLayout(this);
		box.addView(buttons);
		modsDialog = showDialog(box, false);
		busy = true;
		setPlayEnabled(false);
		worker.execute(() -> {
			String failed = null;
			int count = 0;
			try {
				if (!indexLoaded) {
					store.loadIndex();
					runOnUiThread(() -> indexLoaded = true);
					indexLoaded = true;
				}
				List<ModStore.Entry> todo = updates();
				count = todo.size();
				List<String> on = new ArrayList<>(enabled);
				for (int i = 0; i < todo.size(); i++) {
					ModStore.Entry e = todo.get(i);
					final int n = i;
					runOnUiThread(() -> {
						bar.setIndeterminate(false);
						bar.setProgress(n * 1000 / todo.size());
						line.setText("Updating " + (n + 1) + " of " + todo.size() + ": " + e.name + " " + e.version);
					});
					boolean wasOn = on.contains(e.id);
					try {
						store.install(e, on);
					} catch (Exception ex) {
						failed = e.name + ": " + message(ex);
						break;
					}
					if (!wasOn) on.remove(e.id);
				}
				if (failed == null && count > 0) store.writeEnabled(on);
			} catch (Exception ex) {
				failed = "Could not check mod updates: " + message(ex);
			}
			Map<String, ModStore.Entry> have = store.installed();
			List<String> nowOn = store.enabledIds();
			final String why = failed;
			final int updated = count;
			runOnUiThread(() -> {
				installed = have;
				enabled = nowOn;
				busy = false;
				setPlayEnabled(true);
				render();
				if (why == null) {
					bar.setProgress(1000);
					line.setText(updated == 0 ? "All mods are up to date. Starting..." : updated + (updated == 1 ? " mod" : " mods") + " updated. Starting...");
					play.postDelayed(() -> {
						closeModsDialog();
						startGame();
					}, updated == 0 ? 250 : 700);
					return;
				}
				// Not every update went in: the player decides
				line.setText(why);
				line.setTextColor(ERROR);
				bar.setVisibility(View.GONE);
				TextView back = button("Back", false);
				TextView anyway = button("Play anyway", true);
				back.setOnClickListener(v -> closeModsDialog());
				anyway.setOnClickListener(v -> {
					closeModsDialog();
					startGame();
				});
				buttons.addView(buttonRow(back, anyway), new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
			});
		});
	}

	private void closeModsDialog() {
		if (modsDialog != null) modsDialog.dismiss();
		modsDialog = null;
	}

	/** A popup card in the launcher's style, with its title. */
	private LinearLayout dialogBox(String heading) {
		LinearLayout box = new LinearLayout(this);
		box.setOrientation(LinearLayout.VERTICAL);
		box.setPadding(dp(20), dp(18), dp(20), dp(16));
		GradientDrawable shape = round(SURFACE_RAISED, 12);
		shape.setStroke(dp(1), BORDER_ACCENT);
		box.setBackground(shape);
		TextView t = text(heading, 19, TEXT_TITLE, titleFont);
		t.setPadding(0, 0, 0, dp(10));
		box.addView(t);
		return box;
	}

	private android.app.Dialog showDialog(View box, boolean cancelable) {
		android.app.Dialog d = new android.app.Dialog(this);
		d.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE);
		android.widget.FrameLayout frame = new android.widget.FrameLayout(this);
		int width = Math.min(getResources().getDisplayMetrics().widthPixels - dp(32), dp(460));
		frame.addView(box, new android.widget.FrameLayout.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT));
		d.setContentView(frame);
		d.setCancelable(cancelable);
		if (d.getWindow() != null) d.getWindow().setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(Color.TRANSPARENT));
		d.show();
		return d;
	}

	private android.widget.ProgressBar progressBar() {
		android.widget.ProgressBar bar = new android.widget.ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
		bar.setMax(1000);
		bar.setIndeterminate(true);
		bar.setProgressTintList(ColorStateList.valueOf(ACCENT_WARM));
		bar.setIndeterminateTintList(ColorStateList.valueOf(ACCENT_WARM));
		return bar;
	}

	private LinearLayout.LayoutParams barLp() {
		LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(10));
		lp.topMargin = dp(12);
		lp.bottomMargin = dp(6);
		return lp;
	}

	private LinearLayout buttonRow(TextView... buttons) {
		LinearLayout row = new LinearLayout(this);
		row.setGravity(Gravity.END);
		row.setPadding(0, dp(12), 0, 0);
		for (TextView b : buttons) {
			LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
			lp.leftMargin = dp(8);
			row.addView(b, lp);
		}
		return row;
	}

	// ---- list

	private void render() {
		if (list == null) return;
		list.removeAllViews();
		int count = installed.size();
		tabInstalled.setText("Installed (" + count + ")");
		tabBrowse.setText("Catalog");
		List<ModStore.Entry> updates = updates();
		updateText.setText(updates.size() == 1 ? "1 update available" : updates.size() + " updates available");
		updateAllButton.setText("Update all (" + updates.size() + ")");
		// Not while an update runs (its rows show the spinner); gone with nothing to update
		updateBanner.setVisibility(!updates.isEmpty() && working.isEmpty() ? View.VISIBLE : View.GONE);
		int on = 0;
		for (String id : enabled) if (installed.containsKey(id)) on++;
		playDetail.setText(on == 0 ? "WITHOUT MODS" : "WITH " + on + (on == 1 ? " MOD" : " MODS"));

		if (browsing) {
			if (indexError != null) {
				list.addView(note(indexError + "\nCheck the internet connection, then open Browse again.", ERROR));
				indexLoaded = false;
				return;
			}
			if (!indexLoaded) {
				list.addView(note("Loading the mods list...", TEXT_DIM));
				return;
			}
			String q = search.getText().toString().trim().toLowerCase(Locale.ROOT);
			List<ModStore.Entry> shown = new ArrayList<>();
			for (String id : store.index.keySet()) {
				if ("api".equals(id)) continue; // a library: installed with the mods that need it
				ModStore.Entry e = store.best(id, null);
				if (e == null) continue;
				if (!q.isEmpty() && !(e.name + " " + e.description + " " + e.author + " " + e.id + " " + e.source).toLowerCase(Locale.ROOT).contains(q)) continue;
				shown.add(e);
			}
			shown.sort((a, b) -> Integer.compare(store.totalDownloads(b.id), store.totalDownloads(a.id)));
			if (shown.isEmpty()) list.addView(note("No mods found.", TEXT_DIM));
			for (ModStore.Entry e : shown) list.addView(browseCard(e));
			return;
		}

		if (installed.isEmpty()) {
			list.addView(note("No mods installed. Open Browse to add some, or tap Play.", TEXT_DIM));
			return;
		}
		// Enabled ones first, in load order, then the rest.
		List<ModStore.Entry> ordered = new ArrayList<>();
		for (String id : enabled) {
			ModStore.Entry e = installed.get(id);
			if (e != null) ordered.add(e);
		}
		for (ModStore.Entry e : installed.values()) if (!ordered.contains(e)) ordered.add(e);
		String q = search.getText().toString().trim().toLowerCase(Locale.ROOT);
		int shown = 0;
		for (ModStore.Entry e : ordered) {
			if (!q.isEmpty() && !(e.name + " " + e.description + " " + e.author + " " + e.id + " " + e.source).toLowerCase(Locale.ROOT).contains(q)) continue;
			list.addView(installedCard(e));
			shown++;
		}
		if (shown == 0) list.addView(note("No installed mod matches.", TEXT_DIM));
	}

	/** An installed mod, as the launcher's ModRow: its check, name and version, tags, the load order. */
	private View installedCard(ModStore.Entry e) {
		boolean isOn = enabled.contains(e.id);
		LinearLayout card = card();
		LinearLayout top = new LinearLayout(this);
		top.setGravity(Gravity.CENTER_VERTICAL);
		TextView check = check(isOn);
		check.setOnClickListener(v -> setEnabled(e, !isOn));
		top.addView(check);

		LinearLayout text = new LinearLayout(this);
		text.setOrientation(LinearLayout.VERTICAL);
		text.setPadding(dp(12), 0, dp(8), 0);
		text.setAlpha(isOn ? 1f : 0.55f); // disabled, it keeps its place, toned down
		LinearLayout nameLine = new LinearLayout(this);
		nameLine.setGravity(Gravity.BOTTOM);
		TextView name = text(e.name, 15, TEXT, heavyFont);
		name.setSingleLine(true);
		name.setEllipsize(TextUtils.TruncateAt.END);
		nameLine.addView(name, shrink());
		TextView version = text(e.version, 12, TEXT_DIM, bodyFont);
		version.setPadding(dp(8), 0, 0, dp(1));
		nameLine.addView(version);
		text.addView(nameLine);
		if (!e.description.isEmpty()) {
			TextView d = text(e.description, 12, TEXT_MUTED, bodyFont);
			d.setMaxLines(expanded.contains(e.id) ? 20 : 2);
			d.setEllipsize(TextUtils.TruncateAt.END);
			d.setPadding(0, dp(3), 0, 0);
			text.addView(d);
		}
		top.addView(text, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		if (isOn) {
			int at = enabled.indexOf(e.id);
			TextView up = stepper("▲", at > 0);
			TextView down = stepper("▼", at >= 0 && at < enabled.size() - 1);
			up.setOnClickListener(v -> move(e.id, -1));
			down.setOnClickListener(v -> move(e.id, 1));
			top.addView(up);
			LinearLayout.LayoutParams downLp = new LinearLayout.LayoutParams(dp(34), dp(34));
			downLp.leftMargin = dp(6);
			top.addView(down, downLp);
		}
		card.addView(top);

		// Tags, as the launcher's: outlined, gold for what is fine, yellow for a warning, red for a problem.
		LinearLayout tags = new LinearLayout(this);
		tags.setGravity(Gravity.CENTER_VERTICAL);
		tags.setPadding(dp(46), dp(8), 0, 0);
		ModStore.RunResult r = lastRun.get(e.id);
		if (r != null && isOn) {
			if ("ok".equals(r.status)) {
				boolean slow = r.mode.equals("interpreted") || r.mode.equals("mixed");
				tags.addView(tag(r.mode.isEmpty() ? "Loaded" : capital(r.mode), slow ? WARN : GOLD), gap());
			} else if (!r.status.isEmpty()) {
				tags.addView(tag(capital(r.status), ERROR), gap());
			}
		}
		if (e.usesExtends) tags.addView(tag("Extends", BORDER_NEUTRAL), gap());
		if (!e.fitsGame()) tags.addView(tag("DRH " + e.drh, WARN), gap());
		ModStore.Entry best = indexLoaded ? store.best(e.id, null) : null;
		boolean hasUpdate = best != null && ModStore.compare(best.version, e.version) > 0;
		tags.addView(new View(this), new LinearLayout.LayoutParams(0, 1, 1f));
		if (working.contains(e.id)) {
			tags.addView(workingMarker("Updating..."));
		} else if (hasUpdate) {
			TextView update = button("Update to " + best.version, true);
			update.setOnClickListener(v -> install(best));
			tags.addView(update);
		}
		if (tags.getChildCount() > 1) card.addView(tags);
		if (r != null && isOn && !r.error.isEmpty()) {
			TextView err = small(r.error, "ok".equals(r.status) ? TEXT_DIM : ERROR);
			err.setPadding(dp(46), dp(6), 0, 0);
			card.addView(err);
		}
		if (indexLoaded) {
			String why = store.yankedReason(e.id, e.version);
			if (!why.isEmpty()) {
				TextView y = small("Withdrawn from the mods list: " + why, ERROR);
				y.setPadding(dp(46), dp(6), 0, 0);
				card.addView(y);
			}
		}
		// Opened (tap the card): the README text, the source, and Remove.
		if (expanded.contains(e.id)) {
			addDescription(card, e);
			LinearLayout actions = new LinearLayout(this);
			actions.setGravity(Gravity.END);
			actions.setPadding(0, dp(10), 0, 0);
			TextView remove = button("Remove", false);
			remove.setOnClickListener(v -> {
				List<String> users = store.dependents(e.id, installed, enabled);
				users.remove(e.name);
				if (!users.isEmpty() && remove.getTag() == null) {
					remove.setTag(Boolean.TRUE);
					remove.setText("Remove anyway");
					setStatus("Needed by: " + TextUtils.join(", ", users), WARN);
					return;
				}
				remove(e);
			});
			actions.addView(remove);
			card.addView(actions);
		}
		card.setOnClickListener(v -> {
			if (!expanded.remove(e.id)) expanded.add(e.id);
			render();
		});
		return card;
	}

	/** A mod in the Catalog, as the launcher's ModCard: name, summary, author and downloads, tags. */
	private View browseCard(ModStore.Entry e) {
		ModStore.Entry have = installed.get(e.id);
		LinearLayout card = card();
		LinearLayout top = new LinearLayout(this);
		top.setGravity(Gravity.CENTER_VERTICAL);
		LinearLayout text = new LinearLayout(this);
		text.setOrientation(LinearLayout.VERTICAL);
		TextView name = text(e.name, 15, TEXT, heavyFont);
		name.setSingleLine(true);
		name.setEllipsize(TextUtils.TruncateAt.END);
		text.addView(name);
		if (!e.description.isEmpty()) {
			TextView d = text(e.description, 12, TEXT_MUTED, bodyFont);
			d.setMaxLines(expanded.contains(e.id) ? 20 : 2);
			d.setEllipsize(TextUtils.TruncateAt.END);
			d.setPadding(0, dp(4), 0, 0);
			text.addView(d);
		}
		top.addView(text, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		View action;
		if (working.contains(e.id)) {
			action = workingMarker(have == null ? "Installing..." : "Updating...");
		} else if (have == null) {
			action = button("Install", true);
			action.setOnClickListener(v -> install(e));
		} else if (ModStore.compare(e.version, have.version) > 0) {
			action = button("Update", true);
			action.setOnClickListener(v -> install(e));
		} else {
			action = text("Installed", 12, GOLD, boldFont);
		}
		LinearLayout.LayoutParams actionLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		actionLp.leftMargin = dp(10);
		top.addView(action, actionLp);
		card.addView(top);

		LinearLayout meta = new LinearLayout(this);
		meta.setGravity(Gravity.CENTER_VERTICAL);
		meta.setPadding(0, dp(8), 0, 0);
		String owner = githubOwner(e.source);
		String who = e.author + (owner.isEmpty() || owner.equalsIgnoreCase(e.author) ? "" : "  ·  @" + owner);
		TextView author = text(who, 11, TEXT_DIM, bodyFont);
		author.setSingleLine(true);
		author.setEllipsize(TextUtils.TruncateAt.END);
		meta.addView(author, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
		meta.addView(text("⤓ " + String.format(Locale.ROOT, "%,d", store.totalDownloads(e.id)), 11, TEXT_DIM, bodyFont), gap());
		meta.addView(text("v" + e.version, 11, TEXT_DIM, bodyFont), gap());
		if (e.usesExtends) meta.addView(tag("Extends", BORDER_NEUTRAL), gap());
		if (!e.fitsGame()) meta.addView(tag("DRH " + e.drh, WARN));
		card.addView(meta);
		if (expanded.contains(e.id)) addDescription(card, e);
		card.setOnClickListener(v -> {
			if (!expanded.remove(e.id)) expanded.add(e.id);
			render();
		});
		return card;
	}

	private static String githubOwner(String source) {
		java.util.regex.Matcher m = java.util.regex.Pattern.compile("github\\.com/([A-Za-z0-9_.-]+)").matcher(source == null ? "" : source);
		return m.find() ? m.group(1) : "";
	}

	private static String capital(String s) {
		return s.isEmpty() ? s : s.substring(0, 1).toUpperCase(Locale.ROOT) + s.substring(1);
	}

	/** An opened card: the README text the mods list carries, and the source link. */
	private void addDescription(LinearLayout card, ModStore.Entry e) {
		ModStore.Entry indexed = indexLoaded ? store.best(e.id, null) : null;
		String longText = indexed != null ? indexed.longDescription : e.longDescription;
		String source = indexed != null ? indexed.source : e.source;
		if (longText != null && !longText.isEmpty()) {
			TextView t = text(plain(longText), 12, TEXT_MUTED, bodyFont);
			t.setPadding(0, dp(10), 0, 0);
			t.setLineSpacing(dp(2), 1f);
			card.addView(t);
		}
		if (source != null && !source.isEmpty()) {
			TextView s = text(source, 12, ACCENT_WARM, boldFont);
			s.setPadding(0, dp(8), 0, 0);
			s.setOnClickListener(v -> {
				try {
					startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(source)));
				} catch (Exception ignored) {
					// no browser
				}
			});
			card.addView(s);
		}
	}

	/** Markdown, readable as plain text. */
	private static String plain(String md) {
		return md.replaceAll("<!--[\\s\\S]*?-->", "")
				.replaceAll("!\\[[^\\]]*\\]\\([^)]*\\)", "")
				.replaceAll("\\[([^\\]]+)\\]\\([^)]*\\)", "$1")
				.replaceAll("(?m)^#{1,6}\\s*", "")
				.replaceAll("\\*\\*|__|`", "")
				.replaceAll("(?m)^\\s*[-*]\\s+", "• ")
				.replaceAll("\\n{3,}", "\n\n")
				.trim();
	}

	// ---- views

	private void setStatus(String message, int colour) {
		status.setText(message == null ? "" : message);
		status.setTextColor(colour);
		status.setVisibility(message == null || message.isEmpty() ? View.GONE : View.VISIBLE);
	}

	private void setPlayEnabled(boolean on) {
		play.setEnabled(on);
		play.setAlpha(on ? 1f : 0.45f);
	}

	/** The mods' log from the last game run (written by the game, see android.ModLog), newest lines last. */
	private void showLog() {
		File dir = new File(getFilesDir(), "logs");
		File file = new File(dir, "mods.log");
		String text = tail(file, 64 * 1024);
		if (text.trim().isEmpty()) text = "No mod log yet. It is written while the game runs with mods.";
		TextView body = label(text, 11, TEXT, false);
		body.setTypeface(Typeface.MONOSPACE);
		body.setTextIsSelectable(true);
		body.setPadding(dp(16), dp(8), dp(16), dp(8));
		ScrollView box = new ScrollView(this);
		box.addView(body);
		box.post(() -> box.fullScroll(View.FOCUS_DOWN));
		String shareText = text;
		new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
				.setTitle("Mod log (last run)")
				.setView(box)
				.setPositiveButton("Close", null)
				.setNeutralButton("Share", (d, w) -> {
					Intent send = new Intent(Intent.ACTION_SEND);
					send.setType("text/plain");
					send.putExtra(Intent.EXTRA_SUBJECT, "DRH mod log");
					send.putExtra(Intent.EXTRA_TEXT, shareText);
					try {
						startActivity(Intent.createChooser(send, "Share the mod log"));
					} catch (Exception ignored) {
						// nothing to share with
					}
				})
				.show();
	}

	private static String tail(File file, int max) {
		if (!file.isFile()) return "";
		try (RandomAccessFile in = new RandomAccessFile(file, "r")) {
			long length = in.length();
			long from = Math.max(0, length - max);
			byte[] bytes = new byte[(int) (length - from)];
			in.seek(from);
			in.readFully(bytes);
			String text = new String(bytes, StandardCharsets.UTF_8);
			if (from > 0) {
				int cut = text.indexOf('\n');
				text = "(earlier lines cut)\n" + (cut >= 0 ? text.substring(cut + 1) : text);
			}
			return text;
		} catch (Exception e) {
			return "Could not read the log: " + message(e);
		}
	}

	private void loadFonts() {
		bodyFont = font("fonts/Outfit-Variable.ttf", 400);
		boldFont = font("fonts/Outfit-Variable.ttf", 700);
		heavyFont = font("fonts/Outfit-Variable.ttf", 800);
		titleFont = font("fonts/WendyOne-Regular.ttf", -1);
	}

	/** The launcher's bundled fonts: Outfit (one variable file, every weight) and Wendy One for titles. */
	private Typeface font(String path, int weight) {
		try {
			Typeface.Builder b = new Typeface.Builder(getAssets(), path);
			if (weight > 0) b.setFontVariationSettings("'wght' " + weight);
			Typeface t = b.build();
			if (t != null) return t;
		} catch (Exception ignored) {
			// the system font then
		}
		return weight >= 700 ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT;
	}

	/** The launcher's panel: translucent over the art, 6 dp corners, a muted 1 dp border. */
	private LinearLayout card() {
		LinearLayout card = new LinearLayout(this);
		card.setOrientation(LinearLayout.VERTICAL);
		card.setPadding(dp(12), dp(12), dp(12), dp(12));
		GradientDrawable shape = round(PANEL, 6);
		shape.setStroke(dp(1), BORDER_MUTED);
		GradientDrawable pressed = round(SURFACE_ACCENT, 6);
		pressed.setStroke(dp(1), BORDER_ACCENT);
		android.graphics.drawable.StateListDrawable states = new android.graphics.drawable.StateListDrawable();
		states.addState(new int[] {android.R.attr.state_pressed}, pressed);
		states.addState(new int[] {}, shape);
		card.setBackground(states);
		LinearLayout.LayoutParams lp = matchWrap();
		lp.bottomMargin = dp(8);
		card.setLayoutParams(lp);
		return card;
	}

	private TextView tab(String label) {
		TextView t = text(label, 14, TEXT_MUTED, boldFont);
		t.setGravity(Gravity.CENTER);
		return t;
	}

	/** The launcher's TabButton: selected, a red border on a lit surface; else the plain panel. */
	private void styleTab(TextView t, boolean selected) {
		GradientDrawable shape = round(selected ? SURFACE_SELECTED : PANEL, 6);
		shape.setStroke(dp(1), selected ? BORDER_ACCENT : BORDER_MUTED);
		t.setBackground(new RippleDrawable(ColorStateList.valueOf(0x22FFFFFF), shape, null));
		t.setTextColor(selected ? TEXT : TEXT_MUTED);
		t.setTypeface(selected ? heavyFont : boldFont);
	}

	/** The launcher's CompactCheck: a square box, red with a check when on. */
	private TextView check(boolean on) {
		TextView t = text(on ? "✓" : "", 15, Color.rgb(0xff, 0xf7, 0xed), heavyFont);
		t.setGravity(Gravity.CENTER);
		GradientDrawable box = round(on ? ACCENT : Color.TRANSPARENT, 4);
		box.setStroke(dp(2), on ? ACCENT_WARM : BORDER_NEUTRAL);
		t.setBackground(box);
		t.setLayoutParams(new LinearLayout.LayoutParams(dp(26), dp(26)));
		// A larger target than the box.
		LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(dp(26), dp(26));
		lp.rightMargin = dp(8);
		t.setLayoutParams(lp);
		return t;
	}

	/** The launcher's StepperButton, for the load order. */
	private TextView stepper(String symbol, boolean active) {
		TextView t = text(symbol, 13, active ? TEXT : 0xff776b66, heavyFont);
		t.setGravity(Gravity.CENTER);
		GradientDrawable shape = round(active ? SURFACE_RAISED : 0xd917151a, 6);
		shape.setStroke(dp(1), active ? BORDER_ACCENT_MUTED : Color.rgb(0x3f, 0x30, 0x2d));
		t.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33F07A37), shape, null));
		t.setEnabled(active);
		t.setLayoutParams(new LinearLayout.LayoutParams(dp(34), dp(34)));
		return t;
	}

	/** The launcher's ModTag: small, outlined, 4 dp corners. */
	private TextView tag(String label, int colour) {
		TextView t = text(label, 11, colour == BORDER_NEUTRAL ? TEXT_DIM : colour, boldFont);
		t.setGravity(Gravity.CENTER);
		t.setPadding(dp(7), dp(2), dp(7), dp(2));
		GradientDrawable shape = round(Color.TRANSPARENT, 4);
		shape.setStroke(dp(1), colour);
		t.setBackground(shape);
		return t;
	}

	/** Primary: the launcher's red button. Secondary: a raised surface with a dark red border. */
	private TextView button(String label, boolean primary) {
		TextView t = text(label, 13, primary ? Color.rgb(0xff, 0xf7, 0xed) : TEXT, primary ? boldFont : font600());
		t.setGravity(Gravity.CENTER);
		t.setPadding(dp(14), 0, dp(14), 0);
		t.setMinWidth(dp(64));
		t.setHeight(dp(34));
		GradientDrawable shape = round(primary ? ACCENT : SURFACE_RAISED, 6);
		if (!primary) shape.setStroke(dp(1), BORDER_ACCENT_MUTED);
		t.setBackground(new RippleDrawable(ColorStateList.valueOf(0x40F07A37), shape, null));
		t.setClickable(true);
		t.setFocusable(true);
		return t;
	}

	private Typeface semibold;

	private Typeface font600() {
		if (semibold == null) semibold = font("fonts/Outfit-Variable.ttf", 600);
		return semibold;
	}

	/** The launcher's LinkButton: secondary-coloured bold text. */
	private TextView link(String label) {
		TextView t = text(label, 13, TEXT_SECONDARY, boldFont);
		t.setPadding(dp(10), dp(8), dp(10), dp(8));
		t.setBackground(new RippleDrawable(ColorStateList.valueOf(0x22F07A37), null, round(Color.WHITE, 6)));
		return t;
	}

	private TextView note(String message, int colour) {
		TextView t = text(message, 13, colour, bodyFont);
		t.setGravity(Gravity.CENTER);
		t.setPadding(dp(16), dp(32), dp(16), dp(32));
		return t;
	}

	private TextView small(String message, int colour) {
		TextView t = text(message, 12, colour, bodyFont);
		t.setPadding(0, dp(6), 0, 0);
		return t;
	}

	private TextView label(String message, int sp, int colour, boolean bold) {
		return text(message, sp, colour, bold ? boldFont : bodyFont);
	}

	private TextView text(String message, int sp, int colour, Typeface face) {
		TextView t = new TextView(this);
		t.setText(message);
		t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
		t.setTextColor(colour);
		t.setIncludeFontPadding(false);
		if (face != null) t.setTypeface(face);
		return t;
	}

	private LinearLayout.LayoutParams shrink() {
		return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
	}

	private GradientDrawable round(int colour, int radiusDp) {
		GradientDrawable shape = new GradientDrawable();
		shape.setColor(colour);
		shape.setCornerRadius(dp(radiusDp));
		return shape;
	}

	private void styleField(EditText f, String hint) {
		f.setHint(hint);
		f.setSingleLine(true);
		f.setTextColor(TEXT);
		f.setHintTextColor(TEXT_DIM);
		f.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
		f.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
		f.setPadding(dp(12), dp(10), dp(12), dp(10));
		GradientDrawable field = round(0xd917151a, 6);
		field.setStroke(dp(1), BORDER_MUTED);
		f.setBackground(field);
		if (bodyFont != null) f.setTypeface(bodyFont);
	}

	private LinearLayout.LayoutParams weight(float w) {
		LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, w);
		lp.rightMargin = dp(6);
		return lp;
	}

	private LinearLayout.LayoutParams gap() {
		LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
		lp.rightMargin = dp(8);
		return lp;
	}

	private static LinearLayout.LayoutParams matchWrap() {
		return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
	}

	private static String message(Exception e) {
		String m = e.getMessage();
		return m == null || m.isEmpty() ? e.getClass().getSimpleName() : m;
	}

	private int dp(int v) {
		return Math.round(v * getResources().getDisplayMetrics().density);
	}
}
