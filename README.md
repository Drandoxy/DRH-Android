# DRH Android

An Android port of **[Dungeon Rampage Haxe (DRH)](https://github.com/Tutez64/Dungeon-Rampage-Haxe)** by Tutez,
the native port of Dungeon Rampage for Windows, Linux and macOS.

All of the game code, the modding system and the libraries (OpenFL, Lime, hxcpp and the rest) come from the DRH
project. This repository only adds what Android needs on top of it: the Android build, Steam login on the
phone, touch controls, the mods screen, and phone performance work. It is kept as patches over a pinned DRH
version, so it can be brought forward when DRH updates.

## Install

1. Download `DungeonRampageHaxe.apk` from the latest [release](../../releases/latest) on your phone.
2. Open it and allow installing from this source when Android asks.
3. Start **Dungeon Rampage** and log in with your Steam account.

Versions follow DRH: **v21.000** is the first release on DRH V21, v21.001 the next improvement on it, and the
next DRH version starts again at v22.000.

You need to own [Dungeon Rampage](https://store.steampowered.com/app/3053950/Dungeon_Rampage/) on Steam:
the game connects to the official servers with your Steam login, as DRH does on PC. Requires Android 8.0 or
newer on a 64-bit (arm64) phone.

## What the Android build adds

- Steam login inside the app (saved passwords from Google Password Manager can fill it), kept while the game
  runs in the background.
- Touch controls with weapon icons, plus keyboard and controller support.
- The DRH mods screen: install mods from the DRH Mods Index or from a zip.
- 120 FPS on phones that have it; dungeons and loading screens fill the phone's screen shape, and mods can use the whole screen.
- A built-in FPS booster tuned for phones. Measurements: [performance report](docs/performance-report.md).

## Making mods that work on Android

DRH mods run on Android too, from the same zip. To make yours work well on a phone (screen shapes, touch,
performance), follow **[Making a mod that also works on Android](docs/android-mods.md)**.

## Building

Needs Haxe 4.3.7, the Android SDK with NDK 27.1, JDK 21 and Git Bash (on Windows).

```bash
git clone --recursive https://github.com/Tutez64/Dungeon-Rampage-Haxe DRH-Android
git clone https://github.com/Drandoxy/DRH-Android DRH-Android-port
sh DRH-Android-port/scripts/apply.sh DRH-Android        # checks out the pinned DRH version and applies the port
cp DRH-Android-port/build/env.example.sh DRH-Android-port/build/env.sh   # then set your SDK/NDK/JDK paths
sh DRH-Android-port/build/build-apk.sh
```

The APK is written to `DRH-Android/bin/android/bin/app/build/outputs/apk/debug/`. The haxelib setup (the
`haxelib dev` links to DRH's submodules) is in [docs/android-port.md](overlay/docs/android-port.md#building).

### Faster test builds

`DEV=1 sh build/build-apk.sh` once, then `sh build/Quick.sh` compiles only the game library and swaps it into the
app installed on a rooted emulator, without packaging or reinstalling.

## Layout

| Path | What it is |
|---|---|
| `patches/game.patch` | Changes to DRH's own code |
| `patches/<library>.patch` | Changes to DRH's OpenFL, Lime, hxcpp, ax4 and hxscript submodules |
| `overlay/` | Files the port adds (Android app module, `src-android`, `project-android.xml`, new OpenFL files) |
| `UPSTREAM.txt` | The DRH and submodule commits the patches apply to |
| `build/` | Build, test and release scripts |
| `scripts/apply.sh` | Applies the port to a DRH checkout |

### Moving to a new DRH version

```bash
sh DRH-Android-port/scripts/apply.sh DRH-Android --no-pin   # applies to the checked-out DRH, with 3-way merges
```

Resolve any conflicts it reports, build and test, then refresh the patches and `UPSTREAM.txt` from that
checkout.

## Credits

- [Dungeon Rampage Haxe](https://github.com/Tutez64/Dungeon-Rampage-Haxe) by Tutez: the game port this is
  built on, and its OpenFL, Lime and hxcpp forks.
- Dungeon Rampage, the original game.
- [JavaSteam](https://github.com/Longi94/JavaSteam) for the Steam login on Android.

## License

GPL-3.0, the same as DRH. See [LICENSE](LICENSE).
