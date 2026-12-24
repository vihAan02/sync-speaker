<div align="center">

<img src="assets/hero.svg" width="100%" alt="SyncSpeaker banner: a top-down room with MacBook A 1.66 m and MacBook B 2.41 m from the listener. A waits 2.2 ms and drops 3.2 dB, so the sound from both reaches the listener together." />

<br />

**[Speakers](#what-can-be-a-speaker)** · **[How it works](#how-it-works)** · **[Install](#install)** · **[Troubleshooting](#troubleshooting)** · **[Development](#development)** · **[Repo map](#repository-structure)**

</div>

<br />

SyncSpeaker turns the devices you already have into one speaker system: two MacBooks as a stereo pair, up to seven speakers as 7.1 surround, or a TV with a Mac beside it for the sound effects. It solves three problems, in order:

- **Play together.** Every device agrees on one clock, then plays every 10 ms of audio at the same scheduled moment.
- **Correct what software can't see.** A short acoustic test measures how late each speaker really sounds.
- **Follow you.** An optional iPhone app tracks where you are, and each speaker's timing, level and channel adjust as you walk.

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
4. Run `scripts/build-app.sh` to build `build/SyncSpeaker.app`. If it says the app
   was signed ad hoc, tell me that macOS will ask for its permissions again after
   every rebuild, and that a certificate from a free Apple account prevents that.
5. Copy the app to /Applications and open it. It lives in the menu bar, not the Dock.
6. Ask me whether this Mac is the leader (Mac A, receives AirPlay) or a
   follower (every other Mac). Then walk me through the steps only I can do, following
   the README's Install section: turning on AirPlay Receiver (leader only),
   choosing the role from the menu-bar icon, and allowing System Audio
   Recording, Local Network and Microphone when macOS asks. Don't change
   system settings yourself.
7. Once all Macs are running, have me open the web remote at
   http://<leader>.local:8080 and run Calibrate sync twice from the Speakers tab.

Skip the iPhone app unless I ask for it (it needs Xcode). If a step fails,
show me the error and fix it before moving on. Only change the project's
source code if the build needs it, and tell me if you do.
```

</details>

## What can be a speaker

One Mac is the **leader**: it receives the music and keeps everyone in time. Everything else joins it, in any mix. Add and arrange speakers in the web remote's **Speakers** tab.

| Device | How it joins |
|---|---|
| **Another Mac** | Open SyncSpeaker on it and choose **Follower**. |
| **TV, soundbar, Bluetooth or USB speaker** | Connect it to any of your Macs. It appears under *Add a speaker*. |
| **iPhone** | Tap **Start** on the iPhone app's **Speaker** tab. It keeps playing with the screen locked. |
| **Any phone, tablet, computer or smart TV with a web browser** | Scan the QR code under *Add a speaker*, or open `http://<mac-a>.local:8080/speaker`, and press **Start**. Keep the page open and the screen on. |

### What each one plays

SyncSpeaker picks a layout from what is there, and changes it as speakers come and go:

| Speakers | Layout |
|---|---|
| 2 | Front left and right |
| 3 | Adds a center |
| 4 | Front pair and side pair |
| 5 | Adds a center |
| 6 | Front, side and back pairs |
| **7** | **7.1 surround:** front, side and back pairs plus center. The front pair also plays the bass channel. |
| 8 | Adds a bass-only speaker |

With a TV or soundbar, that one plays everything and the others work around it: **one Mac plays only the sound effects**, two become the side speakers, four become sides and backs.

To choose for yourself, change **Plays** on a speaker:

- **Sound effects only** lets through sudden sounds such as hits, clicks and explosions, like the speaker in a PS5 controller.
- **Chosen frequencies** plays only the range you set, with presets for bass, voice and treble.
- **Bass only**, any single surround position, or everything.

### Stereo or true 7.1

Most music is stereo, and so is what a Mac normally hands over. SyncSpeaker then makes the surround channels itself: the sides and backs get what differs between left and right, slightly later, so voices stay in front.

For films and games with a real 7.1 soundtrack, install [BlackHole 16ch](https://github.com/ExistentialAudio/BlackHole), set it to 7.1 in *Audio MIDI Setup › Configure Speakers*, and choose it as the leader Mac's sound output. SyncSpeaker then sends each speaker its own channel. The remote shows **7.1** next to *Sound from* when it's working.

## At a glance

| | |
|---|---|
| **Hardware** | One leader Mac, plus Macs, TVs, soundbars, phones or browsers; iPhone optional, for tracking |
| **Audio** | 10 ms chunks over TCP, played **300 ms** after capture by default, or as soon as the speakers can for a console or TV |
| **Clock sync** | UDP pings at **10 Hz**; the fastest of every 16 is kept |
| **Drift correction** | Playback speed adjusted by at most **±200 ppm**; errors over 5 ms jump instead |
| **Calibration** | Two 50 ms chirps per speaker, 4 to 16 kHz, 250 ms apart |
| **Spatial updates** | **20 Hz** plans: delay, gain, channels and frequency range per speaker |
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
    C["Console or TV<br/>line in, USB or HDMI capture"]
    P["iPhone app<br/>ARKit position"]
  end
  subgraph L["Mac A · leader"]
    direction TB
    T["System audio or sound input<br/>10 ms chunks + play time"]
    R["Render planner<br/>role · delay · gain"]
    K["Clock master"]
  end
  subgraph S["Playback"]
    direction TB
    PA["Mac A · its speakers,<br/>TV or soundbar"]
    PB["Other Macs, phones<br/>and browsers"]
  end
  M --> T
  C --> T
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

1. **Capture.** Mac A taps its own system audio and mutes the normal output, so only the synced version is heard ([`SystemAudioTap.swift`](Sources/SyncSpeaker/Audio/SystemAudioTap.swift)). Or it plays one of its sound inputs, with a console or TV on it ([`DeviceInput.swift`](Sources/SyncSpeaker/Audio/DeviceInput.swift)).
2. **Stamp and send.** Every 10 ms chunk carries the exact time it should leave the speakers. Mac A keeps a copy and streams the same chunk to every other device.
3. **Play.** Macs and the iPhone app run the same playout engine ([`cdsp.c`](Sources/CDSP/cdsp.c)), and browsers a copy of it in TypeScript ([`player.ts`](web/src/player.ts)). It compares where playback is with where it should be, and nudges the speed by up to ±200 ppm to stay there.

### Agreeing on a clock

<img src="assets/clock_sync.svg" width="100%" alt="Clock sync. Left: a ping leaves the follower at t1, reaches the leader at t2, and the reply goes back from t3 to t4. Right: sixteen illustrative round-trip times, with only the shortest one kept. Offset is the average of t2 minus t1 and t3 minus t4." />

Two devices never share a clock, and their crystals tick at slightly different speeds. Each one (Mac B in the figure) pings Mac A and works out the gap from four timestamps. Wi-Fi delays make most pings unreliable, so only the fastest of each 16 counts. A line fitted through those gives both the offset and the drift ([`ClockEstimator.swift`](Sources/SyncSpeaker/Network/ClockEstimator.swift)).

### Measuring the room

<img src="assets/calibration.svg" width="100%" alt="Calibration. Both Macs record a rising chirp from A and a falling chirp from B. In the worked example Mac A measures 258.8 ms between them and Mac B 247.2 ms, which gives a spacing of 2.00 m and shows B playing 3.0 ms late." />

Matching clocks isn't enough if one Mac's speakers respond later than the other's. Each Mac plays a chirp while both listen. Each Mac hears its own chirp right away and the other's only after it crosses the room, so the **difference** between the two measurements gives the spacing and the **average** gives the leftover timing error, which is then trimmed ([`Calibration.swift`](Sources/SyncSpeaker/Audio/Calibration.swift)).

Every other Mac is measured against Mac A this way. A TV or soundbar has no microphone, so the Mac it's connected to listens for both. Phones and browsers aren't measured; adjust their **Timing** by ear if needed.

### Following you

<img src="assets/spatial.svg" width="100%" alt="Spatial rendering. As the listener walks 3 m from left to right in front of two Macs 2 m apart, the nearer Mac is delayed by up to 3.5 ms and lowered by up to 4.3 dB while the farther one stays at 0 ms and 0 dB. In the center both are equal." />

The iPhone scans the room once and learns where each speaker is, from a tracking code on its screen ([`MapMarker.swift`](Sources/SyncSpeaker/Spatial/MapMarker.swift)) or from your tap. Then it reports your position as you move. The planner delays and lowers the nearer speakers so all arrive together at matching levels, and gives each one the channel for its direction from you. With two speakers it falls back to mono when they line up from where you stand ([`RenderPlanner.swift`](Sources/SyncSpeaker/Spatial/RenderPlanner.swift)).

## Install

- A Mac on macOS 15 or later with Wi-Fi turned on, and at least one more speaker. Use the same SyncSpeaker version on every Mac. Macs don't need to share a network: on public or guest Wi-Fi that blocks devices from reaching each other, they talk directly over peer-to-peer Wi-Fi (AWDL, the link AirDrop uses).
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

Copy `build/SyncSpeaker.app` into Applications on every Mac and open it. It lives in the menu bar and has no Dock icon. If macOS says the app can't be opened, go to *System Settings › Privacy & Security* and click **Open Anyway**.

**Keep the permissions when you update.** macOS ties them to the app's signature. With a certificate from Apple in your keychain, `build-app.sh` uses it by itself, and every later build keeps the permissions you gave. A free Apple account is enough: add it in *Xcode › Settings › Accounts*, then choose *Manage Certificates › + › Apple Development*. Without a certificate, macOS asks again after every build.

### 2. Mac A: the leader

1. Turn on **System Settings › General › AirDrop & Handoff › AirPlay Receiver**.
2. Click the SyncSpeaker menu-bar icon and choose **Leader**.
3. Allow **System Audio Recording** and **Local Network** when asked. If you miss a prompt, turn it on under *Privacy & Security › Screen & System Audio Recording*, then choose **Off** and **Leader** again.

While Mac A is the leader, its other sounds are muted. Only the synced playout is audible.

### 3. Every other Mac: a follower

Choose **Follower** and allow Local Network. It finds the leader over Bonjour, and within a few seconds the menu shows the link as connected and playout as locked. The first one becomes speaker B, the next C, and so on. If several leaders are nearby, the menu asks which one to follow.

From then on the Mac follows only that leader. To pair it with another one, click **Forget** in its menu. If it keeps searching, see [Troubleshooting](#troubleshooting).

### 4. Play music

- **AirPlay:** in Apple Music on your iPhone, AirPlay to Mac A only, never to the other speakers. Sound starts about 2 seconds after you press play.
- **Web remote:** open `http://<mac-a>.local:8080` in Safari, or click **Open Web UI** in Mac A's menu. It controls Music.app on Mac A: play, pause, skip, search and playlists.
- **Console, or a TV's own apps:** see below.

#### From a console or a TV's own apps

1. Connect it to Mac A. For a console, use an HDMI capture card with a pass-through to the TV. For a TV, run its headphone output to the line in of a USB sound adapter. A TV with only an optical output also needs a small optical-to-analog converter.
2. In the remote's **Speakers** tab, pick it under **Sound from**, and allow **Microphone** on Mac A the first time. To macOS, every sound input is a microphone.
3. Turn the TV's own speakers down, unless the TV is one of your SyncSpeaker speakers.

The sound is played as soon as the speakers can: about 70 ms after it comes in on Mac A's own speakers, and about 120 ms with other Macs. Phones and tablets in a browser need about 280 ms, and TVs and Bluetooth speakers can need more, which is late for games. If it crackles, raise *Playout latency*; the setting for sound inputs is separate from the one for music. Pick **What … plays** to go back.

### 5. Add a TV, soundbar or phone (optional)

See [What can be a speaker](#what-can-be-a-speaker). TVs and Bluetooth speakers often play late. If one needs more time than the *Playout latency* setting allows, SyncSpeaker raises it for all of them by itself.

### 6. Calibrate

In a quiet room, open the remote's **Speakers** tab and tap **Calibrate**. Each Mac asks for Microphone access the first time. Every speaker connected to a Mac chirps in turn, and the music is muted meanwhile. Run it twice: the first run corrects each speaker's offset, and the second should change almost nothing.

### 7. iPhone app (optional)

The iPhone app tells the speakers where you are, so the sound stays centered on you as you move. The phone can also be a speaker itself. Without the app, set **Room › Spatial mode** to Off in the remote and sit in the middle.

Connect the iPhone by cable, turn on *Settings › Privacy & Security › Developer Mode* on it, add your Apple account in *Xcode › Settings › Accounts*, and run:

```bash
brew install xcodegen
scripts/install-phone.sh
```

With a free Apple account, Apple lets the app open for 7 days; with a paid one (Apple Developer Program), for a year. The script says until when. After that, and after updating SyncSpeaker, run it again: your rooms and settings stay. Later the iPhone only has to be on the same Wi-Fi.

Allow Camera and Local Network, and the app connects to the leader by itself. The **Room** tab works in three steps:

1. **Scan.** Sweep the phone slowly over the room, including your speakers. LiDAR iPhones draw a mesh colored by surface type (floor, wall, table, seat); other iPhones show detected planes. *Done* unlocks once ARKit has a usable map.

   Turn on **Map mode** here, or in the web remote's **Room** tab, and every speaker with a screen fills it with a tracking code, like the markers on a film set: Macs, a TV connected to one, and phones, tablets and TVs on the speaker page. Walk past each one within about 2 m, or up close for a phone, and the iPhone places it by itself. A browser or TV can't tell how large its code is, so those need a few steps to the side before they are placed. More viewpoints make every spot more exact, and a speaker you move is followed. The codes disappear when you start listening; a click, a tap or Esc closes one early.
2. **Place.** Tap whatever map mode didn't place, such as a soundbar, where you see it in the camera view. A marker drops on each spot. You can start listening once two are placed. To move one, tap its marker, then tap the right spot. For the most accurate position, hold the phone against the speaker and choose *Use phone position* from the ⋯ menu.
3. **Listen.** Walk around. Each speaker shows your distance to it plus its delay, gain and channel. Turn *Follow me* off and on to hear the difference, or use *Lock spot* to put the phone down.

The map and speaker spots are saved on the phone, so next time you can choose *Restore saved room* instead of scanning. The **Speaker** tab makes the phone a speaker, and the **Remote** tab is the web remote.

### Everyday use

Every Mac remembers its role, and Mac A remembers each speaker's settings and calibration. Open SyncSpeaker on all of them, in any order, then AirPlay to Mac A. To start it automatically, add it under *System Settings › General › Login Items*. Choose **Off** or quit to get Mac A's normal sound back.

</details>

## Troubleshooting

<details>
<summary><b>Common problems and fixes</b></summary>

<br />

| Problem | Fix |
|---|---|
| Mac A isn't in the AirPlay list | Check that AirPlay Receiver is on and set to *Anyone on the Same Network*, and that the iPhone is on the same Wi-Fi. |
| AirPlay connects but nothing plays | Confirm System Audio Recording is allowed, then choose **Off** and **Leader** again. To check capture directly, run `SyncSpeaker.app/Contents/MacOS/SyncSpeaker --capture-test 10 test.wav` while AirPlaying. It reports the peak level it heard. |
| A follower keeps searching for the leader | Allow Local Network on both Macs. If the firewall is on, allow incoming connections for SyncSpeaker on Mac A. If it is searching for the wrong Mac, click **Forget**. On your own Wi-Fi you can also type Mac A's local hostname (from *System Settings › General › Sharing*) into **Leader host** and press Return. Don't do that on public or guest Wi-Fi: the follower then uses only that address, never the direct link. |
| A follower is connected but silent, and says *waiting for the leader's clock* | This normally takes a second. If it stays that way, something blocks UDP port 47811: allow incoming connections for SyncSpeaker in Mac A's firewall. |
| "Port … is already in use" | Another SyncSpeaker leader is running on this Mac. Quit it, then choose **Leader** again. |
| The iPhone app doesn't open anymore, or says it's no longer available | Its 7 days are over. Run `scripts/install-phone.sh` again. |
| macOS asks for permissions after every update | The app was built without a certificate. See [Install](#install). |
| A Mac is listed as needing an update | It runs an older SyncSpeaker. Install the same version on every Mac. |
| A TV or soundbar isn't under *Add a speaker* | Check that it appears in *System Settings › Sound › Output* on the Mac it's connected to. |
| A console or TV isn't under *Sound from* | Check that its adapter or capture card appears in *System Settings › Sound › Input* on Mac A. The Mac's own microphone, those of Bluetooth headsets and iPhones, and combined devices from Audio MIDI Setup are left out on purpose. |
| A console shows up but stays silent | Capture cards can't record copy-protected HDMI. On a PS5, turn off *Enable HDCP* in the HDMI settings. Streaming apps stay protected, so take their sound from the TV's headphone output. |
| A phone or TV browser goes silent | Keep the speaker page open and the screen on. On an iPhone, the app's **Speaker** tab also plays while locked. |
| Voices sound late or early against the TV picture | See [Known limitations](#known-limitations). |
| On public or guest Wi-Fi | Keep Wi-Fi on and the Macs within about 10 m of each other, and leave **Leader host** empty so followers find Mac A directly. If a host is filled in, clear it and press Return. The menu then reads *connected to … (direct Wi-Fi)*. Followers move to normal Wi-Fi by themselves once the Macs can reach each other there. The web remote, the iPhone app and browser speakers still need a network that lets devices reach each other, so play from Music.app on Mac A or open the remote on Mac A itself. |
| Crackles or dropouts | In the remote's **Speakers** tab, raise *Playout latency* to 500 ms. 5 GHz Wi-Fi also helps. |
| Doubled or echoey sound | AirPlay to Mac A only, then calibrate twice. For a phone or browser, adjust its **Timing**. |
| Calibration says the chirps are too quiet | Turn the speakers up, keep them within 5 m of each other with nothing in between, and try again somewhere quieter. |
| Speaker markers no longer sit on the speakers | ARKit drifts over long sessions. In the iPhone app, use *Move speakers* (with *Map mode* on, those with a screen place themselves again) or *New scan*. |
| Map mode doesn't find a speaker | Get within 2 m, or about 60 cm for a phone, and look at its screen from the front, not from the side. Turn the brightness up and avoid reflections. For a TV or browser, also take a few steps to the side. You can always tap it instead. |
| A Mac or its TV shows no code in map mode | Install the same SyncSpeaker version on every Mac. A TV has to extend the Mac's desktop, not mirror it (*System Settings › Displays*), and be added as a speaker. |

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
$B --role leader --source "USB Audio Device"      # a sound input, by name
$B --role follower --any-leader                   # forget the saved leader and join the one nearby
$B --role follower --leader-host MacBook.local
```

A tone leader and a follower can run on the **same** Mac to exercise the full network, clock and playout path.

To give the app to others, `scripts/release.sh` makes a zip that opens on any Mac, Intel ones included, without a warning. Apple only allows that with a paid developer account; the script says what to set up.

To work on the iPhone app in Xcode, run `cd Apps/Phone && xcodegen && open SyncSpeakerPhone.xcodeproj`, and `xcodegen` again after updating, because the project file changes.

To work on the web remote, run `npm install && npm run dev` in `web/`. The Vite dev server proxies `/api` and `/ws` to a leader running on port 8080.

</details>

## Known limitations

- Total latency is AirPlay's ~2 s plus ~300 ms of playout. That's fine for music. A video playing on Mac A itself runs ~300 ms ahead of its sound; lower *Playout latency*, or use a player that can delay the picture.
- A console or a TV's own apps need a sound adapter or capture card on Mac A, play in stereo, and are heard slightly late: about 70 ms with one Mac and 120 ms with several, plus what the adapter adds.
- *Sound effects only* picks out sudden sounds, not effects as such, so a drum hit also gets through.
- While Mac A plays its own sound to the speakers, all of it goes there, including alerts. With a sound input, Mac A's own sounds play normally.
- Followers need the same SyncSpeaker version as the leader.

## Repository structure

```
.
├── Sources/
│   ├── SyncSpeaker/      the Mac app
│   │   ├── App/          menu bar, leader, follower, Music.app control
│   │   ├── Audio/        system tap, sound inputs, mic, playout engine, calibration
│   │   ├── Network/      clock sync, TCP link, Bonjour, web server
│   │   ├── Protocol/     messages shared with the iPhone app
│   │   └── Spatial/      role, delay and gain per speaker, map mode codes
│   └── CDSP/             real-time playout kernel (C)
├── Apps/
│   ├── AppIcon.icon/     app icon for both apps (open in Icon Composer)
│   ├── Mac/              Info.plist and entitlements
│   └── Phone/            iPhone app: room scan, tracking and speaker
├── web/                  browser remote (React) and speaker page
├── Tests/                unit tests
├── docs/                 setup guide
├── scripts/              build, test, release and install on the iPhone
└── assets/               README figures (make_figures.py)
```
