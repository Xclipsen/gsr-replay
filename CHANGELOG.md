# Changelog

All notable changes to this project are documented here.

## Unreleased

- Record separate, named audio tracks per application or device (`GSR_REPLAY_AUDIO=tracks`), with a mix of all tracks first in every saved clip.
- Support explicitly selected, SHA-256-pinned standalone recorders and use their own NVENC capabilities independently of system FFmpeg.
- Bound save IPC requests, retain timed-out requests for cancellation, reject saves during service transitions, and prevent same-second clip overwrites.
- Serialize cancellation, recheck the target process before force termination, and stop cancelled recovery files from keeping the saving indicator active.
- Abort pending saves through the validated recorder service, with a short force-stop fallback for hangs, preserving existing clips and audio recovery files.
- Bypass Vulkan and use H.264 CPU encoding when FFmpeg requires an unsupported NVIDIA NVENC API.

- Keep a ten-minute buffer by default and select saved clip length independently, using process-validated recorder IPC without clearing the buffer.
- Add structured clip and capture fields, a starting state, and start/stop notifications for optional desktop widgets.
- Recover a recorder left running without DRM capture after monitor power saving, and wait for the selected output's scanout and DPMS state before restarting capture.
- Release recorder GPU resources before sleep under a logind delay inhibitor, then restore the previously running buffer after wake.
- Wait for sleep completion, the capture device, and the configured display before starting the recorder or probing encoder fallbacks.
- Rebuild active replay buffers after system resume to recover recorders that stop capturing and saving after suspend (systemd 257 or newer).
- Keep wake recovery available after recorder failures, reset exhausted start limits on wake or explicit restart, and allow slower graphics-device recovery without reactivating intentionally stopped buffers.
- Report unsupported or inactive wake recovery in diagnostics and include both resume service variants in source archives.
- Validate effective service paths before uninstalling, stop active archive and monitor jobs, and preserve installation files when stopping fails.
- Reduce status polling overhead by skipping unused video-directory discovery and JSON-escaping subprocesses.
- Read media stream counts and duration together to halve FFprobe launches during audio finalization while preserving source and output validation.
- Recover already-published archive transactions without copying the entire clip again, retaining content, source-identity, and filesystem checks before removing staging data.
- Show the Waybar replay state as a red or gray dot and place it after the tray expander when available.
- Add setup-managed, configurable Hyprland hotkeys for toggling and saving replays.
- Capture desktop and microphone audio separately and mix the microphone only during headphone-active replay sections.
- Track audio output changes with an event-driven systemd companion service.
- Add optional delayed clip archiving from local staging to UUID-validated external storage.
- Add archive destination and delay configuration to the setup wizard.
- Make archiving restart-safe with verified, synchronized temporary copies and explicit per-clip transaction recovery.
- Preserve and retry clips after interrupted audio finalization or archive copies.
- Bind audio recovery state to the staged file and prevent delayed callbacks from consuming newer save requests.
- Serialize save callbacks with archive runs and reject overlapping save requests.
- Validate media streams and both staging and archive filesystems while continuing past per-file failures.
- Pin archive storage during setup and fail closed instead of creating an external-drive path on the system disk.
- Extend diagnostics to cover the archive timer, archive storage, and recovery dependencies.
- Reject shadowed auxiliary systemd units, unsafe state-file symlinks, and archive path control bytes.
- Keep Arch package metadata aligned with the FFmpeg runtime dependency.
- Probe NVIDIA H.264 encoding at startup and fall back from NVENC to Vulkan GPU encoding, then CPU encoding, when an FFmpeg update raises the required NVENC API.
- Prevent permanent encoder incompatibilities from entering a systemd restart loop.

## 1.1.0 - 2026-07-22

- Distinguish the replay buffer from ordinary GPU Screen Recorder processes.
- Detect user systemd units that shadow the packaged service.
- Add a desktop-neutral JSON status command for Quickshell integrations.
- Make Waybar reload feature detection compatible with Omarchy 4.
- Add package-time syntax, ShellCheck, and behavior tests.
- Validate optional replay filesystem UUIDs before recording or saving.
- Reject service drop-ins and JSON-breaking configuration control bytes.
- Treat validated numeric settings as decimal even with leading zeroes.

## 1.0.0 - 2026-07-22

- Add interactive English onboarding with display and audio discovery.
- Add configurable replay duration, quality, storage, and output settings.
- Add a hardened systemd user service and desktop notifications.
- Add safe, optional Waybar integration with click controls and backups.
- Add status, diagnostics, and replay management commands.
- Add an Arch Linux package and release-ready PKGBUILD.
- Add automated ShellCheck, integration, and packaging tests.
