# Goal

Build a Delphi desktop recorder that can select an application, combine it with
a microphone on a stable timeline, record isolated tracks, route a monitor mix,
and expose independent Windows audio and media controls. Keep the building
blocks usable separately, without a UI toolkit or extra runtime libraries.

## Delivery checklist

- [x] Discover and control render sessions and capture one process tree or its complement.
- [x] Inspect and monitor devices, manage endpoint channels and recover capture.
- [x] Read/control media sessions and publish desktop player metadata and buttons.
- [x] Isolate optional Windows default, visibility and application routing policy.
- [x] Record WAV/RF64 tracks, split files and save a rolling replay.
- [x] Route and monitor mixer buses, store scenes and accept MIDI controls.
- [x] Add spectrum analysis, silence detection, a gate/expander and biquad EQ.
- [x] Provide runnable examples, portable tests and Win32/Win64 integration checks.

## Verification

The checkboxes track implementation. See [the guide](DESKTOP_AUDIO.md#verification)
for automated coverage and the separate hardware and Windows policy checks.
