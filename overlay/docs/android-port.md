# Android port

A native Android build of DRH: one APK, ARM64, no PC and no Windows emulation. The game's
servers stay untouched; the phone logs in to Steam itself and sends the server the same
login request the PC game sends.

Base: tag V20. Work lives in `project-android.xml`, `src-android/`, `android/` and a small
`#if android` patch to `src-steam/com/amanitadesign/steam/FRESteamWorks.hx`.

## Status

Proof of concept, 2026-12-14:

- **Builds.** `bin/android/bin/app/build/outputs/apk/debug/DungeonRampageHaxe-debug.apk`
  (177 MB, arm64-v8a, minSdk 26): `libApplicationMain.so` (49 MB, the whole game in native
  ARM64 code), `liblime.so`, `SteamBridge` and 2,509 assets, but no `.atf` textures.
- **Reaches the title/loading screen** in the Android emulator: Android 36 x86_64 image, running the
  arm64 APK through the image's ARM translation, 2400x1080. The config and game data load, the logo,
  side art and loading bar show, letterboxed correctly. The game then stops at its own message,
  "Could not log in through Steam: the Steamworks API did not start", as expected with the stub bridge.
  Not tried on a real phone yet.
- Fixed while testing: the game asks for `./DbConfiguration/...` and `./Resources/...`, but APK asset
  names have no `./`. `TestResourceLocator.url` drops it on Android, and Lime's `NativeHTTPRequest`
  normalizes relative paths on Android (a change in the Lime submodule).
- Seen: the SWF font "Fat Rhino PB" is missing (exported fonts are not in the APK), so text uses a
  device font.
- Debug-signed only: a release build needs a keystore (`<certificate>` in `project-android.xml`).
- Phase 3-6 (2026-12-14, built but not run on a device yet):
  - **Textures**: the ATFs ship in the APK (DXT5 deflates to 3-18%). On GPUs without S3TC,
    OpenFL's `Texture` decodes each DXT level to RGBA8 (`openfl/display3D/_internal/DXTDecoder.hx`).
    That costs 4x the VRAM of DXT5; offline ASTC/ETC2 is the later optimisation.
  - **SWF bundles and fonts**: `SwfAsset` reads `lib/*.zip` and `Resources/ffdec_fonts` through the
    file system. On Android `org.drh.steam.ApkFiles` copies both (about 90 MB) from the APK to
    internal storage once per installed build, and `android.ApkFiles.root()` stands in for the
    program folder. The fonts come from FFDec's export (`bin/obj/ffdec_fonts`, CI artifact
    `ffdec-fonts`), packaged via `<assets path="bin/obj/ffdec_fonts" rename="Resources/ffdec_fonts">`.
  - **Touch controls**: `src-android/android/TouchControls.hx`, a stick (bottom left) and buttons
    1/2/3 (weapons), B (Dungeon Buster), P1/P2 (consumables) on the right. They feed
    `SteamInputManager`'s actions like a controller and show while `InputController` is active.
    Other taps stay mouse clicks (tap-to-move, tap-to-attack, menus); touches on the controls
    do not reach the game's stage mouse listeners.
  - **Lifecycle**: touch state is released on `DEACTIVATE`; Starling's lost-context restore is
    already in place; Steam reconnects after a disconnect.
- Offline review (2026-12-14):
  - `DXTDecoder` checked on a real ATF (512x512 DXT5 with 10 mips): colours and alpha are right.
    It took 94 ms in the Haxe interpreter; native code is much faster, but a 4096x4096 texture
    is 64 times the work and becomes 64 MB of RGBA, so large textures will cause load hitches.
  - Fixed: a press that started on the world and ended over a touch button left the hero walking
    (the button swallowed MOUSE_UP). Only MOUSE_DOWN and CLICK are swallowed now.
  - Fixed: the touch controls hid open menus; they hide while a menu is open or hero input is
    suspended.
  - ETC1 is not registered on Android: the ATFs have no ETC1 data, and the registration only
    added a separate-alpha branch to every DXT5 sampler in the shaders.
  - Known gaps: a second finger cannot tap-to-attack (SDL turns only the first finger into a
    mouse); cancelling the Steam login ends at the game's "Could not log in" screen until the app
    restarts; with no network at start the saved-token login retries every 5 s; the APK is
    debug-signed only.
- **The Android emulator is not used on this PC**: its driver (aehd.sys) crashed Windows
  (bugcheck 0x3B). Next test: a real phone over adb.

Steam login (phase 2), 2026-12-14:

- **Works, and the game server accepts it.** `android/steamlogin` (JavaSteam 1.8.0) opens a login
  screen over the game, which waits on "WAITING FOR STEAM...". The user logged in by scanning the
  QR code with the Steam Mobile app. The phone made a WebApi ticket (type 5, empty identity, trimmed
  to its real length), and the game server answered `Initial login successful! [200]` with the right
  SteamID and persona name. The ticket was cancelled after use, as on PC. On the next start, the saved
  refresh token logged on in about 4 s with no login screen.
- Login options: password + Steam Guard code, or a QR code for the Steam Mobile app. The QR screen also
  has "Open in the Steam app on this phone": the `s.team/q/...` link opens the Steam app's Approve
  screen on the same device. A plain browser login (Steam OpenID) cannot work: it proves the SteamID but
  gives no client session, and the login ticket needs one.
- The refresh token, account name and Steam Guard data are stored encrypted with an Android Keystore
  key (`TokenStore`). The password is never stored.
- **Game socket: fixed.** hxcpp resolved names with `gethostbyname_r`, which fails on Android, so every
  transport reported "Invalid host". `submodules/libhxcpp/src/hx/libs/std/Socket.cpp` now uses
  `getaddrinfo` under `__ANDROID__` (desktop unchanged). The game then logged
  `DcSocket connected [tlsSocket ws.blue.prod.dr.g17s.net:443]`.
- **Next blocker: runtime `.swf` files.** The game loads UI and icon SWFs (`Resources/Art2D/UI/db_UI_town.swf`,
  `db_icons_items.swf`, ...) with `Loader` at runtime; the APK excludes `*.swf`, so they fail with IOError.
  They must ship in the APK (or be served from storage).
- `SteamInputManager.initSteamInput` returns early on Android (it logged a failure every frame).
- Lime's app template is overridden (`android/templates/android/template/app/build.gradle`) only to
  exclude an OSGi manifest that BouncyCastle and OkHttp both ship.

## How the game uses Steam

Everything goes through `FRESteamWorks` (`src-steam/`); the game never calls SteamWrap
directly. At login (`src/account/SteamAccountInfo.hx`):

1. `init()`, then `getUserID()` (SteamID64), `getAppID()` (3053950), `getPersonaName()`.
2. `getAuthTicketForWebApi("")`: a WebApi ticket with an **empty identity**. SteamWrap hex-encodes
   the ticket's real length (`m_cubTicket`), lowercase.
3. `STEAM_RESPONSE` event, `req_type` 33, result 1 = OK, then `getAuthTicketForWebApiResultHexString()`.
4. `PUT {steamAPIRoot}login/{steamId}` with JSON
   `{steamUserId, steamUserPersonaName, steamWebApiAuthTicket, requestingSteamAppId}`.
   The server checks the ticket with Steam and answers `playerId` and `playerToken`.
5. `cancelAuthTicket(handle)` after success or failure. After this the game no longer needs Steam.

Other calls the game makes (about 40): Steam Input, overlay, achievements and stats, Steam Deck
and Big Picture checks. On Android they all take FRESteamWorks' existing stub branch
(`false`, `0`, `""`), which the game already handles for a desktop without Steam.

## Build blockers (Lime/OpenFL Android target)

| Area | Blocker | Fix in this port |
| --- | --- | --- |
| SteamWrap | Native Steamworks SDK, no Android build | Not linked on Android. `FRESteamWorks` gets `#elseif android` branches that call `AndroidSteam` (JNI to `org.drh.steam.SteamBridge`). |
| cppia mod host (hxscript) | Mod code is compiled to cppia at run time; the host reads mods from the desktop install folder | Done: `project-android.xml` has the host flags of `project.xml` (no SteamWrap bridge) and `src-modding`; the mods folder is the app's `files/mods`, filled by the in-app launcher ([Mods](#mods)). libhxcpp's cppia JIT covers arm64 (only ARMv5 is refused). |
| Webview | Lime's StageWebView | Already off (`no-webview`). The overlay web pages (`activateGameOverlayToWebPage`) are stubbed; could open the system browser later. |
| Native extensions | `extensions/FRESteamWorks.ane` (AIR only), native-desktop, native-ipc | Not used by the cpp Android build. |
| Textures | All 900 `.atf` files (3.1 GB) hold only DXT5 blocks; most Android GPUs (Mali, PowerVR, recent Adreno) have no S3TC. The OpenFL fork maps DXT/ETC1/PVRTC but not ETC2 or ASTC | Build-time transcode, see Textures. Left out of the proof of concept. |
| APK size | `Resources` is 3.3 GB, 3.1 GB of it the `.atf` files | ASTC brings the textures to roughly 0.8-1.4 GB; see Textures. |
| Desktop file paths | `SwfAsset` finds exported SWF fonts and preprocessed SWF bundles next to `Sys.programPath()`; on Android that is not a readable folder | Both fall back (device fonts; SWF libraries load from the APK). To fix: load the fonts through Lime `Assets`, or copy them to the app's files folder on first run. |
| FFDec font export | Pre/post-build step needs JPEXS FFDec (Java) | Not run by `project-android.xml`; fonts as above. |
| Launcher arguments, env vars | `Sys.args()` / `DRH_*` env tuning, window placement (`LaunchWindowOptions`) | Defaults apply; harmless. |
| Lime native library | The fork ships no Android `lime.so` | `haxelib run lime rebuild android -arm64 -release` (NDK 27). |

Lime itself reads files from the APK for relative paths (`Bytes.fromFile` through SDL), so the
game's `URLLoader("Resources/...")` loads work unchanged.

## Steam on the phone

### Route: JavaSteam

[JavaSteam](https://github.com/Longi94/JavaSteam) (Java/Kotlin port of SteamKit2, 1.8.0) is a Steam
client: it connects to Steam's CM servers as a user, not through the Steamworks SDK. It has:

- `SteamAuthentication` / `CredentialsAuthSession`: username + password, then Steam Guard
  (email code, authenticator code, or confirming on the Steam mobile app). Gives a **refresh token**
  that logs in again later without the password.
- `SteamAuthTicket.getAuthTicketForWebApi(appid, identity)`: builds the same ticket type the Steamworks
  SDK's `GetAuthTicketForWebApi` makes (session-ticket type 5), from a game-connect token Steam gives at
  logon plus the app ownership ticket for the app, and registers it with Steam (`ClientAuthList`).
  With an empty identity it sends no `server_secret`, as the PC game's `getAuthTicketForWebApi("")` does.
- The 2nd-call timeout from SteamKit issue #1567 is handled in JavaSteam 1.8.0: the ticket is returned
  even when Steam does not acknowledge a repeated auth list.

### Ticket format

The server receives exactly what it gets from a PC: lowercase hex of `gc token len | gc token |
session header (type 5) | app ticket len | app ownership ticket`. One difference to remove:
JavaSteam pads a WebApi ticket to 2560 bytes with random bytes (the SDK's buffer size); the SDK
reports the real length and SteamWrap hex-encodes only that. The bridge must hex-encode only
`authTicket.size + 4 + appTicket.size` bytes.

So the question "does the server accept a SteamKit-style `GetAuthSessionTicket` ticket where it
expects a WebApi ticket" goes away: use JavaSteam's WebApi ticket, not its session ticket. What stays
unproven until a real test is whether Steam's `ISteamUserAuth/AuthenticateUserTicket` (which the
server calls) accepts a ticket registered by a non-SDK client. SteamKit/JavaSteam users report it
working for game-server `BeginAuthSession`; the WebApi path has not been tried here. **Test needs the
user's OK** (it logs in to Steam and sends a ticket to the game server):

1. Phone: log in with JavaSteam, get the ticket for 3053950 with identity "".
2. Send the PC game's exact login request with it. Expected: 200 with `playerId` and `playerToken`.
3. Cancel the ticket (`TicketInfo.close()`).

### Design

```
Android app
 ├─ LoginActivity (Kotlin, steamlogin module)        username, password, Steam Guard
 │    └─ SteamSession (JavaSteam)                    CM connection, logon, refresh token
 │         · refresh token kept encrypted with Android Keystore (EncryptedSharedPreferences)
 │         · stays connected while the game runs: Steam checks the ticket against a live session
 ├─ GameActivity (Lime/SDL)                           the game, started after logon
 │    └─ FRESteamWorks (#elseif android)
 │         └─ AndroidSteam.hx ──JNI──> SteamBridge.java
 │                                      isLoggedIn, getSteamId, getPersonaName,
 │                                      requestWebApiTicket(3053950, ""), pollTicket, cancelTicket
```

- `requestWebApiTicket` starts the JavaSteam future and returns a handle at once; `pollTicket`
  (from `runCallbacks`, every 100 ms) returns `handle|EResult|hex` when done. `AndroidSteam.poll`
  turns that into the `STEAM_RESPONSE` / 33 event the game already waits for. Nothing in
  `SteamAccountInfo` changes.
- JavaSteam is added as an Android library module (`<dependency name="steamlogin" path="android/steamlogin" />`)
  whose `build.gradle` declares `implementation 'in.dragonbra:javasteam:1.8.0'` (+ its protobuf/Kotlin
  coroutines dependencies); Lime's app template only takes library projects.
- Persona name and SteamID64 come from the logon (`LoggedOnCallback.clientSteamID`,
  `PersonaStateCallback` / `AccountInfoCallback`).
- Stubbed: achievements, stats, friends, overlay, Steam Input, cloud, leaderboards.
- Risks: Valve terms (a third-party client logging in as the user; accepted by the user), Steam
  rate limits on repeated logons (use the refresh token, not the password), a CM disconnect while
  waiting for the ticket (reconnect with the refresh token, retry once).

## Textures

All `.atf` files are ATF v3, format 5 (raw compressed with alpha), DXT5 block only. Options:

| Target | Size (all 900) | GPU support | Notes |
| --- | --- | --- | --- |
| ASTC 6x6 | ~1.4 GB | GLES 3.2 / `KHR_texture_compression_astc_ldr`, nearly all phones since ~2016 | Recommended default |
| ASTC 8x8 | ~0.8 GB | same | Low/potato preset; softer edges |
| ETC2 RGBA8 | 3.1 GB | GLES 3.0 core, every device | Fallback; same size as today |
| Decode DXT5 to RGBA on the CPU at load | APK 3.1 GB, VRAM x4 | all | Only as an emergency fallback |

Plan: a build tool decodes each DXT5 mip chain and encodes ASTC (astcenc) into a small container
(ATF has no ASTC slot), plus an OpenFL change: `TextureBase` maps ASTC (and ETC2 via ATF's ETC2 slot)
and `ATFReader`/`SafeAtfTextureFactory` pick the container. The largest textures are 4096x4096
(16 MB each as DXT5, 4 MB as ASTC 8x8): VRAM drops too.

APK: Android installs APKs well past 2 GB when sideloaded, but large assets should be stored
uncompressed in the APK (`noCompress 'astc'`) so they are read in place. A Play Store release would
need Play Asset Delivery; a single sideloaded APK does not.

## Touch controls and scaling

The game already letterboxes: `Facade.updateScaling` scales the 1920x1080 view to fit the stage and
centres it, and the Starling viewport follows. On a 20:9 phone that leaves side bars, where the touch
controls can sit without covering the game.

Input hooks that exist:

- `GamepadController` (used by `InputController`) reads named actions from `SteamInputManager`:
  `game_movement` (analog), `hold_in_place`, attack slots, `use_consumable_one/two`, `toggle_menu`,
  `open_options_menu`, `toggle_chat_log`, `open_chat_keyboard`. The game already has gamepad menu
  navigation (`MenuNavigationController`).
- On Android, a `TouchInputManager` with the same action API feeds those actions from on-screen
  controls (and from a physical controller through `lime.ui.Gamepad`). Combat, menus and navigation
  then work through the existing gamepad path with no change to game logic.

Layout (landscape):

- Left: floating virtual stick (`game_movement`), appears where the thumb lands.
- Right: 3 weapon/attack buttons, Dungeon Buster, 2 consumables, hold-in-place; drag on an attack
  button to aim (sets `inputHeading`), tap to attack in the facing direction.
- Top: menu, options, chat. Chat opens the Android keyboard (`stage.window.textInputEnabled`).
- Menus: taps are already mouse clicks in OpenFL (touch → mouse emulation), so town and UI work
  without the gamepad path. Hover-only tooltips (`rollOver`/`mouseOver`, 22 listeners) need
  tap-and-hold.
- UI scale: at 1080p-equivalent scaling, the game's small text is about 60% of its desktop size on a
  6.5" phone; add a UI-scale option for HUD elements and buttons at least 48 dp.

## Performance risks

- CPU: hxcpp code is native ARM64 (no emulation), but the game is single-threaded and tuned for
  desktop CPUs; `RenderWorkers` threads help. `HXCPP_CHECK_POINTER` costs ~7-8% and could go.
- GC: hxcpp's generational GC on a 4-8 GB phone; the desktop game is known to grow memory over a
  session. Android kills background apps aggressively; pausing on `deactivate` matters.
- GPU: fill rate for filters (blur/glow, `cacheAsBitmap` text) on mobile GPUs; texture VRAM (see Textures).
- Thermal throttling: cap at 60 FPS (or 30 on low), use `swf_hardware_bitmap_idle_time`.
- Load time: decoding SWF libraries from the APK on first use.
- Network: the game's WebSocket to the original servers over mobile data; reconnect on network change.

## Step-by-step plan

1. **Title screen (this proof of concept)**: `project-android.xml`, Host stub, Steam stub bridge,
   assets without `.atf`. Reaches the loading/title screen, then stops at "could not log in through
   Steam".
2. **Steam login**: done (see Status). Game socket fixed. Next: ship runtime `.swf` files.
3. **Textures**: done with a runtime DXT decode. Later: offline ASTC/ETC2 to cut VRAM.
4. **Fonts and file paths**: done (`ApkFiles`).
5. **Touch controls**: done (`TouchControls`). Later: tap-and-hold tooltips, UI scale.
6. **Lifecycle and performance**: basic pause handling done; profiling needs a real phone.
7. **Mods**: done, see [Mods](#mods).

## Mods

The phone runs mods like DRH-Launcher's install does (docs/modding.md), with the same host
(`src-modding`) and the same mods index.

- Start: the game's constructor calls `android.ModLauncher.awaitPlay()` before `Host.boot`. Java
  (`org.drh.steam.ModLauncher`) signs in to Steam first (saved token, or LoginActivity), then shows
  `LauncherActivity`, the mods screen. The game thread polls with `Sys.sleep` until Play.
- Mods screen: Installed (enable switch, load order, update, remove, last-run outcome and mode)
  and Browse (`https://tutez64.github.io/DRH-Mods-Index/index.json`, sorted by downloads, search,
  install with dependencies, `api` included). A GitHub repository link installs the zip of its
  latest release, unreviewed, as the desktop launcher's sideload. Zips are checked against the
  index's `size` and `sha256` and extracted with the desktop launcher's path rules.
- Folder: `<app files>/mods` (`enabled.json`, `last-run.json`, `data/<id>`, `<id>/`), kept through
  APK updates. Play deletes `last-run.json` and passes `--mods-dir` to `Host.boot`; no enabled mod
  passes nothing (vanilla).
- `drh_tag` is 20, the release the port is made from; mods whose `drh` leaves it out get a warning,
  as on the desktop.
- Bridges: `hxscript_bridge_packages` is narrowed to `openfl.display/text/events/geom/filters`
  (no indexed mod extends a `lime`, `swf` or other `openfl` class); about 55 MB less code.
- Mod log: mod lines (`ctx.log`, the host's own notes) go to `<app files>/logs/mods.log` as well as
  logcat (`android.ModLog`). Buffered: written every 10 s, at once for a warning, on going to the
  background and on Reload; 2 MB cap per run; the previous run is `mods.previous.log`. The mods
  screen's Log button shows and shares it. Mods are not changed.
- Game Booster: the APK has its FPS parts built in (`android.boost`). When the `game_booster` mod
  runs (`Host.isRunning`), the built-in copies of the parts the mod also has (FPS Booster, lighter
  scenery, pickup pop and removed-children fixes) stay off, so the mod's own switches work; the
  Android-only parts (high refresh rate, performance hints, collection during loading, perf line)
  stay.
- Background: the game keeps running at 10 FPS without drawing (`BackgroundLoop`,
  `SDL_ANDROID_BLOCK_ON_PAUSE=0`); a foreground service (`org.drh.steam.Background`) keeps it
  connected for 15 minutes. Reload on the connection-lost popup restarts the process through
  `RestartActivity` and skips the mods screen (`.reload` marker).

## Building

One command, light settings (2 hxcpp threads, 1 Gradle worker), from Git Bash:

```bash
sh ../DRH-Android-build/build-apk.sh
```

It regenerates the SWF library list, refreshes the font export (needs FFDec only for changed
SWFs), compiles and packages. The rest of this section is what it does.

The Android build uses its own haxelib repository and Lime config, so it does not touch the
desktop build's `haxelib dev` links or `~/.lime/config.xml`. Environment (Git Bash):
`DRH-Android-build/env.sh` next to this checkout sets `HAXELIB_PATH`, `LIME_CONFIG`,
`ANDROID_SDK`, `ANDROID_NDK_ROOT` (NDK 27.1), `ANDROID_SETUP`, `JAVA_HOME` (JDK 21).

```bash
source ../DRH-Android-build/env.sh
haxelib run lime rebuild android -arm64 -release     # once: Lime's native library
haxe edits/swf_libraries/generate.hxml
haxelib run openfl build project-android.xml android -release
```

On Windows, Lime's Gradle call fails ("'gradlew' is not recognized"). Package from Git Bash
instead; one worker keeps the load low:

```bash
cd bin/android/bin
sh ./gradlew assembleDebug --no-daemon --max-workers=1 -Dorg.gradle.jvmargs=-Xmx1g
```

For a lighter C++ compile, set `HXCPP_COMPILE_THREADS` to 2. The full-load build (10 threads)
was running when this PC crashed (Kernel-Power 41).

The APK is written to `bin/android/bin/app/build/outputs/apk/debug/`.

## Status update (2026-12-14)

- Dungeons render: OpenFL `File`/`FileStream` map `/android_asset` to the APK's assets (`AndroidAssets.hx`, JNI to `org.drh.steam.ApkFiles`), so Starling bundles load.
- Emulator: WHPX acceleration only (AEHD crashed the PC and is disabled).
- Controls (`src-android/android/`):
  - `TouchControls`: ringed stick bottom left; right cluster with main weapon (J) in the corner, K and L on an arc, Buster with charge ring and %, two potions with counts. Weapon and potion buttons show the item icon in a circle and a cooldown sweep. The HUD's PC weapon/potion/Buster nodes are hidden on Android.
  - `GamepadInput`: controllers through Lime/SDL. Left stick or d-pad moves; A/X/Y weapons 1-3; B or RT Buster; LB/RB potions; LT hold in place; Start menu; Back options.
  - Keyboard: the game's own bindings work natively (WASD/arrows, J K L / Z X C, B, 1, 2, Shift, Space).
  - All sources work at once: each action is held while any touch or pad button holds it. Holding an attack repeats it on touch and pad, as holding the key does.
  - `FpsCounter`: the status row in the bottom-right corner: build label and controller icon (tap: reconnect / choose a controller). FPS is shown by the FPS Booster mod.

## Rendering (2026-12-15)

The display list was the frame's main cost: 150-230 separate GL draws, each about a dozen GL calls.

- `openfl/display/_internal/Context3DBatch.hx`: bitmaps and Cairo-rasterised shapes are queued as
  quads (pre-transformed on the CPU, up to 8 textures, per-quad alpha and colour transform) and drawn
  in one call. Any Context3D state change flushes first (`beforeState` hooks in `Context3D`), so draw
  order is kept. Flush reasons are counted (`RenderStats`) and shown in the perf log.
- `SharedRaster.hx`: copies made with `Graphics.copyFrom` share one rasterised bitmap. Only on the
  GL path (`glPath`); the software path (HUD bakes) keeps its own Cairo surface.
- `CairoGraphics.render`: `Graphics.__transformDirty` was never cleared on native targets, so every
  shape ever drawn was re-checked each frame; it is now cleared after each render. Town display-list
  time went from 9-10 ms to under 4 ms per frame.
- The perf log (`boost: perf`) splits each frame (update, Starling, display list, GL draws, batch
  flush reasons, raster, upload) and lists the costliest rasterisations and uploads.
- Dev flags without a rebuild: `dev.json` in the app's files (`batch`, `gpuShapes`, `shared`).

## Fast test loop

- `EMU=1 DEV=1 build-apk.sh`: an x86_64 build for the emulator (runs natively, no ARM translation),
  with native libraries extracted on install.
- `[EMU=1] sh Quick.sh`: compiles the game library only and swaps it into the installed app (root
  adb); no Gradle, no reinstall. `HXCPP_COMPILE_CACHE` reuses objects between builds.
- `EXTRA="-Dinput_debug"`: input event log (tag DRHInput).
- Lime x86_64: zlib-ng's AVX2 chunk copy used aligned loads that faulted on the emulator; Android
  builds use a copy with unaligned loads (`custom/zlib-ng/chunkset_avx2_unaligned.c`).
- The emulator window's keyboard sends every key as an instant down/up pair (held keys look like
  taps) and the emulator has no gamepad passthrough. `Start-Emulator.ps1` starts the PC bridge
  (`emu-pad`: a uinput controller and keyboard fed from the PC): start the emulator with it, or
  restart the bridge after a manual restart.
- Default frame rate: the screen's top refresh rate (the current mode still reports 60 Hz at start).
