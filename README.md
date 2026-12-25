<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="GlassFan icon">
</p>

<h1 align="center">GlassFan</h1>

<p align="center">
  Fan control and temperature monitoring for Apple silicon MacBooks,<br>
  built for macOS 26 and its Liquid Glass.
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111?logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%20Pro%20%C2%B7%20M1%20Max%20%C2%B7%20M3%20Pro-3987e5">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="https://github.com/s1mptom/GlassFan/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/s1mptom/GlassFan?label=download&color=2ea44f"></a>
  <a href="https://github.com/s1mptom/GlassFan/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/s1mptom/GlassFan/actions/workflows/ci.yml/badge.svg"></a>
</p>

<p align="center">
  <img src="docs/screenshots/overview.jpg" width="880" alt="GlassFan overview: both fans, headline temperatures and a live chart">
</p>

GlassFan drives your MacBook's fans from temperature curves you draw, shows every
temperature sensor the SMC reports under a name you can understand, and keeps a
chart of the last half hour. It is in the spirit of Macs Fan Control, rebuilt from
scratch for macOS 26: a SwiftUI app on glass, and a small root daemon that does the
actual work.

## Features

- **Per-fan modes** — System (automatic), Fixed speed, or Curve. On M3 and later,
  taking a fan from the system takes five to thirteen seconds — the thermal manager has
  to let go first — and the interface says so rather than pretending to be in charge.
- **Fixed speed on a ring** — drag the knob round the dial, or click anywhere on the ring,
  to hold a fan at a speed from a standstill to its maximum, in steps of 50 rpm. The arc and
  the number are what you set; the blades and the line below show what the fan is doing now.
- **Curves you drag** — temperature against speed, with the point's exact values
  beside the pointer as you set it. A curve can go to 0 rpm: Apple silicon fans stop
  completely when told to, and run steadily well below the SMC's advertised minimum.
  How far below is learned from the fan rather than assumed — see *The speed a fan
  will not go below*.
- **Up to three curves per fan** — each over its own sensors, and the fan runs at the
  fastest speed any of them asks for (*How a fan is driven*, below). All three are drawn
  together: the one being edited in front, the one actually driving the fan picked out in
  its own colour, the rest dashed, each numbered at its end and each showing where its own
  sensors stand at the moment.
- **A live dot with a tail** — the curve editor marks where the fan really is, by the
  temperature that drives it and the speed it runs at. It is a bead of orange glass, and
  the faster it goes the larger it is; on a sudden leap it leaves a streak of light behind
  it, gone in half a second.
- **Driven by the sensors you pick** — a curve follows the hottest of any set of
  sensors, with hysteresis and smoothing so the fans do not hunt: they speed up in
  seconds, slow down over a minute or so, and a stopped fan is not started by a spike.
- **Quiet, Normal, Cold** — one switch, in the menu bar and on the Fans screen, that runs
  every curve at 70, 100 or 135 per cent of its speed without redrawing any of them.
- **All fans together** — a change to one fan's settings goes to the others, scaled to each
  one's own maximum.
- **Every sensor, named** — all ~220 temperature keys, grouped (CPU cores, GPU
  clusters, memory, SoC heatsinks, SSD, battery, chassis, power, board). The
  essential 40–55 are shown by default, in a fixed order that does not jump around;
  sort by any column, search by name or key. On a chip with no table of its own the
  parts are read off the machine's key layout rather than left unnamed.
- **Live chart** — 5, 15 or 30 minutes of history, kept across daemon restarts and
  broken cleanly across sleep. Six sensors at a time, which is how many colours the
  palette has that stay apart for everyone; ticking a seventh is refused where you tick
  it rather than accepted and then not drawn. Under the pointer, a dot marks where each
  line stands at that moment.
- **Menu bar** — the hottest reading at a fixed width, so the items beside it stay
  put; both fans, the mode switch, the profile and the headline temperatures one click
  away. With the window closed the Dock icon can go too, and GlassFan can open at login as
  the menu bar item alone (Settings › The app).
- **Liquid Glass throughout** — the screens are one grid of cards, the tabs sit in the
  window's own toolbar row, and each fan turns blades of tinted glass round a flat,
  frosted middle with its speed on it. The window's glass comes in five kinds — clear, frosted,
  black, night and day — with frost and tone to fine-tune it. It is made as the glass of
  macOS 27's widgets is, and so is every card in the window: what lies behind bends at their
  edges, the more crisply the less frost there is.
  The selection is a drop of glass you can pick up. In the segmented controls it is the system's
  own on macOS 27; in the curve list, under a curve point being dragged,
  and on macOS 26 it is GlassFan's, made to the same recipe (below).
- **Safe by construction** — the app holds no privileges; if it *crashes* the fans stay
  managed, and if the daemon stops they go back to the system. Quitting GlassFan on
  purpose hands the fans back to the system and leaves your settings alone — they apply
  again the moment you open it. Closing the window is not quitting: the app stays in the
  menu bar and goes on doing its job.
- **Russian and English**, following the system language.

<table>
  <tr>
    <td><img src="docs/screenshots/fans.jpg" alt="Fans screen: three curves and the sensors behind each"></td>
    <td><img src="docs/screenshots/sensors.jpg" alt="Sensors screen"></td>
  </tr>
  <tr>
    <td align="center"><sub>Fans — modes, three curves, the sensors behind each</sub></td>
    <td align="center"><sub>Sensors — named, grouped, sortable</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings.jpg" alt="Settings screen"></td>
    <td><img src="docs/screenshots/curve.jpg" alt="Setting a curve point, with the fan's other curves behind it"></td>
  </tr>
  <tr>
    <td align="center"><sub>Settings — safety, glass, the daemon</sub></td>
    <td align="center"><sub>Setting a point, the other curves behind it</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/fixed.jpg" alt="Fixed speed: a ring round the fan with a knob at 2000 rpm"></td>
    <td><img src="docs/screenshots/day.jpg" alt="The overview on light glass"></td>
  </tr>
  <tr>
    <td align="center"><sub>A fixed speed, set on a ring round the fan</sub></td>
    <td align="center"><sub>Day, one of the five kinds of glass</sub></td>
  </tr>
</table>

## How a fan is driven

In Curve mode a fan can follow up to three curves at once, and each is a rule of its
own: its own sensors, its own line. A curve reads the hottest of the sensors it was
given, puts that temperature through its line, and the fan then runs at the **fastest**
speed any of them asks for — so one curve can hold the fan up for the GPU while another
is still idling over the palm rests. The one that won is what the app calls *driving*:
the fan's row says which curve it is, the group is marked in the list beside it, and its
line is the one picked out on the chart. A tie goes to the earlier curve, so the name
does not flicker between two that agree.

Under the chart are two dials, and they belong to the fan rather than to any one curve:

- **Hysteresis** is a band in degrees. A rise is followed at once; a fall waits until the
  temperature has dropped that far past the reading the curve is holding. Each curve
  holds its own, so a group that is cooling cannot drag another group's demand down
  with it.
- **Smoothing** eases the target towards what the curve asks for instead of stepping to
  it, so a spike does not become an audible jump. A fall is eased three times as slowly as
  a rise: heat is answered, and a pause in the work is not a reason to spin down and up
  again. It is counted in seconds, so the sampling interval does not change the pace. A
  stopped fan starts once the eased demand is nearly what the curve asks, not at the first
  warm reading, and one cool reading does not stop a fan that has just started. Except at
  a stop: easing only ever approaches zero, and below the fan's floor a smaller target
  does not slow it down anyway, so from a quarter of the declared minimum the target goes
  to zero rather than creeping towards it — a fan told to stop stops.

A curve none of whose sensors can be read is skipped rather than treated as cold, and if
that is true of all of them the fan goes back to the system, because steering by nothing
is worse than letting the Mac do it.

At the emergency threshold every curve is abandoned, and so is a fixed speed, a stop
included: the hottest reading takes the fan to full speed, and keeps it there until it has
fallen five degrees below the threshold. From there the fan comes down as gently as the
smoothing lets it. A fan at a fixed speed goes by the sensors of its own curves, or, if it
was never given any, by the CPU. A sensor that stops answering neither starts an emergency
nor ends one. A fan on System is the system's to look after.

## Compatibility

GlassFan needs **macOS 26 (Tahoe) or newer on Apple silicon**. The interface is
Liquid Glass throughout, and Tahoe is the last macOS for Intel Macs, so Intel is not
supported.

| Mac | Status |
|---|---|
| MacBook Pro 14"/16", **M1 Pro** or **M1 Max** (2021) | Supported. Built and tested on an M1 Max (MacBookPro18,2); the M1 Pro models share its SMC layout, fan keys and sensor map. |
| MacBook Pro 14"/16", **M3 Pro** (2023) | Supported. Measured on a Mac15,7 (16", 6+6 cores): 220 usable sensors, none unnamed. Fan control needs the `Ftst` unlock, which this does automatically — it takes a few seconds to engage. |
| Mac Studio, **M1 Max / M1 Ultra** | Should work: same chip family and sensor map. Not tested. |
| Apple silicon Macs, **other M2/M3/M4 chips** | Fan control uses the SMC's standard fan keys and the same `Ftst` unlock, both read from the machine itself; some M3 machines reportedly have no `Ftst` key, and there control works only while the system already wants the fans running. Sensors are all shown and named from the layout of the machine's own keys — cores, GPU clusters and heatsinks read as such, numbered rather than labelled. Not tested. |
| **MacBook Air** (no fan) | Temperature monitoring only — the app says the Mac is cooled passively. |
| Intel Macs | Not supported. |

Fans and their limits are discovered at startup (`FNum`, `F<n>Mn`, `F<n>Mx`), and
every sensor list is read off the machine, so nothing is hard-coded to one model.

### Naming sensors on a chip nobody has catalogued

Which part sits at which SMC key changes with every generation of Apple silicon, and
Apple documents none of it. There is no table anywhere that covers the current Macs:
[Stats](https://github.com/exelban/stats) has the M1 family right and its M3 entries
do not describe the M3 Pro measured here at all, and Asahi Linux — who reverse-engineered
the SMC protocol itself — label four temperature keys and say of the other 1,400 that
"mostly you have to guess based on the four-character name". Their driver describes
sensors per *machine*, because the keys differ even between two Macs with the same chip.

So GlassFan reads the machine instead of looking it up, in two ways that need no table
and no per-model testing:

**The key layout gives the structure.** The SMC lays each part out as a run of two or
three consecutive keys — probes first, the reading that leads them last — and cutting
the machine's own keys into those runs recovers the parts without knowing the chip —
on the M3 Pro measured, 17 zones of the CPU, 9 GPU clusters, 5 die zones and 4 SoC
heatsinks, where every one of them used to read "unnamed".

A run is only called a *core* when the machine agrees there are that many: `hw.physicalcpu`
says 12 here against 17 runs, so they are zones. On the M1 Max the two come to ten and
ten, and they are cores. Never "Performance core 3" — which core is which is not
something the SMC says.

**The machine's power meters give the subject.** macOS reports, unprivileged, what
each engine is spending second by second (IOReport's "Energy Model"). A sensor that
heats when the GPU spends and not when the CPU does is on the GPU, whatever its key
looks like. The daemon watches twenty minutes of ordinary use, regresses every sensor
on every engine at once — not one engine at a time, which lands every GPU sensor on
whichever engine is busiest — and names only what it becomes sure of, each by its key
(`GPU · TXc4`), so that one more sensor learned renames none of the others. The answer is
kept in `engines.json` beside the config, tied to the machine, so it is learned once.
`fanctld --learn` shows the same working, out loud.

**Nothing is ever run to make this happen.** GlassFan puts no load on the Mac, warms
nothing on purpose and asks you to do nothing: the daemon was already reading the
sensors every second, and it now reads the power meters on the same tick. An ordinary
day drives the engines apart by itself — a build, a video call, a game — and that is
the whole experiment. On a Mac that is never busy, the engines stay quiet, no verdict
is reached, and the layout-derived names simply stand.

What this cannot do is tell a performance core from an efficiency one. The efficiency
cluster spends about a twentieth of what the performance cluster does, six cores away
on the same piece of silicon; three separate experiments could not pull the two apart
in the temperatures, and macOS offers no way to pin a thread to a core. A cluster this
code cannot tell apart is not one it labels.

### The speed a fan will not go below

`F<n>Mn` is the SMC's advertised minimum and not the truth: a fan asked for less keeps
going. On the M3 Pro here one asked for 446 rpm settled at 968. So every curve point
between a stop and that figure draws a speed the fan will not run at — the line says
600, the fan says 968, and the editor is the only place that believes the 600.

That figure cannot be a number in a table: it belongs to the fan, and this project
keeps no per-model tables. It cannot be measured on demand either, because measuring
means spinning somebody's fans up and down to find where they give out, which is not a
thing to do to a person's machine to draw a dashed line.

So it is learned from work already being done. The daemon holds a fan at a speed and
reads back what the fan did, once a second, because it has to anyway. When the reading
settles above what was asked for, the fan has refused to go lower and has said what its
floor is. Three separate refusals before it is believed — one settled stretch is a fan
that happened to sit there — and a fan coasting down from full speed is not settled,
however many speeds it passes through on the way.

The curve editor then draws that line instead of the SMC's, labelled for what it is.
Kept in `fans.json` beside the config and tied to the machine, so it is learned once.

## Download

Get **GlassFan.dmg** from the [latest release](https://github.com/s1mptom/GlassFan/releases/latest),
open it and drag GlassFan to Applications. No Xcode, no building.

Releases are not notarised by Apple yet, so macOS stops the app the first time it
opens (*"Apple could not verify GlassFan is free of malware"*). Open it once, then go to
**System Settings → Privacy & Security** and click **Open Anyway** next to GlassFan —
or run `xattr -dr com.apple.quarantine /Applications/GlassFan.app` in Terminal.

The app can see neither sensors nor fans until its helper is installed: open
**Settings → Fan control → Install**. macOS asks for your password once, and the
daemon starts with the system from then on. When a newer release carries a newer
daemon, the same place offers **Update**, and says it is updating for the few seconds the
old one is being replaced rather than reporting the helper missing.

If another fan utility such as Macs Fan Control is running its privileged helper,
quit it first — both would write the same SMC keys.

To remove GlassFan, use **Settings → Fan control → Remove**, then delete the app.
The fans return to system control as soon as the daemon stops.

## Build from source

You need **Xcode 26** and its **Metal toolchain** (Xcode 26 ships the Metal compiler as
a separate component; the glass drop is a Metal shader). Built with Xcode 27, the app uses
macOS 27's own tab picker; built with 26, it draws its drop there itself:

```sh
xcodebuild -downloadComponent MetalToolchain
```

Then build the app:

```sh
git clone https://github.com/s1mptom/GlassFan.git
cd GlassFan
./Scripts/build-app.sh
open .build/GlassFan.app
```

Then install the helper from **Settings → Fan control → Install**, as above.

<details>
<summary>Installing from the command line instead</summary>

```sh
./Scripts/install.sh      # builds the daemon, proves a fan responds, installs it
./Scripts/uninstall.sh    # stops the daemon, hands the fans back, removes it
```

`install.sh` forces a fan to a target and checks that it moves before installing
anything, and stops Macs Fan Control's helper if it finds it running. A daemon already
installed is stopped for the check, and brought back if the check fails.
`uninstall.sh` asks the SMC itself whether a fan is still held before it removes the
daemon.
</details>

### Releases

Pushing a tag like `v0.2.0` runs the [release workflow](.github/workflows/release.yml):
it tests, builds the app on a `macos-26` runner, packages a disk image and a zip with
checksums, and publishes them as a GitHub release. The same packaging runs locally:

```sh
./Scripts/package-release.sh 0.2.0     # → dist/GlassFan-0.2.0.dmg, .zip, SHA256SUMS.txt
```

With a Developer ID the workflow also signs with the hardened runtime and notarises,
and the "Open Anyway" step disappears for everyone. It needs these repository secrets:

| Secret | What it is |
|---|---|
| `DEVELOPER_ID_CERTIFICATE` | The *Developer ID Application* certificate and key, exported as `.p12`, base64-encoded |
| `DEVELOPER_ID_CERTIFICATE_PASSWORD` | The password of that `.p12` |
| `NOTARY_APPLE_ID` | The Apple ID of the developer account |
| `NOTARY_TEAM_ID` | Its team ID |
| `NOTARY_PASSWORD` | An app-specific password for that Apple ID |

## The glass drop

<p align="center">
  <img src="docs/lens.png" width="760" alt="The tab strip's selection lifted into a drop of glass, caught between two tabs">
</p>

macOS 27 has the liquid drop — the one you can push around a segmented control on iOS — in
its own tab picker, and there GlassFan's segmented controls are that picker. macOS 26 kept
it to sliders and switches, and neither has one for a list of cards or for a point on a
chart. Those are GlassFan's own: press, and the selection lifts into a drop that follows
the pointer, draws out with speed and settles onto whatever you let go over.

It was made by taking Apple's apart. The system control was held down in a window of the
bench's own, its layers read and switched off one at a time, over plain grounds, stripes
and a grid, at four sizes. Everything in it is a share of the drop's height *H*, and every
bevel is the same quarter circle, `1 − √(1 − (1 − d/h)²)` at a depth *d*:

- **The ground is bent outward.** Over the outer 0.55 *H* the track is seen from up to nine
  points further out, half along the edge's normal and half along an oval's — which is why
  it looks narrower inside the drop, and its ends rounder.
- **The labels are a layer of their own:** a tenth bigger, each about its own middle, and
  only at the very rim is a second copy pulled in over them.
- **Everything is pulled in at the edge,** by 0.15 *H* over the outer 0.1 *H*.
- **The colours part along the edge,** not across it, in seven taps, and fade out by 0.2 *H*.
- **The light comes from above:** a one-point line and a wide soft bevel, both added to what
  is under them, both gone by the sides. A dark line runs outside the edge, at the ends only.
- **The shadow is a ring** eight points down. Dark and light are the same drop.

`GlassLens.metal` is that recipe, once, for a capsule, a card and a circle. Beside the
system's control over the same ground it differs by about 1.5 levels in 255.

Its position, width, lift and stretch are four hand-stepped springs, so a click glides in
one motion and a stalled frame pauses the drop instead of making it jump. At rest none of
it exists.

## How it is put together

The privileged part and the interface are separate programs:

| Target | What it is | Runs as |
|---|---|---|
| `CSMC` | Raw SMC access over IOKit. No policy. | — |
| `FanKit` | Curves, controller, sensor catalogue, config, wire protocol. No I/O, unit-tested. | — |
| `fanctld` | Control loop, safety watchdog, history, socket server. | root, via launchd |
| `GlassFanUI` | The SwiftUI interface, as a library so Xcode previews render. | — |
| `GlassFan` | The app: menu bar item and window. | you |

They talk over a unix socket at `/var/run/glassfan.sock` in newline-delimited JSON.
The app can be quit or crash at any time; the fans keep being managed. The transport
sits behind one protocol type, so moving to XPC and a signed `SMAppService` helper
later does not touch the engine.

## Safety

- Fans return to system control when the daemon exits, on `SIGTERM`/`SIGINT`, and
  when a fan is switched back to System.
- Any forced state left behind by another process is cleared at startup.
- A watchdog hands every fan back if the control loop stops ticking — and tells a
  stall from the machine simply having been asleep.
- Above the emergency threshold (Settings) the fans go to full speed, whether they follow
  a curve or are held at a fixed speed, and stay there until it is five degrees cooler.
- **Settings → Release all fans** hands everything back at once.
- Manual control on M3 and later goes through `Ftst`, and **`Ftst` raised is the Mac's
  own thermal management switched off**. It is treated as borrowed, never taken: raised
  only while a fan is being taken or held, dropped the moment none is, dropped if the
  thermal manager has not let go in 45 seconds — and then not raised again until a fan is
  released, by a change of its mode or by the Mac waking — and dropped again
  on release, on quit, on a signal, by the watchdog, and at the next startup for whatever
  was killed before it could. `sudo fanctld --clear-lock` hands it back without needing
  the daemon that took it to still exist.

## Measured on the hardware

Checked on a MacBook Pro Mac15,7 (M3 Pro, 6+6 cores, 18-core GPU) on macOS 26.6,
not assumed:

- 220 usable temperature sensors, and **no memory sensors at all** — this chip
  reports no `Tm` keys, so the Memory group is simply absent.
- `Ts0*` reads with the SoC here (up 7–16 °C under a CPU load that leaves the flash
  keys `TH0x`/`TH0a`/`TH0b` half a degree *cooler*), where on the M1 family the same
  keys are the SSD. The M1 names are not reused for them.
- `Tf1*` and `Tf2*` are the SMC's own control, not sensors — and its two zones are the
  two **engines**, not the two fans, which the numbering suggests and loading each
  engine alone disproves: a CPU load moved `Tf1` by 14.0 °C and left `Tf2` within 3.7,
  a GPU load moved `Tf2` by 15.1 and `Tf1` by 5.1.
  `Tf16` (79.6 °C) is the CPU zone's setpoint and `Tf26` (82.4 °C) the GPU's, and both
  held through everything the machine was put through. They are shown beside the fans
  rather than in the sensor list, where they read as the two hottest things on the
  machine and can be picked to drive a curve that then never moves a fan. The gains and
  flags of the block (`Tf11`, `Tf15`, `Tf1C` and their `Tf2*` twins) are dropped.
- **`TCDX` is not a CPU aggregate.** It is the hotter of those two zones:
  `TCDX == max(Tf14, Tf24)` held across 138 samples in four experiments — to 0.2 °C in
  three of them and 0.7 °C in the fourth. Under a CPU load the CPU zone wins every
  sample; under a GPU load the GPU zone wins most of them, and `TCDX` and `Tf14` part
  by as much as 9 °C.
- **The SMC steers by a die zone, not by the hottest core**, which is why a warm
  machine can sit with its fans stopped: `TCMz` at 71.9 °C while `TCDX` read 48.6,
  thirty degrees below the 79.6 the controller acts at.
- Which cores are the performance ones is *not* established. Loading one cluster at a
  time — a default-QoS thread against a background-QoS one, three alternating rounds
  — heats the die as a gradient, not a split: the `Te` block and the `Tp0u`, `Tp0y`,
  `Tp3S` runs sit at the efficiency end every round and `Tp3O`, `Tp0U`, `Tp0a`,
  `Tp0g`, `Tp0m` at the performance end, but no boundary falls in the 6+6 the chip
  has. macOS cannot pin a thread to a core, so the cores are numbered, not labelled.
- The private IOHIDEventSystem route (usage page `0xff00`, usage 5) that some tools
  use for named Apple silicon sensors works unprivileged here but reports only
  `PMU tdie*`, `PMU tdev*`, `gas gauge battery` and `NAND CH0 temp` — no per-core
  names. It is not a shortcut to a sensor map.
- **Fan control needs an unlock on this chip, and `SMC_OK` was never the evidence.**
  `thermalmonitord` holds the fans in mode 3 and the firmware answers a manual-mode
  write with status `0x82`. That status lives in the SMC's own reply, which this
  project's C layer did not read — so every refusal looked like a success, and the
  interface said "fixed, 5349 rpm" over a stopped fan. The status is read now, and
  targets are read back besides.
  Raising `Ftst` asks the thermal manager to stand down; it takes 5 to 13 seconds to
  let go, measured across four runs. After that a manual target holds exactly:
  3000 rpm asked, 2977–3006 held over a minute. `Ftst` is raised only while a fan is
  actually being held and dropped the moment none is, because raised it is the Mac's
  own thermal management switched off. `fanctld --clear-lock` puts it back without
  needing the daemon that took it.
  The unlock mechanism is [agoodkind/macos-smc-fan](https://github.com/agoodkind/macos-smc-fan)'s,
  from decompiling `thermalmonitord` and `AppleSMC.kext`. Some M3 machines reportedly
  have no `Ftst` key at all; there the behaviour is what it was.
- **`F0Mn`, `F0Mx` and `Tf16` are read-only.** Writes to them return success and are
  discarded — they describe the fan and the SMC's setpoint rather than setting them.

Checked on a MacBook Pro 18,2 (M1 Max) on macOS 26/27, not assumed:

- 2 fans, `F0*`/`F1*`, reporting 1499–5348 and 1499–5776 rpm.
- The 1499 rpm minimum is advice. Asked for less, the fans settle and hold steady
  around 1200 rpm with no stalls; asked for 0, they stop.
- It has no `Ftst` key and needs none: a plain manual-mode write takes a fan. It lands
  on the SMC's next pass, as targets do, so read straight after it still shows the old
  mode.
- SMC reads work unprivileged; writes return `kIOReturnNotPrivileged` without root.
- 2251 SMC keys, 223 of them usable temperatures.
- `flt` is a little-endian IEEE float; `ioft` is 64-bit little-endian fixed point with
  16 fractional bits; the integer types are big-endian.
- `F0Md` is not a plain "forced" flag — the system writes its own values into it, and 3
  was seen while the fans were idle and stopped. The daemon used to track which fans it
  held rather than read the key back, which on this machine was harmless and on an M3 Pro
  hid a total failure; it now believes the hardware instead, by the SMC's own status byte
  and by reading the target back.

Sensor names come from cross-checking the open projects listed under
[Credits](#credits) against these machines — and, where they had nothing to say, from
the machine itself.

## Development

```sh
swift test                                   # FanKit, daemon and interface logic, no hardware
./.build/debug/fanctld --probe               # read-only hardware dump, no root
./.build/debug/fanctld --dump-sensors        # every temperature key with its name
./.build/debug/fanctld --learn 600           # which engine each sensor answers to
./.build/debug/fanctld --dump-fan-keys       # every fan key, type and value
sudo ./.build/debug/fanctld --clear-lock     # give the thermal management back
GLASSFAN_SOCKET=/tmp/gf.sock ./.build/debug/fanctld --dev   # unprivileged daemon for UI work
```

The hardware experiments behind everything under *Measured on the hardware*. They write
to the SMC, so they need root, and each puts back what it changed on every way out —
including on `SIGINT`:

```sh
sudo ./.build/debug/fanctld --unlock-test 3000 25    # the Ftst unlock, step by step
sudo ./.build/debug/fanctld --write-test Tf16 60     # is a key writable, and what moves
sudo ./.build/debug/fanctld --minimum-test --wait    # raise F0Mn, waiting for the window
sudo ./.build/debug/fanctld --selftest               # does a forced target move the fan
```

`--write-test` only writes keys on its own list, and refuses to raise a thermal
setpoint: lowering one asks for more cooling, raising one asks the Mac to run hotter
than Apple decided it should.

Open `Package.swift` in Xcode and pick the **GlassFanUI** scheme to see every screen in
previews, fed from the same fixture.

## Credits

- Liquid Glass breakdowns this started from, before the drop was measured off
  Apple's own: [Charles Grassi](https://charlesgrassi.dev/blog/apple-liquid-glass/),
  [kube.io](https://kube.io/blog/liquid-glass-css-svg/),
  [Ken Sorrell](https://www.sorrell.info/blog/liquid-glass-lens-effect),
  [Imad Rahmoune](https://imadrahmoune.com/liquid-glass/), and
  [LiquidGlassKit](https://github.com/DnV1eX/LiquidGlassKit)'s take on the iOS lens.
- SMC sensor research: [Stats](https://github.com/exelban/stats) and
  [iSMC](https://github.com/dkorunic/iSMC) for the M1 family's key map, and
  [Asahi Linux](https://asahilinux.org/) — whose
  [macsmc-hwmon](https://docs.kernel.org/hwmon/macsmc-hwmon.html) driver and its
  `hwmon-*.dtsi` fragments are the only labels here that come from reverse-engineering
  the SMC protocol itself. Their `TCHP = Charge Regulator` corrected a name this
  project had wrong on both chips.

## Disclaimer

GlassFan writes to your Mac's System Management Controller. It is careful about it,
but you use it at your own risk. Not affiliated with Apple.

---

<details>
<summary><b>Кратко по-русски</b></summary>

GlassFan — управление вентиляторами и мониторинг температур для MacBook на Apple
silicon, сделанный под macOS 26 и Liquid Glass.

- **Нужно:** macOS 26 или новее, Apple silicon. Проверено на MacBook Pro M1 Max и
  M3 Pro; MacBook Pro на M1 Pro устроены так же, как M1 Max (те же ключи SMC и
  датчики). На остальных чипах датчики называются по раскладке ключей самой машины:
  ядра, кластеры GPU и радиаторы читаются как таковые, но пронумерованы, а не
  подписаны. MacBook Air — только температуры. Intel не поддерживается.
- **Скачать:** GlassFan.dmg из [последнего релиза](https://github.com/s1mptom/GlassFan/releases/latest),
  перетащить в Программы. Релиз не нотаризован: при первом запуске откройте
  **Системные настройки → Конфиденциальность и безопасность → «Всё равно открыть»**
  или выполните `xattr -dr com.apple.quarantine /Applications/GlassFan.app`.
- **Собрать самому:** Xcode 26 и компонент Metal
  (`xcodebuild -downloadComponent MetalToolchain`), затем `./Scripts/build-app.sh`
  и `open .build/GlassFan.app`.
- **Управление вентиляторами:** Настройки → Управление вентиляторами → Установить
  (macOS спросит пароль один раз).
- **Режимы:** Системный, Фиксированный, Кривая. Кривая может опускаться до 0 —
  вентилятор остановится.
- **Профили «Тихо», «Норма», «Холод»** — в меню-баре и на экране вентиляторов: те же
  кривые на 70, 100 или 135 % оборотов. **«Все вентиляторы вместе»** переносит настройки
  одного на остальные, с поправкой на максимум каждого.
- **Без рывков:** обороты растут за секунды, а падают втрое медленнее, и стоящий вентилятор
  не заводится от короткого всплеска.
- **Открывать при входе в систему** (Настройки → Приложение): только значок в меню-баре,
  без окна.
- **До трёх кривых на вентилятор**, у каждой свой набор датчиков: кривая берёт самый
  горячий из своих, прогоняет через свою линию, а вентилятор крутится на максимуме из
  того, что они просят. Победившая и есть «ведущая» — она подписана у вентилятора,
  отмечена в списке групп и выделена цветом на графике. Гистерезис у каждой кривой свой
  (остывающая группа не утянет чужую вниз), сглаживание — общее на вентилятор, и на нуле
  оно не «подползает»: сказано остановиться — останавливается.
- **На M3 и новее** забрать вентилятор у системы получается не мгновенно: сначала надо,
  чтобы отошёл штатный термоменеджер, это 5–13 секунд. Всё это время приложение честно
  показывает, что управления ещё нет, а не делает вид, что командует.
- **Безопасность:** механизм разблокировки на время выключает штатное терморегулирование
  мака, поэтому он берётся взаймы — только пока вентилятор реально удерживается, и
  снимается сразу, как только перестал, а также при выходе, по сигналу, по watchdog и при
  следующем запуске за того, кого убили. Вернуть управление системе немедленно:
  `sudo fanctld --clear-lock`.
- **Выход из приложения** возвращает вентиляторы системе, настройки при этом
  сохраняются и применяются снова при следующем запуске. Закрытие окна — не выход:
  приложение остаётся в меню-баре и продолжает управлять. Падение управление не снимает.
- **Датчики:** все ~220 с понятными названиями, основные показаны по умолчанию. Там, где
  готовой таблицы для чипа нет, названия выводятся из раскладки ключей самой машины и из
  её же счётчиков энергии — без нагрузки, просто наблюдением за обычной работой.

</details>
