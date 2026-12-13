# GSR Replay

A small, production-ready instant replay controller for [GPU Screen Recorder](https://git.dec05eba.com/gpu-screen-recorder/about/). It provides guided onboarding, a resilient systemd user service, desktop notifications, and optional Waybar and Hyprland integration.

Omarchy 4 can consume the `status-json` command for native Quickshell integration without enabling the optional Waybar support.

## Features

- Interactive setup with automatic display and audio-source discovery
- Configurable resolution, frame rate, duration, bitrate, output directory, and RAM or disk buffering
- Optional delayed archiving from local staging to UUID-pinned external storage
- systemd user service with optional desktop-session autostart
- Safe clip saving through systemd process signaling
- Optional Waybar indicator with click controls and automatic config backups
- Optional configurable Hyprland hotkeys for toggling and saving replays
- Desktop notifications when clips are saved, recording starts or stops
- Built-in status and dependency diagnostics
- Idempotent installer and clean uninstaller

## Requirements

- Linux with systemd user services
- Bash 4.3 or newer
- [GPU Screen Recorder](https://git.dec05eba.com/gpu-screen-recorder/about/)
- FFmpeg for clip audio finalization
- `notify-send` for optional desktop notifications
- Waybar for the optional status module
- Hyprland for optional setup-managed hotkeys

On Arch Linux, install the main dependencies with:

```bash
sudo pacman -S ffmpeg gpu-screen-recorder libnotify
```

## Install

```bash
git clone https://github.com/Xclipsen/gsr-replay.git
cd gsr-replay
./install.sh
```

The installer places the CLI in `~/.local/bin`, installs a systemd user unit, and opens the onboarding wizard. Make sure `~/.local/bin` is on your `PATH`.

Run the wizard again at any time:

```bash
gsr-replay setup
```

### Arch Package

An Arch Linux package definition is included in `packaging/arch`:

```bash
git clone https://github.com/Xclipsen/gsr-replay.git
cd gsr-replay/packaging/arch
makepkg -si
gsr-replay setup
```

The package installs the CLI system-wide and provides a systemd user service. It does not enable or start recording before onboarding is completed. The `PKGBUILD` is structured for a future AUR release.

The wizard lets you select:

- The display to capture, discovered from GPU Screen Recorder
- Output resolution and frame rate
- Replay duration and video bitrate
- Desktop audio, microphone, another audio device, or no audio
- RAM or disk replay-buffer storage
- Replay output directory
- Optional archive directory and delay
- Desktop notifications and automatic startup
- Optional Waybar integration and module position
- Optional Hyprland hotkeys for toggling the buffer and saving a clip

All onboarding and CLI text is in English.

With the default desktop-audio selection, the recorder keeps desktop and
microphone audio in separate tracks without restarting when the analog output
changes. A companion service records output changes, and the save callback
mixes microphone audio only into the sections recorded while headphones were
active.

To keep applications apart, choose **Separate tracks per application** (or set
`GSR_REPLAY_AUDIO=tracks`) and name one track per source in
`GSR_REPLAY_AUDIO_TRACKS`, separated by semicolons:

```text
GSR_REPLAY_AUDIO=tracks
GSR_REPLAY_AUDIO_TRACKS=Game=app:java;Music=app:spotify;Voice chat=app:WEBRTC VoiceEngine;Voice=default_input;Other=app-inverse:java|app-inverse:spotify|app-inverse:WEBRTC VoiceEngine
```

Sources use GPU Screen Recorder's `-a` syntax (`default_output`,
`default_input`, `device:NAME`, `app:NAME`, `app-inverse:NAME`, combined with
`|`); `gsr-replay list-audio` and `gpu-screen-recorder --list-application-audio`
show what is available. Up to eight tracks are recorded. Saved clips start with
a `Mix` track of all of them, so ordinary players hear everything, followed by
each track under its name (the MP4 handler name), for editors that choose
tracks. Microphone tracks follow the headphone rule above in the mix only;
their own track keeps everything.

## Commands

```text
gsr-replay setup              Run onboarding
gsr-replay start              Start the replay buffer
gsr-replay stop               Stop the replay buffer
gsr-replay toggle             Start or stop the replay buffer
gsr-replay save               Save the selected trailing length
gsr-replay save 60            Save the last minute without clearing the buffer
gsr-replay cancel-save        Abort a pending save and stop the replay buffer
gsr-replay duration           Read the selected clip length in seconds
gsr-replay duration 60        Select one-minute clips; keep the buffer running
gsr-replay archive            Archive clips whose delay has elapsed
gsr-replay status             Show service and capture settings
gsr-replay status-json        Show machine-readable service status
gsr-replay doctor             Check the installation
gsr-replay list-monitors      List capture displays
gsr-replay list-audio         List audio sources
gsr-replay hotkeys-install    Install Hyprland hotkeys
gsr-replay hotkeys-uninstall  Remove Hyprland hotkeys
```

If `save` is called while the recorder is stopped, the service starts and asks you to try again after the buffer has collected footage.

The replay buffer defaults to ten minutes (`GSR_REPLAY_SECONDS=600`). Clip length
is a separate setting (`GSR_REPLAY_CLIP_SECONDS`) and defaults to the full buffer
for existing configurations. Changing `duration` only selects how much footage
the next save keeps; it does not restart or clear the recorder. A save can also
override the length for that clip, such as `gsr-replay save 60`.

GPU Screen Recorder 6.0.1 or newer provides `gsr-cli` in the same package. GSR Replay
uses its private IPC socket to save the last requested seconds directly, keeping
the rolling buffer and encoded video intact. Socket ownership is checked against
the managed service's main process. An older recorder can still save its full
buffer through systemd; a shortened save without IPC fails with a restart hint
instead of silently saving the wrong length.

The `status-json` response includes numeric `seconds` (buffer), `clip_seconds`,
and `fps` fields, a `saving` boolean, `monitor` and `resolution` strings, and a `starting` state for
optional desktop widgets.

On systemd 257 or newer, a companion service requests a short sleep delay and
gracefully ends the recorder before suspend or hibernation, releasing its GPU
resources. After wake, it restores a buffer that was running before sleep, or
recovers a failed buffer. This avoids keeping stale capture and encoder contexts
across a sleep cycle. The rolling buffer starts
fresh after wake; clips already saved on disk are preserved. A stopped buffer
stays stopped. The wake monitor survives recorder failures and clears the previous
start limit on wake. Transient failures are retried at 15-second intervals, with
up to ten starts in five minutes, to allow graphics devices more time to recover.
Permanent encoder incompatibilities still stop automatic retries.
Before each start, the service waits for logind to finish sleep and for the
configured capture display and DRM device to be available. Each preparation
attempt is bounded; an unavailable device is retried without running encoder
fallback probes against a sleeping GPU. Portal and X11 window capture keep their
respective device requirements.

Monitor power saving (DPMS) does not trigger a system wake event. If the recorder
reports that its DRM capture frames disappeared, GSR Replay now requests a
restart of that same managed recorder. Startup waits for the selected DRM output
to be enabled and powered on where the driver exposes those attributes. The
recorder remains systemd's main process, so save and stop signals still target it
directly. Recovery preserves saved clips, starts a fresh rolling buffer, and does
not reactivate a buffer that was explicitly stopped.

The recorder has no separate save-cancellation command. `cancel-save` stops the
managed replay service and force terminates it after a short grace period if it
is stuck. Saved videos and interrupted audio recovery files remain intact. A
completed save is a no-op; it does not stop recording.
Cancellation rejects concurrent saves and rechecks the recorder's process ID
before force termination. Cancelled audio recovery files remain available for
repair without keeping the saving indicator active.

Recorder IPC save requests have a 30-second timeout. A timed-out request stays
pending because the recorder may still finish it; use `cancel-save` to stop it.
Saves during startup or shutdown are rejected, and rapid saves cannot overwrite
an existing clip with the recorder's same-second filename.

When FFmpeg requires a newer NVENC API than the installed NVIDIA driver provides,
GSR Replay selects H.264 CPU encoding rather than the unstable Vulkan fallback.
This can increase CPU use. NVENC is probed again on subsequent starts and is used
automatically once the installed combination supports it.
An optional standalone recorder with a compatible FFmpeg build can restore GPU
encoding while keeping the installed driver. Its own advertised H.264 capability
is used rather than probing the unrelated system FFmpeg; see configuration below.

## Waybar

During onboarding, choose **Install the Waybar status module**. The installer:

1. Creates `~/.config/gsr-replay/waybar.jsonc`.
2. Adds it through Waybar's supported `include` option.
3. Adds `custom/gsr-replay` to the selected left, center, or right module list. On the right, it is placed directly after `group/tray-expander` when that module exists. For safety, the selected list must use Waybar's usual multiline JSONC format.
4. Adds a small style block to the selected stylesheet.
5. Creates timestamped backups before changing either Waybar file.

Indicator controls:

- Left-click: save a replay clip
- Right-click: start or stop the replay buffer
- Red dot: active
- Gray dot: inactive
- Amber dot: service failed

Manual integration commands are also available:

```bash
gsr-replay waybar-install ~/.config/waybar/config.jsonc ~/.config/waybar/style.css right
gsr-replay waybar-uninstall
```

## Hyprland Hotkeys

During onboarding, choose **Install configurable Hyprland hotkeys**. The default bindings are:

- `SUPER ALT + R`: start or stop the replay buffer
- `SUPER ALT + C`: save a replay clip

The wizard lets you replace both bindings. It creates `~/.config/gsr-replay/hyprland.conf` and adds one managed `source` block to your Hyprland config. Each generated binding includes a matching `unbind`, so the selected key reliably invokes GSR Replay. Removing the integration removes both the binding and its `unbind`, restoring any earlier binding from the rest of your Hyprland configuration.

Manual integration commands are also available:

```bash
gsr-replay hotkeys-install ~/.config/hypr/hyprland.conf "SUPER ALT, R" "SUPER ALT, C"
gsr-replay hotkeys-uninstall
```

## Configuration

Configuration is stored in:

```text
~/.config/gsr-replay/config
```

The generated file is a private key/value data file and must not be sourced as shell code. Prefer `gsr-replay setup` over manual edits because the wizard validates every setting.

The default recorder is `gpu-screen-recorder` from `PATH`. To select a compatible
standalone build explicitly, set both `GSR_REPLAY_RECORDER` to its canonical
absolute executable path and `GSR_REPLAY_RECORDER_SHA256` to its SHA-256 digest.
Both settings are preserved by setup. Custom executables must be regular files
owned by the current user or root, without symlinks or special permission bits;
neither the file nor its containing directory may be writable by other users.
Their checksum is checked before execution, including diagnostics and device
listing. Keep an alternate KMS helper outside that directory so the recorder
continues to use the installed helper through `PATH`. Installing or downloading
an alternate recorder remains an explicit user action.

Replay videos default to `~/Videos/replay`. The uninstaller never removes replay videos.
The setup wizard can keep newly saved clips in that local staging directory and
move them to a separate archive after a configurable delay. A persistent user
timer retries every minute. The archive directory must already exist on its
mounted filesystem during setup; its filesystem UUID is then pinned. If that
filesystem is unavailable later, the job refuses to create the archive path on
the system disk and leaves the clips in staging until the configured filesystem
returns.
Archive runs are serialized with save callbacks. Each clip is copied to a
temporary file, compared with the staging copy, flushed to storage, and only
then published and removed from staging. A per-clip transaction marker records
the chosen collision-safe destination. Interrupted copies are cleaned up on the
next run, while a destination that was already published by that transaction is
reused without confusing a separate, legitimately identical clip for a retry.
A restart does not lose the queue: due `.mp4` files still present in staging are
discovered by the timer.
If audio finalization is interrupted, its recovery marker and original clip stay
in staging. The archive job retries finalization before moving that clip, even
if the current audio configuration has since changed. Recovery markers are tied
to the exact staged file, and delayed callbacks cannot consume the timestamp of
a newer save. Only one save request can be pending at a time.
When `GSR_REPLAY_REQUIRED_FS_UUID` is set by an integration, recording and
saving fail closed unless that exact filesystem is mounted below the output
directory. This prevents an unavailable external drive from redirecting clips
onto the system disk.

## Troubleshooting

Run:

```bash
gsr-replay doctor
journalctl --user -u gsr-replay.service -n 100 --no-pager
journalctl --user -u gsr-replay-resume-monitor.service -n 50 --no-pager
```

If a configured monitor is disconnected, rerun `gsr-replay setup` and select an available display or the desktop portal.

If `doctor` reports an inactive resume monitor, run `gsr-replay restart` after
installing the current service files. If the journal reports missing graphics
devices after wake, the buffer cannot record until the graphics driver and display
are available again; restarting the recorder alone cannot repair a missing device.

If the output directory is a symlink to an unmounted drive, the service exits without creating a directory in the symlink's place. Mount the drive and start the service again.

On NVIDIA systems, the default recorder performs a short in-memory H.264 probe.
If an FFmpeg update requires a newer NVENC API than the installed driver provides,
GSR Replay uses H.264 CPU encoding. Other NVENC failures can still try Vulkan
before CPU encoding. The selected fallback is written to the user-service
journal. If none of those encoders is usable, the service stops with a permanent
error instead of entering a restart loop. An explicitly selected recorder that
advertises native H.264 uses that backend directly; its capability probe is
bounded and failures stop startup.

## Uninstall

```bash
./uninstall.sh
```

This removes the CLI, service, Waybar integration, and Hyprland hotkeys while preserving configuration and replay videos. To also remove the configuration:

```bash
./uninstall.sh --purge
```

## Development

```bash
shellcheck bin/* install.sh uninstall.sh tests/run.sh
bash tests/run.sh
systemd-analyze --user verify systemd/*.service systemd/*.timer
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the complete development and packaging checks. Release changes are tracked in [CHANGELOG.md](CHANGELOG.md).

## License

MIT. GPU Screen Recorder is a separate project licensed under GPL-3.0-only.
