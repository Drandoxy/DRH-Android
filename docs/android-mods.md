# Making a mod that also works on Android

DRH Android runs the same mods as DRH on PC: the same `mod.json`, the same `api`, the same zip from the
DRH Mods Index. One version of a mod works on both, and nothing about publishing changes. This page lists
what is different on a phone, and exactly what to do so a mod works well there too.

Start with Tutez's [Making a mod](https://github.com/Tutez64/Dungeon-Rampage-Haxe/blob/master/docs/making-a-mod.md)
and the [modding document](https://github.com/Tutez64/Dungeon-Rampage-Haxe/blob/master/docs/modding.md). Everything
there applies on Android. This page only adds what is specific to Android.

## 1. Know when the mod runs on Android

Mods see the game's own defines, so a normal define works, compiled or interpreted:

```haxe
#if android
// bigger buttons, fewer updates per second, ...
#else
// the PC behaviour, unchanged
#end
```

The zip carries both paths as source; each device keeps only its own when it loads the mod.

A runtime check works too, if you prefer one:

```haxe
static final ANDROID = Sys.systemName() == "Android"; // "Windows", "Linux" or "Mac" on PC
```

This one needs DRH Android v21.010 or later (before that it answered `"Linux"`). Read it once into a
`static final`, not on every frame.

## 2. The screen: never assume 1920 x 1080

Phones and tablets have many shapes: 20:9 and 21:9 phones are wider than 16:9, and 16:10 or 4:3 tablets are
taller. On Android the mod overlay (`context.overlay`) always covers the **whole screen**:

- Its top-left corner is the screen's top-left corner.
- `context.viewWidth` and `context.viewHeight` are the screen's size in overlay units. For example, a 21:9
  phone gives about 2520 x 1080 and a 16:10 tablet about 1920 x 1200.

What to do:

1. Lay out panels from `context.viewWidth` / `context.viewHeight`, never from fixed `1920` / `1080`.
2. When the player moves a panel, keep it inside `0 … viewWidth - panelWidth` and `0 … viewHeight - panelHeight`.
3. Check the size again when the stage sends `Event.RESIZE`. The size can change, for example when a phone
   rotates, or between town and a dungeon.
4. To place something next to the game's own UI, convert positions with `localToGlobal` and then
   `context.overlay.globalToLocal`. Don't copy the game's coordinates as they are.

## 3. Input: a finger, not a mouse

Taps arrive as normal mouse events (`MOUSE_DOWN`, `MOUSE_UP`, `CLICK`), so most buttons work as they are.
These are what's missing on a touch screen:

| PC input | On a phone | What to do |
| --- | --- | --- |
| Hover (`MOUSE_OVER`, `ROLL_OVER`) | Only happens at the moment of a tap | Never hide an action or important information behind hover alone. Tooltips are fine as extras. |
| Right click (`RIGHT_CLICK`) | Does not exist | Give every right-click action a visible button too, such as a "…" menu. |
| Mouse wheel (`MOUSE_WHEEL`) | Does not exist | Lists scroll by swiping: from v21.010 a vertical swipe on your object that listens for `MOUSE_WHEEL` sends it wheel steps (`delta` +1 / -1 per row, finger up = negative), and the tap that ends the swipe is not delivered as a `CLICK`. Keep a draggable scroll bar as well. |
| Keyboard shortcuts (`context.keys`) | Reachable through the on-screen keyboard icon (top-right corner) | Fine to keep, but anything a player needs should also be a setting in the MODS tab or a button. |
| Small click targets | Fingers are about 40–50 overlay units wide | Make buttons at least 44 x 44 units, with a gap between them. |

## 4. Performance: a phone is not a PC

The game targets 60 to 120 FPS on phones, and the CPU and GPU are much weaker than on a PC. Everything in
Tutez's [Performance](https://github.com/Tutez64/Dungeon-Rampage-Haxe/blob/master/docs/making-a-mod.md#performance)
section matters even more here, plus:

1. **No work on every frame that can be done less often.** Update text, positions and lists when the value
   changes, or a few times a second, not on each `ENTER_FRAME`.
2. **Avoid filters on things that change.** `GlowFilter`, `DropShadowFilter` and `BlurFilter` are redrawn
   whenever the object changes, and that is slow on phones. On Android, use a plain outline or a
   semi-transparent shape behind instead, or set `cacheAsBitmap = true` on parts that don't change.
3. **Keep pictures small.** Every `BitmapData` takes memory on the phone's GPU. Don't create one per frame,
   and call `dispose()` on ones you no longer need.
4. **Stop when hidden.** When the mod's panel is closed or the player is in a screen the mod doesn't use,
   remove its `ENTER_FRAME` listeners and timers.

## 5. Files and system calls

- Read your own files from the mod's `Resources/` and write only to `context.data`. Never use absolute paths,
  `C:\…`, `%APPDATA%` or the user's home folder.
- File names are **case-sensitive** on Android: `Icon.png` and `icon.png` are different files. Use exactly the
  name the file has.
- `sys.io.Process`, `Sys.command` and opening other programs don't work on a phone. Skip them when `ANDROID` is
  true.
- To open a web page, use `openfl.Lib.navigateToURL(new openfl.net.URLRequest(url))`. It works on both.

## 6. `extends` mods

A mod that reaches the game's own classes through `context.core` runs against the same DRH code on Android,
with a few additions for phones (touch controls, screen-shape handling). Method and field names of the game
are kept the same, so a mod that finds them by name keeps working. As on PC, list the DRH tags you tested in
`drh`. DRH Android's version number starts with the DRH version it is built on: v21.xxx is DRH V21.

## 7. Test on a phone

1. Install the latest DRH Android APK from [Releases](https://github.com/Drandoxy/DRH-Android/releases/latest).
2. Build your release zip as usual (see Tutez's [Publish](https://github.com/Tutez64/Dungeon-Rampage-Haxe/blob/master/docs/making-a-mod.md#publish) steps),
   copy it to the phone, and in the mods screen tap **Install from a zip**. A published mod can also be
   installed with **Install from GitHub**.
3. Tap **Play**, use the mod, then go back to the mods screen and tap **Log**. Your `context.log` lines show
   there as `mod <id>: …`, with the mod's load result (`compiled`, `interpreted` or `failed`).
4. Check, at least:
   - every button can be tapped, and every list scrolls by swiping;
   - panels can be moved to every edge of the screen and stay inside it;
   - the FPS counter (top-right) doesn't drop when the mod is on, compared with when it's off.

## 8. Publish

Nothing changes: one release, one index entry, for PC and Android. In your README, you may say the mod works on
Android once you've tested it there.

## Checklist

- [ ] `#if android` (or `Sys.systemName() == "Android"` in a `static final`) used where the phone needs something else
- [ ] Layout from `context.viewWidth` / `viewHeight`, never from 1920 x 1080; panels kept on screen; `RESIZE` handled
- [ ] No hover-only or right-click-only actions; buttons at least 44 x 44 units
- [ ] Lists listen for `MOUSE_WHEEL` (swipe works) and have a draggable scroll bar
- [ ] Shortcuts also have a MODS setting or button
- [ ] Nothing heavy on every frame; no filters on changing things on Android; bitmaps disposed
- [ ] Files only in `Resources/` and `context.data`, names with the exact case; no processes
- [ ] Tested on a phone from the release zip; the log shows the mod loaded

Questions: the [#android channel](https://discord.com/channels/1489636843770220618/1584019065624731840) on the DRH
Discord server ([join here](https://discord.gg/VvWbNspZrQ) first if you are not on it).
