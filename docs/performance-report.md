# Performance report: Android, v21.050

Measured on 2026-12-19 in real dungeon fights, to find out what limits the game before optimizing further.

**Result: on this tablet the game is limited by the display, not by the CPU, the GPU or memory.** It reaches the
screen's 165 Hz with time to spare. The closest thing to a limit is the **CPU's main thread**, so that is the most
likely bottleneck on slower phones. That last part is a conclusion from this one fast device, not a measurement on
a slow one.

## Device and settings

| | |
|---|---|
| Device | Lenovo TB321FU (tablet), Snapdragon 8 Gen 3 (SM8650), 16 GB RAM |
| Android | 17 |
| GPU | Adreno 750 |
| Graphics API | OpenGL ES 3.2 |
| Render resolution | 2560 x 1600, the screen's full resolution |
| Target FPS | 165, the screen's refresh rate (6.06 ms per frame) |
| Game | v21.050, no mods except the test script that plays |

Two fights, one run each, with a level 150 hero: **Prisoner's Keep** and **The Lost Ruins**, the heaviest map in
earlier tests. The frame, CPU thread and GPU numbers cover 24 seconds of each fight. iOS is not covered: there is no
iOS version of this port.

## Frames

| | Prisoner's Keep | The Lost Ruins |
|---|---|---|
| Average FPS on the display | 166 | 165 |
| Frame time, average | 6.0 ms | 6.1 ms |
| Frame time, P95 | 6 ms | 6 ms |
| Frame time, P99 | 6 ms | 6 ms |
| Frames shown late | 8 of 4322 (0.2%) | 24 of 4345 (0.6%) |
| Slowest frame | 48 ms | 48 ms |
| 1% low, measured inside the game | 66 FPS | 60 FPS |

The percentiles are what the display showed, counted in whole milliseconds. The 1% low is the average of the slowest
1% of the game's own frames over a 20 second window of the same fight. It is lower because a finished frame can wait
in line and cover for a slow one before the player sees it.

## CPU

| CPU time per frame | Prisoner's Keep | The Lost Ruins |
|---|---|---|
| **Main thread** | **3.1 ms** (52% of a core) | **4.3 ms** (71% of a core) |
| Graphics thread (sends the commands to the driver) | 0.8 ms (14%) | 1.1 ms (17%) |
| Render helper 1 | 0.6 ms (10%) | 0.8 ms (13%) |
| Render helper 2 | 0.6 ms (10%) | 0.8 ms (13%) |
| Sound mixer | 0.1 ms (1%) | 0.1 ms (2%) |
| Whole game | 90% of a core | 121% of a core |

### What the main thread does

From 12 seconds of CPU sampling in Prisoner's Keep, including the change to its second floor:

| Work | Share of the main thread |
|---|---|
| Render preparation | 58% |
| Render command submission | 14% |
| Game logic (with network messages and measuring) | 13% |
| Animation management | 10% |
| Collision detection | 2% |
| Effects and object management | 1% |
| Resource management | 1% |
| Test script | 1% |
| Garbage collection | under 1% |

Each sample was put in a group by the name of the function that was running, so the borders between groups are
approximate. The Lost Ruins is left out here, because its sampling ran into the end of the dungeon.

## GPU

| | Prisoner's Keep | The Lost Ruins |
|---|---|---|
| GPU busy, average | 52% | 61% |
| GPU busy, highest | 57% | 69% |
| GPU time per frame (estimate) | 3.1 ms | 3.7 ms |
| Draw calls per frame | 38 | 55 |

The busy share is the driver's own counter for the whole device. The time per frame is worked out from it. The GPU's
clock speed can't be read without root, so these numbers don't show how much faster it could still go.

## Memory

| | Prisoner's Keep | The Lost Ruins |
|---|---|---|
| Total (PSS) | 1.68 GB | 1.75 GB |
| Textures and other GPU data | 133 MB | 155 MB |
| Screen buffers | 126 MB | 126 MB |
| New memory allocated | 23 MB/s | 34 MB/s |
| Garbage collections in 20 seconds | 2 | 3 |

Android reports textures together with other GPU data, so textures alone are somewhat less.

In a separate 30 minute session (28 dungeons, 13 mods, v21.049) the total grew from 1.95 to 2.42 GB. v21.022 grew by
a similar amount. Whether that is a leak or graphics kept for reuse is not settled yet.

## Heat

Both fights started cool. By the end of each measurement the tablet's surface sensor was at 46.5 °C and Android
reported thermal status 3 ("severe"). The frame rate stayed at 165 FPS. In the 30 minute session, dungeons averaged
158 to 164 FPS.

## What limits the game

| | Verdict here | Why |
|---|---|---|
| Display | **the limit** | about 90% of the graphics thread's time goes to showing the frame, mostly waiting for the screen |
| CPU | not the limit, but closest | the main thread uses up to 71% of the time available for a frame |
| GPU | not the limit | 52-61% busy |
| Memory | not here | 1.7 GB is fine with 16 GB of RAM, but can be a problem on phones with 4 GB |
| Frame pacing | good | 99.4% or more of the frames were shown on time |

## What to optimize next

1. **Render preparation on the main thread.** It is by far the largest group: 58% of the thread.
2. **Total memory,** for phones with little RAM, and the cause of its growth in long sessions.
3. **The same measurement on a mid-range phone,** before any larger work. It may be limited by something else.

## How it was measured

- Frames: Android's display statistics (`dumpsys SurfaceFlinger --timestats`)
- CPU per thread: the threads' own counters in `/proc`
- Main thread work: `simpleperf`, 1000 samples a second
- GPU: the Adreno driver's busy counter
- Memory and heat: `dumpsys meminfo` and `dumpsys thermalservice`
- Draw calls, allocations, collections, 1% low: the game's own log, 20 second windows

The measuring itself costs a little CPU time, so the real numbers are slightly better. With one run per map, small
differences between the two maps mean little.
