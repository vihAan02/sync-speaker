<div align="center">

<img src="assets/hero.svg" width="100%" alt="SyncSpeaker banner: a top-down room with MacBook A 1.66 m and MacBook B 2.41 m from the listener. A waits 2.2 ms and drops 3.2 dB, so the sound from both reaches the listener together." />

<br />

**[How it works](#how-it-works)** · **[Install](#install)** · **[Troubleshooting](#troubleshooting)** · **[Development](#development)** · **[Repo map](#repository-structure)**

</div>

<br />

SyncSpeaker turns two MacBooks into one speaker pair for Apple Music. It solves three problems, in order:

- **Play together.** The Macs agree on one clock, then play every 10 ms of audio at the same scheduled moment.
- **Correct what software can't see.** A short acoustic test measures how late one Mac really sounds, and how far apart the two are.
- **Follow you.** An optional iPhone app tracks where you are, and each Mac's timing, level and left/right channel adjust as you walk.

## Don't want to install it by hand?

Paste this into a coding agent (Claude Code, Codex, Cursor or similar) on **each** Mac:

<details>
<summary><b>Show the setup prompt</b></summary>

<br />

```text
Set up SyncSpeaker (https://github.com/vihAan02/sync-speaker) on this Mac.

1. Check prerequisites: macOS 15 or later, the Xcode Command Line Tools
   (`xcode-select -p`), Swift 6 (`swift --version`) and Node 20.19 or later
   (`node --version`). If anything is missing, tell me what to install and
   wait for my OK before installing anything system-wide.
2. Clone the repo into ~/sync-speaker, or pull if it's already there.
3. Run `scripts/test.sh` and confirm the tests pass.
4. Run `scripts/build-app.sh` to build `build/SyncSpeaker.app`. If I have an
   Apple Development signing identity (`security find-identity -v -p codesigning`),
   ask whether to build with `SIGN_ID="<identity>"` so macOS keeps its
   permissions across rebuilds.
5. Copy the app to /Applications and open it. It lives in the menu bar, not the Dock.
6. Ask me whether this Mac is the leader (Mac A, receives AirPlay) or the
   follower (Mac B). Then walk me through the steps only I can do, following
   the README's Install section: turning on AirPlay Receiver (leader only),
   choosing the role from the menu-bar icon, and allowing System Audio
   Recording, Local Network and Microphone when macOS asks. Don't change
   system settings yourself.
7. Once both Macs are running, have me open the web remote at
   http://<leader>.local:8080 and run Calibrate sync twice from the Speakers tab.

Skip the iPhone app unless I ask for it (it needs Xcode). If a step fails,
show me the error and fix it before moving on. Only change the project's
source code if the build needs it, and tell me if you do.
```

</details>

## At a glance

| | |
|---|---|
| **Hardware** | Two MacBooks with Wi-Fi on, close together; iPhone optional, for tracking |
| **Audio** | 10 ms chunks over TCP, played **300 ms** after capture by default |
| **Clock sync** | UDP pings at **10 Hz**; the fastest of every 16 is kept |
| **Drift correction** | Playback speed adjusted by at most **±200 ppm**; errors over 5 ms jump instead |
| **Calibration** | Two 50 ms chirps, 4 to 16 kHz, 250 ms apart |
| **Spatial updates** | **20 Hz** plans: delay, gain and channel per Mac |
| **Built with** | Swift 6, a real-time C audio kernel, ARKit, React |

## How it works

```mermaid
%%{init: {"theme": "base", "themeVariables": {"background": "#000000", "primaryColor": "#0d1117", "primaryTextColor": "#f2f5f8", "primaryBorderColor": "#7cc4ff", "lineColor": "#7cc4ff", "clusterBkg": "#000000", "clusterBorder": "#2d333b", "titleColor": "#a3adb8", "edgeLabelBackground": "#000000"}}}%%
flowchart LR
  subgraph W[" "]
  direction LR
  subgraph I["Sources"]
    direction TB
    M["Apple Music<br/>AirPlay or Music.app"]
    P["iPhone app<br/>ARKit position"]
  end
  subgraph L["Mac A · leader"]
    direction TB
    T["System audio tap<br/>10 ms chunks + play time"]
    R["Render planner<br/>delay · gain · channel"]
    K["Clock master"]
  end
  subgraph S["Playback"]
    direction TB
    PA["Mac A · playout engine"]
    PB["Mac B · playout engine"]
  end
  M --> T
  P --> R
  T --> PA
  T -- "audio" --> PB
  R --> PA
  R -- "plan" --> PB
  K <-- "pings" --> PB
  PA --> Y(["You"])
  PB --> Y
  end
  style W fill:#000000,stroke:#000000
  classDef you fill:#7cc4ff,stroke:#7cc4ff,color:#000000,font-weight:600
  class Y you
```

1. **Capture.** Mac A taps its own system audio and mutes the normal output, so only the synced version is heard ([`SystemAudioTap.swift`](Sources/AudioIO/SystemAudioTap.swift)).
2. **Stamp and send.** Every 10 ms chunk carries the exact time it should leave the speakers. Mac A keeps a copy and streams the same chunk to Mac B.
3. **Play.** Both Macs run the same playout engine ([`cdsp.c`](Sources/CDSP/cdsp.c)). It compares where playback is with where it should be, and nudges the speed by up to ±200 ppm to stay there.

### Agreeing on a clock

<img src="assets/clock_sync.svg" width="100%" alt="Clock sync. Left: a ping leaves the follower at t1, reaches the leader at t2, and the reply goes back from t3 to t4. Right: sixteen illustrative round-trip times, with only the shortest one kept. Offset is the average of t2 minus t1 and t3 minus t4." />

Two computers never share a clock, and their crystals tick at slightly different speeds. Mac B pings Mac A and works out the gap from four timestamps. Wi-Fi delays make most pings unreliable, so only the fastest of each 16 counts. A line fitted through those gives both the offset and the drift ([`ClockEstimator.swift`](Sources/ClockSync/ClockEstimator.swift)).

### Measuring the room

<img src="assets/calibration.svg" width="100%" alt="Calibration. Both Macs record a rising chirp from A and a falling chirp from B. In the worked example Mac A measures 258.8 ms between them and Mac B 247.2 ms, which gives a spacing of 2.00 m and shows B playing 3.0 ms late." />

Matching clocks isn't enough if one Mac's speakers respond later than the other's. Each Mac plays a chirp while both listen. Each Mac hears its own chirp right away and the other's only after it crosses the room, so the **difference** between the two measurements gives the spacing and the **average** gives the leftover timing error, which is then trimmed ([`TwoWaySolver.swift`](Sources/Calibration/TwoWaySolver.swift)).

### Following you

<img src="assets/spatial.svg" width="100%" alt="Spatial rendering. As the listener walks 3 m from left to right in front of two Macs 2 m apart, the nearer Mac is delayed by up to 3.5 ms and lowered by up to 4.3 dB while the farther one stays at 0 ms and 0 dB. In the center both are equal." />

The iPhone scans the room once, you tap each MacBook to place it, and then it reports your position as you move. The planner delays and lowers the nearer Mac so both arrive together at matching levels, sends left and right to whichever Mac is on that side, and falls back to mono when they line up from where you stand ([`RenderPlanner.swift`](Sources/SpatialPlanner/RenderPlanner.swift)).

## Install

- Two MacBooks on macOS 15 or later with Wi-Fi turned on. They don't need to share a network: on public or guest Wi-Fi that blocks devices from reaching each other, they talk directly over peer-to-peer Wi-Fi (AWDL, the link AirDrop uses).
- To build: a Swift 6 toolchain (the Xcode Command Line Tools are enough) and Node 20.19 or later.
- The web remote needs Safari / iOS 16.4 or later.
- Optional, for listener tracking: an ARKit-capable iPhone, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

<details>
<summary><b>Step-by-step install</b></summary>

<br />

### 1. Build the Mac app

```bash
git clone https://github.com/vihAan02/sync-speaker.git
cd sync-speaker
scripts/build-app.sh            # → build/SyncSpeaker.app (web remote bundled)
```

Copy `build/SyncSpeaker.app` into Applications on both MacBooks and open it. It lives in the menu bar and has no Dock icon. If macOS says the app can't be opened, Control-click it and choose **Open**.

Without a signing identity the app is ad-hoc signed, so macOS asks for its privacy permissions again after every rebuild. To keep them, sign with your own identity:

```bash
SIGN_ID="Apple Development: …" scripts/build-app.sh
```

### 2. Mac A: the leader

1. Turn on **System Settings › General › AirDrop & Handoff › AirPlay Receiver**.
2. Click the SyncSpeaker menu-bar icon and choose **Leader (A)**.
3. Allow **System Audio Recording** and **Local Network** when asked. If you miss a prompt, turn it on under *Privacy & Security › Screen & System Audio Recording*, then choose **Off** and **Leader (A)** again.

While Mac A is the leader, its other sounds are muted. Only the synced playout is audible.

### 3. Mac B: the follower

Choose **Follower (B)** and allow Local Network. Mac B finds the leader over Bonjour, and within a few seconds the menu shows the link as connected and playout as locked. If several leaders are in range, the menu asks which one to follow.

From then on Mac B follows only that Mac. To pair it with another one, click **Forget** in its menu. If it keeps searching, see [Troubleshooting](#troubleshooting).

### 4. Play music

- **AirPlay:** in Apple Music on your iPhone, AirPlay to Mac A only, never to Mac B. Sound starts about 2 seconds after you press play.
- **Web remote:** open `http://<mac-a>.local:8080` in Safari, or click **Open Web UI** in Mac A's menu. It controls Music.app on Mac A: play, pause, skip, search and playlists.

### 5. Calibrate

In a quiet room, open the remote's **Speakers** tab and tap **Calibrate sync**. Both Macs ask for Microphone access the first time. Run it twice: the first run corrects the follower's offset, and the second should report a measured offset under 0.5 ms and roughly the real distance between the Macs.

### 6. iPhone app (optional)

The iPhone app tells the speakers where you are, so the sound stays centered on you as you move. Without it, set **Room › Spatial mode** to Off in the remote and sit between the Macs.

```bash
brew install xcodegen
cd Apps/Phone && xcodegen && open SyncSpeakerPhone.xcodeproj
```

Set your signing team and run it on the phone. Allow Camera and Local Network, and it connects to the leader by itself. The **Room** tab works in three steps:

1. **Scan.** Sweep the phone slowly over the room, including both MacBooks. LiDAR iPhones draw a mesh colored by surface type (floor, wall, table, seat); other iPhones show detected planes. *Done* unlocks once ARKit has a usable map.
2. **Place.** Tap MacBook A where you see it in the camera view, then MacBook B. A virtual MacBook drops on each spot. To move one, tap its marker, then tap the right spot. For the most accurate position, hold the phone against the Mac and choose *Use phone position* from the ⋯ menu.
3. **Listen.** Walk around. Each MacBook shows your distance to it plus its delay, gain and channel. Turn *Follow me* off and on to hear the difference, or use *Lock spot* to put the phone down.

The map and speaker spots are saved on the phone, so next time you can choose *Restore saved room* instead of scanning. The **Remote** tab is the web remote.

### Everyday use

Both Macs remember their role and calibration. Open SyncSpeaker on both, in any order, then AirPlay to Mac A. To start it automatically, add it under *System Settings › General › Login Items* on both Macs. Choose **Off** or quit to get Mac A's normal sound back.

</details>

## Troubleshooting

<details>
<summary><b>Common problems and fixes</b></summary>

<br />

| Problem | Fix |
|---|---|
| Mac A isn't in the AirPlay list | Check that AirPlay Receiver is on and set to *Anyone on the Same Network*, and that the iPhone is on the same Wi-Fi. |
| AirPlay connects but nothing plays | Confirm System Audio Recording is allowed, then choose **Off** and **Leader (A)** again. To check capture directly, run `SyncSpeaker.app/Contents/MacOS/SyncSpeaker --capture-test 10 test.wav` while AirPlaying. It reports the peak level it heard. |
| Mac B keeps searching for the leader | Allow Local Network on both Macs. If the firewall is on, allow incoming connections for SyncSpeaker on Mac A. If the menu is searching for the wrong Mac, click **Forget**. On your own Wi-Fi you can also type Mac A's local hostname (from *System Settings › General › Sharing*) into **Leader host** and press Return. Don't do that on public or guest Wi-Fi: Mac B then uses only that address, never the direct link. |
| On public or guest Wi-Fi | Keep Wi-Fi on and the Macs within about 10 m of each other, and leave **Leader host** empty so Mac B finds Mac A directly. If a host is filled in, clear it and press Return. The menu then reads *connected to … (direct Wi-Fi)*. Mac B moves to normal Wi-Fi by itself once the Macs can reach each other there. The web remote and the iPhone app still need a network that lets devices reach each other, so play from Music.app on Mac A or open the remote on Mac A itself. |
| Mac B is connected but silent, and says *waiting for the leader's clock* | This normally takes a second. If it stays that way, something blocks UDP port 47811: allow incoming connections for SyncSpeaker in Mac A's firewall. |
| "Port … is already in use" | Another SyncSpeaker leader is running on this Mac. Quit it, then choose **Leader (A)** again. |
| Crackles or dropouts | In the remote's **Speakers** tab, raise *Playout latency* to 500 ms. 5 GHz Wi-Fi also helps. |
| Doubled or echoey sound | AirPlay to Mac A only, then run **Calibrate sync** twice. |
| Calibration says the chirps are too quiet | Turn both Macs' volume up, keep them within 5 m of each other with nothing in between, and try again somewhere quieter. |
| Speaker markers no longer sit on the Macs | ARKit drifts over long sessions. In the iPhone app, use *Move MacBooks* or *New scan*. |

</details>

## Development

<details>
<summary><b>Tests, headless modes and the web remote</b></summary>

<br />

```bash
scripts/test.sh                 # unit tests
swift build                     # debug build → .build/debug/SyncSpeaker
```

Headless modes, handy for testing without AirPlay:

```bash
B=.build/debug/SyncSpeaker
$B --capture-test 10 out.wav                      # record the system tap to a WAV
$B --role leader --source tone --volume 0.2       # alternating L/R tone bursts instead of the tap
$B --role follower --leader-host MacBook.local
$B --role follower --any-leader                    # forget the saved leader and join the one in range
```

A tone leader and a follower can run on the **same** Mac to exercise the full network, clock and playout path.

To work on the web remote, run `npm install && npm run dev` in `web/`. The Vite dev server proxies `/api` and `/ws` to a leader running on port 8080.

</details>

## Known limitations

- Total latency is AirPlay's ~2 s plus ~300 ms of playout. That's fine for music, not for video.
- While Mac A is the leader, all of its other sounds are muted too.
- Two speakers only.

## Repository structure

```
.
├── Apps/
│   ├── Mac/              menu-bar app: leader and follower
│   └── Phone/            iPhone app: room scan and tracking
├── Sources/
│   ├── AudioIO/          system audio tap, mic, speaker output
│   ├── CDSP/             real-time playout kernel (C)
│   ├── Playout/          playout engine, stream timestamps
│   ├── ClockSync/        clock offset and drift estimator
│   ├── Calibration/      chirps and two-way solver
│   ├── SpatialPlanner/   delay, gain and channel per Mac
│   ├── SyncProtocol/     messages and audio frames
│   ├── Transport/        TCP link, UDP clock, Bonjour
│   ├── ControlServer/    HTTP and WebSocket server
│   └── MusicControl/     Music.app control
├── Tests/                unit tests
├── web/                  browser remote (React)
├── docs/                 setup guide
├── scripts/              build and test
└── assets/               README figures (make_figures.py)
```
