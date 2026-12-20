# Desktop audio guide

## Select a source

| To work with | Select by | Use |
|---|---|---|
| A microphone or everything on one speaker | Endpoint ID | `TAudioInputWASAPI` |
| Audio from an application and its children | Root PID, window PID or executable name | `TAudioInputProcess` |
| A slider in Windows Volume Mixer | Endpoint and session instance | `TAudioSession` |
| A media player and its current track | Windows media session | `TAudioMediaSessionManager` |

A browser can have many render sessions. Capturing a helper PID can omit sibling
processes. Picking the browser root includes its children, potentially several
tabs. Windows media sessions identify their source with an app ID and can exist
while the player is paused. They have no guaranteed one-to-one mapping to audio
sessions.

### Capture and volume

```pascal
Source:=TAudioInputProcess.Create;
try
  Source.ProcessId:=TAudioInputProcess.WindowProcess(PlayerWindow);
  Source.Mode:=apmIncludeProcessTree;
  Source.OnData:=HandleData;
  Source.Open;
  Source.Start;
  // Keep the source alive until recording ends.
finally
  Source.Free;
end;
```

Alternatively set `Executable` to an exact basename such as `vlc.exe`. The resolver
collapses same-name descendants, rejects ambiguous roots, and repeats lookup on
each open. Set only one of `ProcessId` and `Executable`. The virtual capture device
has no physical endpoint selection. The requested format is 48 kHz stereo Float32.
Use `TAudioInputProcess.Supported` for the OS build check and handle open errors
separately. There is no fallback to unrestricted desktop capture. Windows can
supply silence while the target has no rendering streams. See Microsoft's
[process loopback sample](https://learn.microsoft.com/en-us/samples/microsoft/windows-classic-samples/applicationloopbackaudio-sample/).

`OnData`, `OnProcessExit` and `OnError` run on the capture thread. Keep callbacks
short. Copy packet data before returning if it will be used later. Stop, close
and free the source on the opening thread, outside these callbacks.

```pascal
for S in TAudioSession.Enumerate do
  if (S.ProcessId = Pid) and S.CanControl and not S.MultiProcess then
    TAudioSession.SetVolume(S, 0.25);
```

`TAudioSession.SetMute('vlc.exe', True)` targets all matching controllable render
sessions and returns the count changed. Name-based writes skip system sounds,
multi-process and expired sessions. They can partially succeed if a session
disappears during the operation. Read `Peak` as a linear scalar, with -1 meaning
unavailable. `IconPath` and `DisplayName` contain the raw session values and can be
empty. [ListSessions](Examples/ListSessions.dpr) inspects sessions.
[SessionVolume](Examples/SessionVolume.dpr) changes them.

Call `TAudioSessionMonitor.Poll` on a timer for creation, removal, state and
volume/mute events. The first snapshot reports existing sessions as created.
Polling can miss changes that occur entirely between samples.

## Devices and recovery

Use `TAudioEndpoint` for one-shot master volume and mute by friendly name.
For extended controls open `TAudioDevice.Create(Id)` on an active endpoint.
`Levels` includes master/channel levels, dB limits, hardware flags, steps and peak.
`SetChannel` takes a zero-based channel and a scalar from 0 to 1.
`ReadFormat` loads the device mix format, channel mask and engine periods.
`SupportsPCM` checks an exact shared-mode WAVEFORMATEX candidate. Driver support for
other channel masks or extensible formats can differ. `DefaultId` accepts
`arConsole`, `arMultimedia` or `arCommunications` for either flow.

`TAudioDeviceMonitor.Start` subscribes to endpoint and volume changes and reads
the initial snapshot. Call `WaitForChange(TimeoutMs)` on the same thread to
dispatch coalesced changes. Use 0 for a nonblocking check. Calling `Poll` directly
also works without subscriptions. A periodic poll refreshes peaks and catches
changes on devices without level notifications. COM callbacks only signal a
wake-up. Application handlers run on the caller's thread. Destroy the monitor
on the thread that started it.

`TAudioRecovery.Create(Source, Bridge)` borrows a stopped WASAPI input and an
optional `TAudioMonitor`. It takes over the error callback and, with a bridge,
the data callback. Call `Start` once, then `Poll` regularly on the same control
thread. Inspect `Connected` and `LastError`. The default retry interval is 1000 ms.
The first successful connection and subsequent reconnections fire
`OnDeviceRestored`. Use `AutoReconnect := False` for immediate open errors.
A default endpoint follows the multimedia role unless `FollowDefaultDevice` is
disabled. A selected ID is retried as-is. Reconnecting an application by name
allows waiting for launch and restart. PID targets stop on exit to avoid PID reuse.
Free the controller before freeing its source and bridge.

## Mix, record and monitor

[CaptureApplication](Examples/CaptureApplication.dpr) wires two independent
inputs to a stereo mixer. Each bridge gets the same monotonic origin. It
converts PCM, aligns timestamps with `TAudioClockSync`, resamples to the mixer
rate if needed and writes absolute frame positions. Recovery prepares a new
bridge clock after reopening. Keep rendering while a source is absent so the
mixer emits silence for those ranges. The example uses a 100 ms delay and
10 ms blocks. Account for `Mixer.Latency` when adding look-ahead filters.

```pascal
Router:=TAudioRouter.Create(Mixer);
try
  Router.Connect(0, MixFile);
  Router.Connect(1, Headphones);
  Router.Connect(1, Replay);
  Router.Render(Position, 480);
finally
  Router.Free;
end;
```

The router borrows all objects. Open matching Float32 outputs first. Multiple
sinks can share a bus. Each render mixes once and writes each destination in
order. File writes and blocking outputs can stall the mixing thread. A nonblocking
output can drop the unwritten tail, counted in `DroppedOutputFrames`. Outputs
have independent clocks. The router does not drift-correct output devices.
[MonitorInput](Examples/MonitorInput.dpr) demonstrates paced monitoring at
reduced gain. Use headphones and a separate output from the source. Avoid
monitoring an application tree that includes the monitor itself.

- `TAudioRecorder.Create(Path, Rate, Channels, SplitFrames, ForceRF64)` writes
  interleaved Float32. Use one writer per track. A zero split interval keeps
  one file. Later parts use `.0002.wav`, `.0003.wav` and so on. The header is
  finalized on close, promoting to RF64 when the RIFF size would overflow.
- `TAudioTriggeredRecorder` opens numbered clips on sound and closes them after
  the hold interval. Both recorder classes create or truncate their output
  paths. Pick a fresh base name and call `Close` to surface write failures.
- `TAudioReplayBuffer.Create(Rate, Channels, CapacityFrames)` keeps the latest
  frames. Use `Snapshot` to copy in time order or `Save` to write a WAV. Copying
  holds the ring lock, disk I/O happens after releasing it.
- `TAudioScene.Save(Mixer, Path, Devices)` and `Load` preserve ordered input
  names, balance law, gain, active gain, mute, balance, sends and an optional
  application-owned list of device selections. Restore into the same stopped
  mixer layout. Reopen devices yourself. Filters and live operating system
  settings are outside the file format.

## Media controls

Build [NowPlaying](Examples/NowPlaying.dpr) to list players. Instantiate
`TAudioMediaSessionManager`, call `Start`, then `Poll` periodically. Check
`CurrentSession.Available` before using it. `Sessions` holds all published
players. Snapshot events cover the list, current player, metadata, playback
and timeline. Read `PositionUs` between polls for monotonic interpolation.
`Artwork` retrieves encoded image bytes on demand with a 32 MiB limit.

```pascal
Session:=Manager.CurrentSession;
if Session.Available and (mcSeek in Session.Commands) then
  Accepted:=Session.SeekUs(30000000);
```

Use `PlayPause`, `Previous`, `Next` or `Execute`. Values are microseconds for seek,
a multiplier for speed, 0/1 for shuffle, and 0/1/2 for repeat off/track/list.
Unsupported commands return false. WinRT errors raise exceptions. Calls wait
up to five seconds per asynchronous operation. Run the manager on a dedicated
control thread where waits are acceptable. Release session snapshots before
destroying the manager. Windows 10 version 1809 introduced the
[media session manager](https://learn.microsoft.com/en-us/uwp/api/windows.media.control.globalsystemmediatransportcontrolssessionmanager).
Packaged apps should check the `globalMediaControl` capability.

For your own desktop player create `TAudioMediaPublisher.Create(PlayerWindow)`
on the window thread. Call `Publish(Title, Artist, AlbumArtist, Playing)` on a
track change and `SetPlaying` for pause/resume. Drain `ReadButton` from the
message loop and apply the requested player actions. The queue holds 32 buttons.
Destroy the publisher before destroying the window. See the
[media round-trip test](Tests/AudioMediaSmoke.dpr).

## Routing policy, MIDI and DSP

`TAudio.Policy` uses undocumented Windows interfaces. Its calls can fail on
different Windows builds. `SetDefault` changes the selected role for an endpoint.
`SetEnabled` changes endpoint visibility in sound settings, independently of
Device Manager. `GetRoute` and `SetRoute` target a running process with a live
audio session, a flow and a role. Pass an empty endpoint ID to clear that
preference. Console and multimedia are separate roles. These changes persist
and may require restarting a stream. Inspect and save prior values before
changing them. No policy changes occur on ordinary input or output open.
The [EarTrumpet interface declarations](https://github.com/File-New-Project/EarTrumpet/tree/master/EarTrumpet/Interop/MMDeviceAPI)
document the interface variants used here.

`TAudioMidi.Names` lists WinMM inputs. Call `Open(Index)` on a thread with a
message pump. `BindGain(0, 7, Input)` maps MIDI channel 1, controller 7 to
linear gain. Channels are zero-based. Use `OnControl` for other CC mappings.
Unbind with nil before freeing an input.

Add `TAudioEqualizer.Create(eqPeak, 1500, 3, 1)` to an input for a +3 dB band.
Chain bands for low/high pass or shelves. `TAudioGate` accepts a sidechain.
Set `Ratio` to 0 for gating or greater than 1 for downward expansion.
`TAudioSilence` reports sound and silence transitions.
`TAudioSpectrum.Analyze` expects exactly the configured power-of-two frame
count and a zero-based channel. `Bins` and `BandPeak` are linear peak amplitudes.

## Verification

From WSL, run the following for Win64 and repeat with Win32.

```bash
for test in AudioFeaturesSmoke AudioWindowsSmoke AudioMediaSmoke; do
  ./build.sh "Tests/$test.dpr" Win64 && "./Bin/win64/$test.exe"
done
```

The portable suite checks file layout, split and trigger boundaries, replay,
scenes, routing, timestamp alignment, format changes and DSP. To run it on Linux
with Free Pascal, use the following commands.

```bash
mkdir -p Bin/fpc
fpc -B -Cr -Co -FuSource -FUBin/fpc -FEBin/fpc Tests/AudioFeaturesSmoke.dpr
Bin/fpc/AudioFeaturesSmoke
```

The Windows suite requires a working default render device. It uses silence
from its own process, reads its route, checks notification registration and
simulates disconnects and MIDI messages. The media suite temporarily publishes
its own test player and sends a play command only to that player.

Hardware qualification is separate. Check unplug/replug with an actual device,
application isolation with two distinct signals, MIDI input with a controller,
and policy writes on a machine where persistent routing changes are appropriate.
