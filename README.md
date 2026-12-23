# Proof for the pull requests

This branch holds the tests, results and pictures that the seven stacked pull requests point to. It shares no history with `main` and is not meant to be merged.

| Folder | Pull request branch |
|---|---|
| `1-slim-down` | `slim-down` |
| `2-more-speakers` | `more-speakers` |
| `3-light-ui` | `light-ui` |
| `4-map-mode` | `map-mode` |
| `5-map-mode-everywhere` | `map-mode-everywhere` |
| `6-sound-input` | `sound-input` |
| `7-signed-installs` | `signed-installs` |
| `tools` | The tests themselves |

Each pull request lists its claims, the code behind each one, and the file here that shows it.

## How the tests work

`tools/build.sh <checkout> <number>` makes a test build of a branch. It is the branch's own code with `tools/patch.py` applied to a copy. The patch only does this:

- What a speaker would play goes to a file, and the speaker gets silence. The tests then measure when each click came out.
- The Mac's sound and microphone are never opened. The sound comes from a tone or from a pretend HDMI capture card.
- Ports, Bonjour names and settings are its own, so an installed SyncSpeaker isn't disturbed.
- Names and addresses are made up. That is why the pictures say "Living Room Mac" and `192.168.1.20`.

`tools/all.sh <number> <test>...` then runs tests against that build, one after another. Results go to `results`, pictures to `out`. Every line that starts with `ok` is a check that passed, and `FAIL` one that didn't. The values it measured are in brackets.

| Tool | What it does |
|---|---|
| `verify.sh` | Unit tests, web build and iPhone build of any checkout |
| `compare/` | Compares `main` with `slim-down`: sound kernel, algorithms, network, web pictures |
| `map/run.sh` | Computes what an iPhone camera would see of the codes and lets the app's own code find them |
| `iphone/shoot.sh` | Pictures of the iPhone app's screens from the simulator, without a camera |
| `iphone/speaker.sh`, then `phone.mjs` | The iPhone app as a speaker in the simulator |
| `installs/` | The install and release scripts, with stand-ins for Apple's services and an iPhone |

They need macOS with Xcode, Node, XcodeGen and Google Chrome. Run timing tests one at a time on a Mac that isn't busy.

## What the tests can't show

They run on one Mac and in the simulator. Not tested: several real Macs on Wi-Fi, real TVs, soundbars and capture cards, a real iPhone's camera, and notarization by Apple. Each pull request says which of these matter for it.

## Reading the results

- `browser.txt`, "TV lines up": a value near 488 is the last click, which has no partner in the recording anymore. The check uses the middle value.
- Logs were cleaned of this Mac's name, folders and IDs with `tools/clean.sh`. Nothing else was changed in them, except that `tests.txt` keeps only the lines about tests.
