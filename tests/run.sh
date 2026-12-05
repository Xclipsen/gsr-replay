#!/usr/bin/env bash
set -uo pipefail

LC_ALL=C
export LC_ALL

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
CLI="$ROOT_DIR/bin/gsr-replay"
CALLBACK="$ROOT_DIR/bin/gsr-replay-callback"
INSTALLER="$ROOT_DIR/install.sh"
UNINSTALLER="$ROOT_DIR/uninstall.sh"
BASH_BIN="$(command -v bash)"
ORIGINAL_PATH="${PATH:-/usr/bin:/bin}"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/gsr-replay-tests.XXXXXX")"

readonly SCRIPT_DIR ROOT_DIR CLI CALLBACK INSTALLER UNINSTALLER BASH_BIN ORIGINAL_PATH TMP_ROOT

CASE_DIR=
FAKE_BIN=
CAPTURE_OUTPUT=
CAPTURE_STATUS=0
OCCURRENCES=0
JSON_REST=
TEST_NUMBER=0
PASSED=0
FAILED=0

cleanup() {
  rm -rf -- "$TMP_ROOT"
}
trap cleanup EXIT

fail() {
  printf '    %s\n' "$*" >&2
  exit 1
}

assert_eq() {
  local expected="$1" actual="$2" message="$3"
  if [[ "$actual" != "$expected" ]]; then
    printf '    %s\n' "$message" >&2
    printf '      expected: %q\n' "$expected" >&2
    printf '      actual:   %q\n' "$actual" >&2
    exit 1
  fi
}

assert_contains() {
  local text="$1" expected="$2" message="$3"
  [[ "$text" == *"$expected"* ]] || fail "$message (missing: $expected)"
}

assert_not_contains() {
  local text="$1" unexpected="$2" message="$3"
  [[ "$text" != *"$unexpected"* ]] || fail "$message (found: $unexpected)"
}

assert_file_contains() {
  local path="$1" expected="$2" message="$3" content
  [[ -f "$path" ]] || fail "$message (file does not exist: $path)"
  content="$(<"$path")"
  assert_contains "$content" "$expected" "$message"
}

assert_files_equal() {
  local expected_path="$1" actual_path="$2" message="$3"
  [[ -f "$expected_path" ]] || fail "$message (file does not exist: $expected_path)"
  [[ -f "$actual_path" ]] || fail "$message (file does not exist: $actual_path)"
  cmp -s "$expected_path" "$actual_path" || fail "$message"
}

count_occurrences() {
  local text="$1" needle="$2" count=0
  [[ -n "$needle" ]] || fail "count_occurrences requires a non-empty needle"
  while [[ "$text" == *"$needle"* ]]; do
    text="${text#*"$needle"}"
    ((count += 1))
  done
  OCCURRENCES="$count"
}

run_capture() {
  local output_file="$CASE_DIR/captured-output"
  "$@" >"$output_file" 2>&1
  CAPTURE_STATUS=$?
  CAPTURE_OUTPUT="$(<"$output_file")"
}

setup_case() {
  CASE_DIR="$(mktemp -d "$TMP_ROOT/case.XXXXXX")" || fail "could not create test directory"
  HOME="$CASE_DIR/home"
  XDG_CONFIG_HOME="$CASE_DIR/xdg-config"
  FAKE_BIN="$CASE_DIR/fake-bin"
  PATH="$FAKE_BIN:$ORIGINAL_PATH"
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$FAKE_BIN" || fail "could not initialize test directory"
  cat >"$FAKE_BIN/omarchy" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$FAKE_BIN/omarchy" || fail "could not create fake omarchy"
  cat >"$FAKE_BIN/omarchy-restart-waybar" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$FAKE_BIN/omarchy-restart-waybar" || fail "could not create fake Waybar restart helper"
  make_fake_gsr_cli
  make_fake_pactl
  make_fake_systemd_inhibit
  export HOME XDG_CONFIG_HOME PATH
  unset FAKE_GSR_LOG FAKE_GSR_VENDOR FAKE_GSR_CODECS FAKE_GSR_INFO_STATUS
  unset FAKE_GSR_CLI_LOG FAKE_GSR_CLI_FAIL
  unset FAKE_NVENC_API_ERROR FAKE_CANCEL_HANG
  unset FAKE_MAINPID_CHANGE
  unset FAKE_ENCODER_LOG FAKE_FFMPEG_NVENC_STATUS FAKE_FFMPEG_VULKAN_STATUS
  unset FAKE_NOTIFY_LOG FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE FAKE_SYSTEMCTL_FRAGMENT FAKE_SYSTEMCTL_DROPINS FAKE_SYSTEMCTL_KILL_FAIL
  unset FAKE_AUDIO_MONITOR_FRAGMENT FAKE_AUDIO_MONITOR_DROPINS FAKE_ARCHIVE_SERVICE_FRAGMENT FAKE_ARCHIVE_SERVICE_DROPINS
  unset FAKE_RESUME_MONITOR_FRAGMENT FAKE_RESUME_MONITOR_DROPINS FAKE_BUSCTL_EVENTS FAKE_BUSCTL_LOG
  unset FAKE_BUSCTL_WAIT_SUPPORTED FAKE_SYSTEMCTL_RESET_FAIL FAKE_RESUME_MONITOR_STATE
  unset FAKE_SYSTEMCTL_STOP_FAIL FAKE_SYSTEMCTL_ACTION_FAIL
  unset FAKE_SYSTEMCTL_STATE_FILE FAKE_SYSTEMCTL_SLEEP_KILL_FAIL FAKE_INHIBIT_LOG FAKE_INHIBIT_FAIL
  unset FAKE_BUSCTL_SLEEP_STATE FAKE_BUSCTL_SLEEP_STATE_FILE FAKE_BUSCTL_PROPERTY_FAIL
  unset FAKE_CAPTURE_INFO_FILE FAKE_CAPTURE_SLEEP_LOG FAKE_CAPTURE_READY_AFTER FAKE_CAPTURE_READY_INFO
  unset FAKE_CAPTURE_PROBE_LOG
  unset FAKE_NVIDIA_RESUME_STATE_FILE
  unset FAKE_SYSTEMCTL_MAIN_PID FAKE_SYSTEMCTL_RESTART_FAIL
  unset FAKE_ARCHIVE_TIMER_FRAGMENT FAKE_ARCHIVE_TIMER_DROPINS
  unset FAKE_PACTL_DEFAULT_SINK FAKE_PACTL_PORT FAKE_FFMPEG_LOG FAKE_FFMPEG_FAIL FAKE_FFPROBE_AUDIO_STREAMS
  unset FAKE_FFPROBE_VIDEO_STREAMS FAKE_FFPROBE_NO_VIDEO_FILE
  unset FAKE_FFPROBE_LOG FAKE_FFPROBE_FAIL_FILE FAKE_FFPROBE_DURATION FAKE_FFPROBE_TEMP_AUDIO_STREAMS
  unset FAKE_FINDMNT_UUID FAKE_FINDMNT_SOURCE_PREFIX FAKE_FINDMNT_SOURCE_UUID FAKE_FINDMNT_ARCHIVE_PREFIX FAKE_FINDMNT_ARCHIVE_UUID
  unset FAKE_ARCHIVE_RECOVERED_SOURCE FAKE_ARCHIVE_REAL_CP
  unset FAKE_HYPR_STATE FAKE_HYPR_ERRORS_BEFORE FAKE_HYPR_ERRORS_AFTER HYPRLAND_INSTANCE_SIGNATURE
}

make_fake_systemctl() {
  cat >"$FAKE_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
set -u

if [[ -n "${FAKE_SYSTEMCTL_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$FAKE_SYSTEMCTL_LOG"
fi

if [[ "$*" == "--user is-active --quiet gsr-replay.service" ]]; then
  [[ "${FAKE_SYSTEMCTL_STATE:-inactive}" == "active" ]]
  exit
fi
if [[ "$*" == "--user is-failed --quiet gsr-replay.service" ]]; then
  [[ "${FAKE_SYSTEMCTL_STATE:-inactive}" == "failed" ]]
  exit
fi
if [[ "$*" == "--user show gsr-replay.service --property=MainPID --value" ]]; then
  if [[ "${FAKE_MAINPID_CHANGE:-false}" == true && "$(<"${FAKE_SYSTEMCTL_STATE_FILE:?}")" == deactivating ]]; then
    printf '456\n'
    exit 0
  fi
  printf '%s\n' "${FAKE_SYSTEMCTL_MAIN_PID:-123}"
  exit 0
fi
if [[ "$*" == "--user --no-block stop gsr-replay.service" ]]; then
  [[ -z "${FAKE_SYSTEMCTL_ACTION_FAIL:-}" ]] || exit 1
  if [[ "${FAKE_CANCEL_HANG:-false}" == true ]]; then
    printf 'deactivating\n' >"${FAKE_SYSTEMCTL_STATE_FILE:?}"
  else
    printf 'inactive\n' >"${FAKE_SYSTEMCTL_STATE_FILE:?}"
  fi
  exit 0
fi
if [[ "$*" == "--user kill --kill-whom=all --signal=SIGKILL gsr-replay.service" ]]; then
  printf 'inactive\n' >"${FAKE_SYSTEMCTL_STATE_FILE:?}"
  exit 0
fi
if [[ "$*" == "--user --no-block --job-mode=fail try-restart gsr-replay.service" ]]; then
  [[ "${FAKE_SYSTEMCTL_RESTART_FAIL:-false}" != true ]]
  exit
fi
if [[ "$*" == "--system show nvidia-resume.service --property=ActiveState --value" ]]; then
  if [[ -n "${FAKE_NVIDIA_RESUME_STATE_FILE:-}" ]]; then
    cat "$FAKE_NVIDIA_RESUME_STATE_FILE"
  else
    printf 'inactive\n'
  fi
  exit 0
fi
if [[ "$*" == "--user show gsr-replay.service --property=ActiveState --value" ]]; then
  if [[ -n "${FAKE_SYSTEMCTL_STATE_FILE:-}" ]]; then
    cat "$FAKE_SYSTEMCTL_STATE_FILE"
    exit 0
  fi
  [[ "${FAKE_SYSTEMCTL_STATE:-inactive}" != unavailable ]] || exit 1
  printf '%s\n' "${FAKE_SYSTEMCTL_STATE:-inactive}"
  exit 0
fi
if [[ "$*" == "--user kill --kill-whom=main --signal=SIGINT gsr-replay.service" ]]; then
  [[ "${FAKE_SYSTEMCTL_SLEEP_KILL_FAIL:-false}" != true ]] || exit 1
  [[ -z "${FAKE_SYSTEMCTL_STATE_FILE:-}" ]] || printf 'inactive\n' >"$FAKE_SYSTEMCTL_STATE_FILE"
  [[ -z "${FAKE_INHIBIT_LOG:-}" ]] || printf 'recorder-stopped\n' >>"$FAKE_INHIBIT_LOG"
  exit 0
fi
if [[ "$*" == "--user reset-failed gsr-replay.service" ]]; then
  [[ "${FAKE_SYSTEMCTL_RESET_FAIL:-false}" != true ]]
  exit
fi
if [[ "$*" == "--user stop gsr-replay-archive.service" && "${FAKE_SYSTEMCTL_STOP_FAIL:-false}" == true ]]; then
  exit 1
fi
if [[ "$*" == "--user is-active --quiet gsr-replay-resume-monitor.service" ]]; then
  [[ "${FAKE_RESUME_MONITOR_STATE:-active}" == active ]]
  exit
fi
if [[ "$*" == "--user show gsr-replay.service --property=FragmentPath --value" ]]; then
  printf '%s\n' "${FAKE_SYSTEMCTL_FRAGMENT:-}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay.service --property=DropInPaths --value" ]]; then
  printf '%s\n' "${FAKE_SYSTEMCTL_DROPINS:-}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-audio-monitor.service --property=FragmentPath --value" ]]; then
  printf '%s\n' "${FAKE_AUDIO_MONITOR_FRAGMENT:-$XDG_CONFIG_HOME/systemd/user/gsr-replay-audio-monitor.service}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-audio-monitor.service --property=DropInPaths --value" ]]; then
  printf '%s\n' "${FAKE_AUDIO_MONITOR_DROPINS:-}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-resume-monitor.service --property=FragmentPath --value" ]]; then
  printf '%s\n' "${FAKE_RESUME_MONITOR_FRAGMENT:-$XDG_CONFIG_HOME/systemd/user/gsr-replay-resume-monitor.service}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-resume-monitor.service --property=DropInPaths --value" ]]; then
  printf '%s\n' "${FAKE_RESUME_MONITOR_DROPINS:-}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-archive.service --property=FragmentPath --value" ]]; then
  printf '%s\n' "${FAKE_ARCHIVE_SERVICE_FRAGMENT:-$XDG_CONFIG_HOME/systemd/user/gsr-replay-archive.service}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-archive.service --property=DropInPaths --value" ]]; then
  printf '%s\n' "${FAKE_ARCHIVE_SERVICE_DROPINS:-}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-archive.timer --property=FragmentPath --value" ]]; then
  printf '%s\n' "${FAKE_ARCHIVE_TIMER_FRAGMENT:-$XDG_CONFIG_HOME/systemd/user/gsr-replay-archive.timer}"
  exit 0
fi
if [[ "$*" == "--user show gsr-replay-archive.timer --property=DropInPaths --value" ]]; then
  printf '%s\n' "${FAKE_ARCHIVE_TIMER_DROPINS:-}"
  exit 0
fi
if [[ "$*" == "--user kill --kill-whom=main --signal=SIGUSR1 gsr-replay.service" && "${FAKE_SYSTEMCTL_KILL_FAIL:-false}" == "true" ]]; then
  exit 1
fi
if [[ -n "${FAKE_SYSTEMCTL_ACTION_FAIL:-}" && "$*" == "--user $FAKE_SYSTEMCTL_ACTION_FAIL gsr-replay.service" ]]; then
  exit 1
fi
exit 0
EOF
  chmod +x "$FAKE_BIN/systemctl" || fail "could not create fake systemctl"
}

make_fake_gsr_cli() {
  cat >"$FAKE_BIN/gsr-cli" <<'EOF'
#!/usr/bin/env bash
set -u
[[ -z "${FAKE_GSR_CLI_LOG:-}" ]] || printf '<%s>\n' "$@" >>"$FAKE_GSR_CLI_LOG"
[[ "${FAKE_GSR_CLI_FAIL:-false}" != true ]]
EOF
  chmod +x "$FAKE_BIN/gsr-cli" || fail "could not create fake gsr-cli"
}

make_replay_socket() {
  local socket="$XDG_CONFIG_HOME/gsr-replay/runtime/recorder.sock" attempts=0
  mkdir -m 700 "$(dirname -- "$socket")" || fail "could not create replay socket directory"
  systemd-socket-activate --listen="$socket" /usr/bin/true >"$CASE_DIR/socket.log" 2>&1 &
  SOCKET_PID=$!
  trap 'kill "$SOCKET_PID" 2>/dev/null || true; wait "$SOCKET_PID" 2>/dev/null || true' EXIT
  while [[ ! -S "$socket" && "$attempts" -lt 100 ]]; do
    sleep 0.01
    ((attempts += 1))
  done
  [[ -S "$socket" ]] || fail "test replay socket did not start: $(<"$CASE_DIR/socket.log")"
  FAKE_SYSTEMCTL_MAIN_PID="$SOCKET_PID"
  export FAKE_SYSTEMCTL_MAIN_PID
}

make_fake_notify_send() {
  cat >"$FAKE_BIN/notify-send" <<'EOF'
#!/usr/bin/env bash
set -u
printf '<%s>\n' "$@" >>"${FAKE_NOTIFY_LOG:?}"
EOF
  chmod +x "$FAKE_BIN/notify-send" || fail "could not create fake notify-send"
}

make_fake_busctl() {
  cat >"$FAKE_BIN/busctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == --help ]]; then
  if [[ "${FAKE_BUSCTL_WAIT_SUPPORTED:-true}" == true ]]; then
    printf '  wait [SERVICE] OBJECT INTERFACE SIGNAL\n'
  fi
elif [[ "$*" == *'get-property '* ]]; then
  [[ "${FAKE_BUSCTL_PROPERTY_FAIL:-false}" != true ]] || exit 1
  if [[ -n "${FAKE_BUSCTL_SLEEP_STATE_FILE:-}" ]]; then
    cat "$FAKE_BUSCTL_SLEEP_STATE_FILE"
  else
    printf '%s\n' "${FAKE_BUSCTL_SLEEP_STATE:-b false}"
  fi
else
  [[ -z "${FAKE_BUSCTL_LOG:-}" ]] || printf '%s\n' "$*" >>"$FAKE_BUSCTL_LOG"
  printf '%s\n' "${FAKE_BUSCTL_EVENTS:-}"
fi
EOF
  chmod +x "$FAKE_BIN/busctl" || fail "could not create fake busctl"
}

make_fake_systemd_inhibit() {
  cat >"$FAKE_BIN/systemd-inhibit" <<'EOF'
#!/usr/bin/env bash
[[ "${FAKE_INHIBIT_FAIL:-false}" != true ]] || exit 1
while [[ "${1:-}" == --* ]]; do shift; done
[[ -z "${FAKE_INHIBIT_LOG:-}" ]] || printf 'acquired\n' >>"$FAKE_INHIBIT_LOG"
"$@"
result=$?
[[ -z "${FAKE_INHIBIT_LOG:-}" ]] || printf 'released\n' >>"$FAKE_INHIBIT_LOG"
exit "$result"
EOF
  chmod +x "$FAKE_BIN/systemd-inhibit" || fail "could not create fake inhibitor"
}

make_fake_findmnt() {
  cat >"$FAKE_BIN/findmnt" <<'EOF'
#!/usr/bin/env bash
set -u
target=""
previous=""
for argument in "$@"; do
  if [[ "$previous" == "--target" ]]; then
    target="$argument"
    break
  fi
  previous="$argument"
done
if [[ -n "${FAKE_FINDMNT_SOURCE_PREFIX:-}" && "$target" == "$FAKE_FINDMNT_SOURCE_PREFIX"* ]]; then
  printf '%s\n' "${FAKE_FINDMNT_SOURCE_UUID:-}"
elif [[ -n "${FAKE_FINDMNT_ARCHIVE_PREFIX:-}" && "$target" == "$FAKE_FINDMNT_ARCHIVE_PREFIX"* ]]; then
  printf '%s\n' "${FAKE_FINDMNT_ARCHIVE_UUID:-}"
else
  printf '%s\n' "${FAKE_FINDMNT_UUID:-}"
fi
EOF
  chmod +x "$FAKE_BIN/findmnt" || fail "could not create fake findmnt"
}

make_fake_recorder() {
  cat >"$FAKE_BIN/gpu-screen-recorder" <<'EOF'
#!/usr/bin/env bash
set -u
if [[ "$*" == "--info" ]]; then
  [[ -z "${FAKE_CAPTURE_PROBE_LOG:-}" ]] || printf 'probe\n' >>"$FAKE_CAPTURE_PROBE_LOG"
  if [[ -n "${FAKE_CAPTURE_INFO_FILE:-}" ]]; then
    cat "$FAKE_CAPTURE_INFO_FILE"
    exit "${FAKE_GSR_INFO_STATUS:-0}"
  fi
  printf '%s\n' 'section=gpu_info'
  printf 'vendor|%s\n' "${FAKE_GSR_VENDOR:-amd}"
  printf '%s\n' 'section=video_codecs'
  printf '%s\n' "${FAKE_GSR_CODECS:-h264}"
  exit "${FAKE_GSR_INFO_STATUS:-0}"
fi
printf '<%s>\n' "$@" >"${FAKE_GSR_LOG:?}"
EOF
  chmod +x "$FAKE_BIN/gpu-screen-recorder" || fail "could not create fake recorder"
}

make_fake_encoder_ffmpeg() {
  cat >"$FAKE_BIN/ffmpeg" <<'EOF'
#!/usr/bin/env bash
set -u
printf '<%s>\n' "$@" >>"${FAKE_ENCODER_LOG:?}"
case "$*" in
  *h264_nvenc*)
    [[ "${FAKE_NVENC_API_ERROR:-false}" != true ]] || printf 'Driver does not support the required nvenc API version. Required: 13.1 Found: 13.0\n' >&2
    exit "${FAKE_FFMPEG_NVENC_STATUS:-0}" ;;
  *h264_vulkan*) exit "${FAKE_FFMPEG_VULKAN_STATUS:-0}" ;;
  *) exit 2 ;;
esac
EOF
  chmod +x "$FAKE_BIN/ffmpeg" || fail "could not create fake encoder ffmpeg"
}

make_fake_pactl() {
  cat >"$FAKE_BIN/pactl" <<'EOF'
#!/usr/bin/env bash
set -u
case "$*" in
  get-default-sink)
    printf '%s\n' "${FAKE_PACTL_DEFAULT_SINK:-alsa_output.test}"
    ;;
  "list sinks")
    printf 'Sink #1\n\tName: %s\n\tActive Port: %s\n' \
      "${FAKE_PACTL_DEFAULT_SINK:-alsa_output.test}" \
      "${FAKE_PACTL_PORT:-analog-output-lineout}"
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "$FAKE_BIN/pactl" || fail "could not create fake pactl"
}

make_fake_ffmpeg() {
  cat >"$FAKE_BIN/ffmpeg" <<'EOF'
#!/usr/bin/env bash
set -u
printf '<%s>\n' "$@" >>"${FAKE_FFMPEG_LOG:?}"
[[ "${FAKE_FFMPEG_FAIL:-false}" == "false" ]] || exit 1
input=""
previous=""
for argument in "$@"; do
  if [[ "$previous" == "-i" ]]; then
    input="$argument"
  fi
  previous="$argument"
done
output="${!#}"
cp -- "$input" "$output"
EOF
  chmod +x "$FAKE_BIN/ffmpeg" || fail "could not create fake ffmpeg"
  make_fake_ffprobe
}

make_fake_ffprobe() {
  cat >"$FAKE_BIN/ffprobe" <<'EOF'
#!/usr/bin/env bash
set -u
file="${!#}"
[[ -z "${FAKE_FFPROBE_LOG:-}" ]] || printf '%s\n' "$file" >>"$FAKE_FFPROBE_LOG"
if [[ "${file##*/}" == "${FAKE_FFPROBE_FAIL_FILE:-__never__}" ]]; then
  exit 1
fi
case "$*" in
  *stream=codec_type:stream_tags=handler_name:format=duration*)
    video_streams="${FAKE_FFPROBE_VIDEO_STREAMS:-1}"
    audio_streams="${FAKE_FFPROBE_AUDIO_STREAMS:-2}"
    title="${FAKE_FFPROBE_FIRST_AUDIO_TITLE:-}"
    if [[ "${file##*/}" == .gsr-replay-audio.*.mp4 ]]; then
      audio_streams="${FAKE_FFPROBE_TEMP_AUDIO_STREAMS:-1}"
      title="${FAKE_FFPROBE_TEMP_FIRST_AUDIO_TITLE:-}"
    fi
    [[ "${file##*/}" == "${FAKE_FFPROBE_NO_VIDEO_FILE:-__never__}" ]] && video_streams=0
    for ((index = 0; index < video_streams; index += 1)); do
      printf 'codec_type=video\n'
    done
    for ((index = 0; index < audio_streams; index += 1)); do
      printf 'codec_type=audio\n'
      ((index != 0)) || [[ -z "$title" ]] || printf 'TAG:handler_name=%s\n' "$title"
    done
    printf 'duration=%s\n' "${FAKE_FFPROBE_DURATION:-120.0}"
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "$FAKE_BIN/ffprobe" || fail "could not create fake ffprobe"
}

install_expected_service() {
  local service_path="$XDG_CONFIG_HOME/systemd/user/gsr-replay.service"
  mkdir -p "$(dirname -- "$service_path")"
  cp "$ROOT_DIR/systemd/gsr-replay.service" "$service_path"
  cp "$ROOT_DIR/systemd/gsr-replay-audio-monitor.service" "$(dirname -- "$service_path")/gsr-replay-audio-monitor.service"
  cp "$ROOT_DIR/systemd/gsr-replay-resume-monitor.service" "$(dirname -- "$service_path")/gsr-replay-resume-monitor.service"
  cp "$ROOT_DIR/systemd/gsr-replay-archive.service" "$(dirname -- "$service_path")/gsr-replay-archive.service"
  cp "$ROOT_DIR/systemd/gsr-replay-archive.timer" "$(dirname -- "$service_path")/gsr-replay-archive.timer"
  FAKE_SYSTEMCTL_FRAGMENT="$service_path"
  export FAKE_SYSTEMCTL_FRAGMENT
}

make_fake_omarchy() {
  cat >"$FAKE_BIN/omarchy" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$FAKE_BIN/omarchy" || fail "could not create fake omarchy"
}

make_fake_hyprctl() {
  cat > "$FAKE_BIN/hyprctl" <<'EOF'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  reload)
    : > "${FAKE_HYPR_STATE:?}"
    ;;
  configerrors)
    if [[ -e "${FAKE_HYPR_STATE:?}" ]]; then
      printf '%s\n' "${FAKE_HYPR_ERRORS_AFTER:-}"
    else
      printf '%s\n' "${FAKE_HYPR_ERRORS_BEFORE:-}"
    fi
    ;;
esac
EOF
  chmod +x "$FAKE_BIN/hyprctl" || fail "could not create fake hyprctl"
}

write_test_config() {
  local monitor="${1:-screen}"
  local seconds="${2:-120}"
  local audio="${3:-default_output}"
  local notifications="${4:-true}"
  local output_dir="${5:-$CASE_DIR/replays}"
  local storage="${6:-disk}"
  local bitrate="${7:-12345}"
  local required_uuid="${8:-}"
  local archive_dir="${9:-}"
  local archive_after="${10:-1800}"
  local archive_uuid="${11:-}"
  local codec="${12:-h264}"
  local config_dir="$XDG_CONFIG_HOME/gsr-replay"

  mkdir -p "$config_dir" || fail "could not create configuration directory"
  {
    printf 'GSR_REPLAY_MONITOR=%s\n' "$monitor"
    printf 'GSR_REPLAY_RESOLUTION=%s\n' '1280x720'
    printf 'GSR_REPLAY_FPS=%s\n' '60'
    printf 'GSR_REPLAY_SECONDS=%s\n' "$seconds"
    printf 'GSR_REPLAY_AUDIO=%s\n' "$audio"
    printf 'GSR_REPLAY_BITRATE=%s\n' "$bitrate"
    printf 'GSR_REPLAY_CODEC=%s\n' "$codec"
    printf 'GSR_REPLAY_STORAGE=%s\n' "$storage"
    printf 'GSR_REPLAY_DIR=%s\n' "$output_dir"
    printf 'GSR_REPLAY_REQUIRED_FS_UUID=%s\n' "$required_uuid"
    printf 'GSR_REPLAY_ARCHIVE_DIR=%s\n' "$archive_dir"
    printf 'GSR_REPLAY_ARCHIVE_AFTER_SECONDS=%s\n' "$archive_after"
    printf 'GSR_REPLAY_ARCHIVE_REQUIRED_FS_UUID=%s\n' "$archive_uuid"
    printf 'GSR_REPLAY_NOTIFICATIONS=%s\n' "$notifications"
    printf 'GSR_REPLAY_WAYBAR_CONFIG=%s\n' ''
    printf 'GSR_REPLAY_WAYBAR_STYLE=%s\n' ''
    printf 'GSR_REPLAY_WAYBAR_POSITION=%s\n' 'right'
    printf 'GSR_REPLAY_WAYBAR_ENABLED=%s\n' 'false'
    printf 'GSR_REPLAY_HYPRLAND_CONFIG=%s\n' ''
    printf 'GSR_REPLAY_HYPRLAND_TOGGLE_BIND=%s\n' 'SUPER ALT, R'
    printf 'GSR_REPLAY_HYPRLAND_SAVE_BIND=%s\n' 'SUPER, C'
    printf 'GSR_REPLAY_HYPRLAND_ENABLED=%s\n' 'false'
  } >"$config_dir/config"
}

json_consume_literal() {
  local literal="$1"
  [[ "${JSON_REST:0:${#literal}}" == "$literal" ]] || fail "Waybar output is not valid JSON near: $JSON_REST"
  JSON_REST="${JSON_REST:${#literal}}"
}

json_consume_string() {
  local character escape hex code
  [[ "${JSON_REST:0:1}" == '"' ]] || fail "Waybar JSON value is not a string near: $JSON_REST"
  JSON_REST="${JSON_REST:1}"

  while ((${#JSON_REST} > 0)); do
    character="${JSON_REST:0:1}"
    JSON_REST="${JSON_REST:1}"
    case "$character" in
      '"') return 0 ;;
      \\)
        ((${#JSON_REST} > 0)) || fail "Waybar JSON ends with an incomplete escape"
        escape="${JSON_REST:0:1}"
        JSON_REST="${JSON_REST:1}"
        case "$escape" in
          '"' | \\ | / | b | f | n | r | t) ;;
          u)
            ((${#JSON_REST} >= 4)) || fail "Waybar JSON has an incomplete Unicode escape"
            hex="${JSON_REST:0:4}"
            [[ "$hex" =~ ^[[:xdigit:]]{4}$ ]] || fail "Waybar JSON has an invalid Unicode escape: $hex"
            JSON_REST="${JSON_REST:4}"
            ;;
          *) fail "Waybar JSON has an invalid escape: \\$escape" ;;
        esac
        ;;
      *)
        printf -v code '%d' "'$character"
        ((code >= 32)) || fail "Waybar JSON contains an unescaped control character"
        ;;
    esac
  done
  fail "Waybar JSON contains an unterminated string"
}

assert_waybar_json() {
  JSON_REST="$1"
  json_consume_literal '{"text":'
  json_consume_string
  json_consume_literal ',"alt":'
  json_consume_string
  json_consume_literal ',"tooltip":'
  json_consume_string
  json_consume_literal ',"class":'
  json_consume_string
  json_consume_literal '}'
  [[ -z "$JSON_REST" ]] || fail "Waybar JSON has trailing content: $JSON_REST"
}

test_help_and_version() {
  local argument
  for argument in '' help --help -h; do
    if [[ -n "$argument" ]]; then
      run_capture "$BASH_BIN" "$CLI" "$argument"
    else
      run_capture "$BASH_BIN" "$CLI"
    fi
    assert_eq 0 "$CAPTURE_STATUS" "help invocation failed for '${argument:-no argument}'"
    assert_contains "$CAPTURE_OUTPUT" 'GSR Replay - instant replay management' "help heading is missing"
    assert_contains "$CAPTURE_OUTPUT" 'Usage: gsr-replay <command>' "help usage is missing"
    assert_contains "$CAPTURE_OUTPUT" 'waybar-install' "help omits Waybar commands"
    assert_contains "$CAPTURE_OUTPUT" 'hotkeys-install' "help omits Hyprland hotkey commands"
  done

  for argument in version --version -v; do
    run_capture "$BASH_BIN" "$CLI" "$argument"
    assert_eq 0 "$CAPTURE_STATUS" "version invocation failed for '$argument'"
    assert_eq 'gsr-replay 1.1.0' "$CAPTURE_OUTPUT" "version output is incorrect for '$argument'"
  done
}

test_recorder_arguments() {
  local recorder_log="$CASE_DIR/recorder-arguments"
  local output_dir="$CASE_DIR/replays with spaces"
  local callback_path="$HOME/.local/bin/gsr-replay-callback"
  local expected actual

  FAKE_GSR_LOG="$recorder_log"
  export FAKE_GSR_LOG
  make_fake_recorder
  mkdir -p "$(dirname -- "$callback_path")" || fail "could not create callback directory"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$callback_path"
  chmod +x "$callback_path"
  write_test_config 'DP-1' 75 'alsa_output.test sink' true "$output_dir"

  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "recorder command failed: $CAPTURE_OUTPUT"
  actual="$(<"$recorder_log")"
  expected="$(printf '<%s>\n' \
    -w 'DP-1' \
    -s '1280x720' \
    -f '60' \
    -c mp4 \
    -r '75' \
    -replay-storage disk \
    -bm cbr \
    -q '12345' \
    -k h264 \
    -ipc "$XDG_CONFIG_HOME/gsr-replay/runtime/recorder.sock" \
    -restart-replay-on-save no \
    -fm cfr \
    -fallback-cpu-encoding yes \
    -sc "$callback_path" \
    -o "$output_dir" \
    -a 'alsa_output.test sink')"
  assert_eq "$expected" "$actual" "recorder arguments or argument boundaries are incorrect"
  [[ -d "$output_dir" ]] || fail "recorder output directory was not created"

  write_test_config 'DP-1' 75 none true "$output_dir"
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "recorder command with audio disabled failed: $CAPTURE_OUTPUT"
  actual="$(<"$recorder_log")"
  expected="$(printf '<%s>\n' \
    -w 'DP-1' \
    -s '1280x720' \
    -f '60' \
    -c mp4 \
    -r '75' \
    -replay-storage disk \
    -bm cbr \
    -q '12345' \
    -k h264 \
    -ipc "$XDG_CONFIG_HOME/gsr-replay/runtime/recorder.sock" \
    -restart-replay-on-save no \
    -fm cfr \
    -fallback-cpu-encoding yes \
    -sc "$callback_path" \
    -o "$output_dir")"
  assert_eq "$expected" "$actual" "recorder should omit -a when audio is disabled"
}

test_nvidia_encoder_fallbacks() {
  local recorder_log="$CASE_DIR/recorder-arguments"
  local encoder_log="$CASE_DIR/encoder-probes"
  local output_dir="$CASE_DIR/replays"
  local callback_path="$HOME/.local/bin/gsr-replay-callback"
  local actual

  FAKE_GSR_LOG="$recorder_log"
  FAKE_ENCODER_LOG="$encoder_log"
  FAKE_GSR_VENDOR=nvidia
  FAKE_GSR_CODECS=$'h264\nh264_software\nh264_vulkan'
  export FAKE_GSR_LOG FAKE_ENCODER_LOG FAKE_GSR_VENDOR FAKE_GSR_CODECS
  make_fake_recorder
  make_fake_encoder_ffmpeg
  mkdir -p "$(dirname -- "$callback_path")" || fail "could not create callback directory"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$callback_path"
  chmod +x "$callback_path"
  write_test_config DP-1 75 none false "$output_dir" disk 12345 '' '' 1800 '' auto

  : >"$encoder_log"
  FAKE_FFMPEG_NVENC_STATUS=0
  FAKE_FFMPEG_VULKAN_STATUS=1
  export FAKE_FFMPEG_NVENC_STATUS FAKE_FFMPEG_VULKAN_STATUS
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "working NVENC should start normally: $CAPTURE_OUTPUT"
  actual="$(<"$recorder_log")"
  assert_contains "$actual" $'<-k>\n<auto>' "working NVENC changed the configured codec"
  assert_not_contains "$actual" '<-encoder>' "working NVENC unexpectedly selected CPU encoding"
  assert_not_contains "$CAPTURE_OUTPUT" 'Warning:' "working NVENC emitted a fallback warning"

  FAKE_FFMPEG_NVENC_STATUS=1
  FAKE_NVENC_API_ERROR=true
  export FAKE_FFMPEG_NVENC_STATUS FAKE_NVENC_API_ERROR
  : >"$encoder_log"
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "incompatible NVENC API should use software encoding"
  assert_contains "$(<"$recorder_log")" $'<-k>\n<h264>\n<-encoder>\n<cpu>' "API mismatch selected the unstable Vulkan fallback"
  assert_not_contains "$(<"$encoder_log")" 'h264_vulkan' "API mismatch still probed Vulkan"
  unset FAKE_NVENC_API_ERROR

  rm -f -- "$recorder_log"
  : >"$encoder_log"
  FAKE_FFMPEG_NVENC_STATUS=1
  FAKE_FFMPEG_VULKAN_STATUS=0
  export FAKE_FFMPEG_NVENC_STATUS FAKE_FFMPEG_VULKAN_STATUS
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "Vulkan fallback should start after NVENC failure: $CAPTURE_OUTPUT"
  actual="$(<"$recorder_log")"
  assert_contains "$actual" $'<-k>\n<h264_vulkan>' "NVENC failure did not select the H.264 Vulkan codec"
  assert_not_contains "$actual" '<-encoder>' "Vulkan fallback unexpectedly selected CPU encoding"
  assert_contains "$CAPTURE_OUTPUT" 'using H.264 Vulkan GPU encoding' "Vulkan fallback was not reported"
  assert_contains "$(<"$encoder_log")" 'h264_nvenc' "NVENC was not probed before falling back"
  assert_contains "$(<"$encoder_log")" 'h264_vulkan' "Vulkan was not validated before selection"

  rm -f -- "$recorder_log"
  : >"$encoder_log"
  FAKE_FFMPEG_NVENC_STATUS=1
  FAKE_FFMPEG_VULKAN_STATUS=1
  export FAKE_FFMPEG_NVENC_STATUS FAKE_FFMPEG_VULKAN_STATUS
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "CPU fallback should start when both GPU paths fail: $CAPTURE_OUTPUT"
  actual="$(<"$recorder_log")"
  assert_contains "$actual" $'<-k>\n<h264>\n<-encoder>\n<cpu>' "GPU failures did not select H.264 CPU encoding"
  assert_contains "$CAPTURE_OUTPUT" 'using CPU encoding' "CPU fallback was not reported"

  rm -f -- "$recorder_log"
  FAKE_GSR_CODECS=h264
  export FAKE_GSR_CODECS
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 78 "$CAPTURE_STATUS" "missing encoder fallbacks should use the permanent failure exit status"
  assert_contains "$CAPTURE_OUTPUT" 'No usable H.264 encoder is available' "permanent encoder failure is unclear"
  [[ ! -e "$recorder_log" ]] || fail "recorder started without a usable encoder"
  assert_file_contains "$ROOT_DIR/systemd/gsr-replay.service" 'RestartPreventExitStatus=78' \
    "source service would restart after a permanent encoder failure"
  assert_file_contains "$ROOT_DIR/packaging/arch/gsr-replay.service" 'RestartPreventExitStatus=78' \
    "packaged service would restart after a permanent encoder failure"
}

test_recorder_captures_separate_audio_tracks() {
  local recorder_log="$CASE_DIR/recorder-arguments"
  local output_dir="$CASE_DIR/replays"
  local callback_path="$HOME/.local/bin/gsr-replay-callback"
  local actual

  FAKE_GSR_LOG="$recorder_log"
  export FAKE_GSR_LOG
  make_fake_recorder
  mkdir -p "$(dirname -- "$callback_path")" || fail "could not create callback directory"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$callback_path"
  chmod +x "$callback_path"
  write_test_config screen 75 default_output true "$output_dir"

  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "recorder command with separate audio tracks failed: $CAPTURE_OUTPUT"
  actual="$(<"$recorder_log")"
  assert_contains "$actual" $'<-a>\n<default_output>\n<-a>\n<default_input>' \
    "recorder should always capture desktop and microphone as separate tracks"
}

test_recorder_captures_application_tracks() {
  local recorder_log="$CASE_DIR/recorder-arguments"
  local output_dir="$CASE_DIR/replays"
  local callback_path="$HOME/.local/bin/gsr-replay-callback"
  local config="$XDG_CONFIG_HOME/gsr-replay/config"

  FAKE_GSR_LOG="$recorder_log"
  export FAKE_GSR_LOG
  make_fake_recorder
  mkdir -p "$(dirname -- "$callback_path")" || fail "could not create callback directory"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$callback_path"
  chmod +x "$callback_path"
  write_test_config screen 75 tracks true "$output_dir"
  printf 'GSR_REPLAY_AUDIO_TRACKS=%s\n' 'Minecraft=app:java|app:Minecraft;Discord=app:WEBRTC VoiceEngine;Voice=default_input' >>"$config"

  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "recorder command with application tracks failed: $CAPTURE_OUTPUT"
  assert_contains "$(<"$recorder_log")" $'<-a>\n<app:java|app:Minecraft>\n<-a>\n<app:WEBRTC VoiceEngine>\n<-a>\n<default_input>' \
    "recorder should capture one track per configured source"

  run_capture "$BASH_BIN" "$CLI" status
  assert_contains "$CAPTURE_OUTPUT" 'separate tracks: Minecraft=' "status should list the configured tracks"

  for bad in 'Minecraft' 'Mix=default_output' '=default_output' 'A=x;B=y;C=z;D=w;E=v;F=u;G=t;H=s;I=r' 'Bad;Name=app:x'; do
    write_test_config screen 75 tracks true "$output_dir"
    printf 'GSR_REPLAY_AUDIO_TRACKS=%s\n' "$bad" >>"$config"
    run_capture "$BASH_BIN" "$CLI" run
    assert_eq 1 "$CAPTURE_STATUS" "invalid audio tracks were accepted: $bad"
    assert_contains "$CAPTURE_OUTPUT" 'Audio tracks must look like' "invalid tracks should explain the format: $bad"
  done
}

test_callback_keeps_named_application_tracks() {
  local installed_dir="$HOME/.local/bin"
  local output_dir="$CASE_DIR/replays"
  local replay_file="$output_dir/tracks.mp4"
  local ffmpeg_log="$CASE_DIR/ffmpeg.log" config="$XDG_CONFIG_HOME/gsr-replay/config" end_time log

  mkdir -p "$output_dir" "$installed_dir"
  printf 'saved replay\n' >"$replay_file"
  FAKE_FFMPEG_LOG="$ffmpeg_log"
  FAKE_FFPROBE_AUDIO_STREAMS=3
  FAKE_FFPROBE_TEMP_AUDIO_STREAMS=4
  FAKE_FFPROBE_TEMP_FIRST_AUDIO_TITLE=Mix
  export FAKE_FFMPEG_LOG FAKE_FFPROBE_AUDIO_STREAMS FAKE_FFPROBE_TEMP_AUDIO_STREAMS FAKE_FFPROBE_TEMP_FIRST_AUDIO_TITLE
  make_fake_ffmpeg
  make_fake_notify_send
  cp "$CLI" "$installed_dir/gsr-replay"
  cp "$CALLBACK" "$installed_dir/gsr-replay-callback"
  chmod +x "$installed_dir/gsr-replay" "$installed_dir/gsr-replay-callback"
  write_test_config screen 120 tracks false "$output_dir"
  printf 'GSR_REPLAY_AUDIO_TRACKS=%s\n' 'Minecraft=app:java;Spotify=app:Spotifast;Voice=default_input' >>"$config"
  end_time="$(stat -c %W -- "$replay_file")"
  [[ "$end_time" =~ ^[0-9]+$ && "$end_time" -gt 0 ]] || end_time="$(stat -c %Y -- "$replay_file")"
  printf '%s|%s\n' "$((end_time - 200))" desktop-only "$((end_time - 50))" desktop-with-microphone \
    >"$XDG_CONFIG_HOME/gsr-replay/audio-state.log"
  printf '%s|test\n' "$end_time" >"$XDG_CONFIG_HOME/gsr-replay/save-request-time"

  run_capture "$installed_dir/gsr-replay-callback" "$replay_file"
  assert_eq 0 "$CAPTURE_STATUS" "callback failed for a clip with application tracks: $CAPTURE_OUTPUT"
  log="$(<"$ffmpeg_log")"
  assert_contains "$log" 'amix=inputs=3' "every track should be mixed into the first track"
  assert_contains "$log" "[0:a:2]volume='if(gt(between(t,70,120.0),0),1,0)'" "voice should follow the headphone intervals in the mix"
  assert_contains "$log" $'<-map>\n<0:a>' "the recorded tracks should be kept"
  assert_contains "$log" $'<-metadata:s:a:0>\n<title=Mix>' "the mix should be named"
  assert_contains "$log" $'<-metadata:s:a:1>\n<title=Minecraft>' "tracks should carry their labels"
  assert_contains "$log" $'<-metadata:s:a:3>\n<title=Voice>' "tracks should carry their labels"
  [[ ! -e "$(dirname -- "$replay_file")/.tracks.mp4.gsr-replay-audio-pending" ]] || true

  # A clip whose first track is already the mix is never processed again.
  : >"$ffmpeg_log"
  FAKE_FFPROBE_AUDIO_STREAMS=4
  FAKE_FFPROBE_FIRST_AUDIO_TITLE=Mix
  export FAKE_FFPROBE_AUDIO_STREAMS FAKE_FFPROBE_FIRST_AUDIO_TITLE
  run_capture "$installed_dir/gsr-replay-callback" "$replay_file"
  assert_eq 0 "$CAPTURE_STATUS" "callback failed for an already finalized clip: $CAPTURE_OUTPUT"
  assert_eq '' "$(<"$ffmpeg_log")" "a finalized clip was processed again"
}

test_pinned_recorder() {
  local binary="$CASE_DIR/pinned/gpu-screen-recorder" checksum
  local recorder_log="$CASE_DIR/recorder.log" encoder_log="$CASE_DIR/encoder.log"
  FAKE_GSR_LOG="$recorder_log"
  FAKE_ENCODER_LOG="$encoder_log"
  FAKE_GSR_VENDOR=nvidia
  FAKE_GSR_CODECS=$'h264\nh264_software'
  FAKE_FFMPEG_NVENC_STATUS=1
  FAKE_NVENC_API_ERROR=true
  export FAKE_GSR_LOG FAKE_ENCODER_LOG FAKE_GSR_VENDOR FAKE_GSR_CODECS FAKE_FFMPEG_NVENC_STATUS FAKE_NVENC_API_ERROR
  make_fake_recorder
  make_fake_encoder_ffmpeg
  mkdir -m 700 "$CASE_DIR/pinned"
  cp "$FAKE_BIN/gpu-screen-recorder" "$binary"
  checksum="$(sha256sum "$binary")"; checksum="${checksum%% *}"
  write_test_config screen 600 none false "$CASE_DIR/replays"
  printf 'GSR_REPLAY_RECORDER=%s\nGSR_REPLAY_RECORDER_SHA256=%s\n' "$binary" "$checksum" >>"$XDG_CONFIG_HOME/gsr-replay/config"
  mkdir -p "$HOME/.local/bin"
  cp "$CALLBACK" "$HOME/.local/bin/gsr-replay-callback"
  : >"$encoder_log"
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "verified standalone recorder failed: $CAPTURE_OUTPUT"
  assert_contains "$(<"$recorder_log")" $'<-k>\n<h264>' "standalone NVENC was not selected"
  assert_not_contains "$(<"$recorder_log")" '<cpu>' "system FFmpeg disabled the standalone NVENC backend"
  assert_eq '' "$(<"$encoder_log")" "standalone NVENC was checked against unrelated system FFmpeg"
  printf '\n# changed binary\n' >>"$binary"
  rm -f -- "$recorder_log"
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 1 "$CAPTURE_STATUS" "modified recorder passed integrity validation"
  assert_contains "$CAPTURE_OUTPUT" 'checksum mismatch' "tampered recorder error is unclear"
  [[ ! -f "$recorder_log" ]] || fail "tampered recorder was executed"
  run_capture "$BASH_BIN" "$CLI" doctor
  assert_eq 1 "$CAPTURE_STATUS" "doctor accepted a changed recorder"
  [[ ! -f "$recorder_log" ]] || fail "doctor executed a changed recorder during its monitor probe"
}

test_pinned_recorder_paths() {
  local binary="$CASE_DIR/pinned/gpu-screen-recorder" checksum config="$XDG_CONFIG_HOME/gsr-replay/config" variant
  FAKE_GSR_LOG="$CASE_DIR/recorder.log"
  export FAKE_GSR_LOG
  make_fake_recorder
  mkdir -m 700 "$CASE_DIR/pinned"
  cp "$FAKE_BIN/gpu-screen-recorder" "$binary"
  checksum="$(sha256sum "$binary")"; checksum="${checksum%% *}"
  write_test_config screen 600 none false "$CASE_DIR/replays"
  cp "$config" "$config.base"
  for variant in relative missing-checksum symlink writable-file special-permissions writable-directory; do
    cp "$config.base" "$config"
    case "$variant" in
      relative) printf 'GSR_REPLAY_RECORDER=pinned/gpu-screen-recorder\nGSR_REPLAY_RECORDER_SHA256=%s\n' "$checksum" >>"$config" ;;
      missing-checksum) printf 'GSR_REPLAY_RECORDER=%s\n' "$binary" >>"$config" ;;
      symlink)
        ln -s "$binary" "$CASE_DIR/pinned/link"
        printf 'GSR_REPLAY_RECORDER=%s\nGSR_REPLAY_RECORDER_SHA256=%s\n' "$CASE_DIR/pinned/link" "$checksum" >>"$config" ;;
      *)
        printf 'GSR_REPLAY_RECORDER=%s\nGSR_REPLAY_RECORDER_SHA256=%s\n' "$binary" "$checksum" >>"$config"
        case "$variant" in
          writable-file) chmod 777 "$binary" ;;
          special-permissions) chmod 4755 "$binary" ;;
          writable-directory) chmod 777 "$CASE_DIR/pinned" ;;
        esac ;;
    esac
    run_capture "$BASH_BIN" "$CLI" run
    assert_eq 1 "$CAPTURE_STATUS" "unsafe recorder path accepted: $variant"
    [[ ! -e "$CASE_DIR/recorder.log" ]] || fail "unsafe recorder was executed: $variant"
    chmod 755 "$binary"
    chmod 700 "$CASE_DIR/pinned"
  done
}

test_portal_recorder_arguments() {
  local recorder_log="$CASE_DIR/recorder-arguments"
  local output_dir="$CASE_DIR/portal-replays"
  local callback_path="$HOME/.local/bin/gsr-replay-callback"
  local expected actual

  FAKE_GSR_LOG="$recorder_log"
  export FAKE_GSR_LOG
  make_fake_recorder
  mkdir -p "$(dirname -- "$callback_path")" || fail "could not create callback directory"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$callback_path"
  chmod +x "$callback_path"
  write_test_config portal 75 default_output true "$output_dir"

  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "portal recorder command failed: $CAPTURE_OUTPUT"
  actual="$(<"$recorder_log")"
  expected="$(printf '<%s>\n' \
    -w portal \
    -s '1280x720' \
    -f '60' \
    -c mp4 \
    -r '75' \
    -replay-storage disk \
    -bm cbr \
    -q '12345' \
    -k h264 \
    -ipc "$XDG_CONFIG_HOME/gsr-replay/runtime/recorder.sock" \
    -restart-replay-on-save no \
    -fm cfr \
    -fallback-cpu-encoding yes \
    -sc "$callback_path" \
    -o "$output_dir" \
    -restore-portal-session yes \
    -a default_output \
    -a default_input)"
  assert_eq "$expected" "$actual" "portal recorder arguments do not restore the portal session"
}

test_config_values_are_data() {
  local marker="$CASE_DIR/config-injection-ran"
  local monitor="\$(touch $marker)"

  make_fake_systemctl
  write_test_config "$monitor" 120 none false "$CASE_DIR/replays"
  [[ ! -e "$marker" ]] || fail "writing the injection-looking value unexpectedly executed it"

  run_capture "$BASH_BIN" "$CLI" status
  assert_eq 0 "$CAPTURE_STATUS" "data-like config value was rejected: $CAPTURE_OUTPUT"
  assert_contains "$CAPTURE_OUTPUT" "Display:       $monitor" "monitor value was not parsed literally"
  [[ ! -e "$marker" ]] || fail "loading the config executed its monitor value"
}

test_output_directory_discovery() {
  local config="$XDG_CONFIG_HOME/gsr-replay/config" line
  make_fake_systemctl
  cat >"$FAKE_BIN/xdg-user-dir" <<'EOF'
#!/usr/bin/env bash
printf 'discovered\n' >>"$HOME/xdg-calls"
printf '%s/Custom Videos\n' "$HOME"
EOF
  chmod +x "$FAKE_BIN/xdg-user-dir"
  write_test_config screen 120 none false "$CASE_DIR/replays"
  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 0 "$CAPTURE_STATUS" "configured status failed: $CAPTURE_OUTPUT"
  [[ ! -e "$HOME/xdg-calls" ]] || fail "configured status unnecessarily discovered the video directory"

  while IFS= read -r line; do
    [[ "$line" == GSR_REPLAY_DIR=* ]] || printf '%s\n' "$line"
  done <"$config" >"$config.without-output"
  mv -- "$config.without-output" "$config"
  run_capture "$BASH_BIN" "$CLI" status
  assert_eq 0 "$CAPTURE_STATUS" "default output discovery failed: $CAPTURE_OUTPUT"
  assert_contains "$CAPTURE_OUTPUT" "$HOME/Custom Videos/replay" "default output ignored the desktop video directory"
  assert_eq discovered "$(<"$HOME/xdg-calls")" "default output was not discovered once"

  printf 'GSR_REPLAY_DIR=\n' >>"$config"
  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 1 "$CAPTURE_STATUS" "an explicitly empty output directory must remain invalid"
  assert_contains "$CAPTURE_OUTPUT" 'cannot be empty' "empty output error is unclear"
}

test_oversized_ram_config() {
  local recorder_log="$CASE_DIR/recorder-arguments"
  local output_dir="$CASE_DIR/unsafe-ram-replays"

  FAKE_GSR_LOG="$recorder_log"
  export FAKE_GSR_LOG
  make_fake_recorder
  write_test_config screen 86400 none false "$output_dir" ram 200000

  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 1 "$CAPTURE_STATUS" "an unsafe RAM buffer configuration should be rejected"
  assert_eq 'Error: The estimated RAM buffer exceeds 8192 MiB. Choose disk storage or lower the duration/bitrate.' \
    "$CAPTURE_OUTPUT" "unsafe RAM buffer error is incorrect"
  [[ ! -e "$recorder_log" ]] || fail "recorder was invoked for an unsafe RAM configuration"
  [[ ! -e "$output_dir" ]] || fail "unsafe RAM validation occurred after creating the output directory"
}

test_required_output_filesystem() {
  local recorder_log="$CASE_DIR/recorder-arguments"
  local output_dir="$CASE_DIR/external/replays"
  local callback_path="$HOME/.local/bin/gsr-replay-callback"

  FAKE_GSR_LOG="$recorder_log"
  export FAKE_GSR_LOG
  make_fake_recorder
  make_fake_findmnt
  mkdir -p "$(dirname -- "$callback_path")" "$(dirname -- "$output_dir")"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$callback_path"
  chmod +x "$callback_path"
  write_test_config screen 120 none false "$output_dir" disk 12345 A1B2-C3D4

  FAKE_FINDMNT_UUID=FFFF-0000
  export FAKE_FINDMNT_UUID
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 1 "$CAPTURE_STATUS" "recording should fail on the wrong output filesystem"
  [[ ! -e "$recorder_log" ]] || fail "recorder started on the wrong filesystem"

  FAKE_FINDMNT_UUID=A1B2-C3D4
  export FAKE_FINDMNT_UUID
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "recording should start on the required filesystem: $CAPTURE_OUTPUT"
  [[ -e "$recorder_log" ]] || fail "recorder did not start on the required filesystem"
}

test_output_verification_and_doctor() {
  local output_dir="$CASE_DIR/external/replays"
  local callback_path="$HOME/.local/bin/gsr-replay-callback"

  make_fake_findmnt
  make_fake_systemctl
  install_expected_service
  mkdir -p "$(dirname -- "$callback_path")" "$output_dir"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$callback_path"
  chmod +x "$callback_path"
  write_test_config portal 120 none false "$output_dir" disk 12345 A1B2-C3D4

  FAKE_FINDMNT_UUID=FFFF-0000
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_FINDMNT_UUID FAKE_SYSTEMCTL_STATE
  run_capture "$BASH_BIN" "$CLI" verify-output "$output_dir" A1B2-C3D4
  assert_eq 1 "$CAPTURE_STATUS" "verify-output should fail while required storage is absent"

  run_capture "$BASH_BIN" "$CLI" doctor
  assert_eq 1 "$CAPTURE_STATUS" "doctor should fail while required storage is absent"
  assert_contains "$CAPTURE_OUTPUT" 'Output filesystem' "doctor omits the unavailable required filesystem"

  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 0 "$CAPTURE_STATUS" "status-json should report unavailable storage without crashing"
  assert_contains "$CAPTURE_OUTPUT" '"alt":"failed"' "status-json does not surface unavailable storage"

  FAKE_FINDMNT_UUID=A1B2-C3D4
  export FAKE_FINDMNT_UUID
  run_capture "$BASH_BIN" "$CLI" verify-output "$output_dir" A1B2-C3D4
  assert_eq 0 "$CAPTURE_STATUS" "verify-output should accept the configured mounted filesystem: $CAPTURE_OUTPUT"
}

test_missing_config_blocks_start_paths() {
  make_fake_systemctl
  make_fake_recorder
  install_expected_service

  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 1 "$CAPTURE_STATUS" "recorder run should require completed setup"
  assert_contains "$CAPTURE_OUTPUT" 'No configuration found' "run omits the missing configuration error"

  run_capture "$BASH_BIN" "$CLI" start
  assert_eq 1 "$CAPTURE_STATUS" "service start should require completed setup"
  assert_contains "$CAPTURE_OUTPUT" 'No configuration found' "start omits the missing configuration error"

  run_capture "$BASH_BIN" "$CLI" status
  assert_eq 1 "$CAPTURE_STATUS" "human status should fail without configuration"

  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 0 "$CAPTURE_STATUS" "JSON status should remain machine-readable without configuration"
  assert_contains "$CAPTURE_OUTPUT" '"alt":"failed"' "JSON status does not report missing setup"
}

test_save_active() {
  local systemctl_log="$CASE_DIR/systemctl.log"
  local notify_log="$CASE_DIR/notify.log"

  : >"$systemctl_log"
  : >"$notify_log"
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_SYSTEMCTL_STATE=active
  FAKE_NOTIFY_LOG="$notify_log"
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE FAKE_NOTIFY_LOG
  make_fake_systemctl
  make_fake_notify_send
  install_expected_service
  write_test_config screen 120 default_output true "$CASE_DIR/replays"

  run_capture "$BASH_BIN" "$CLI" save
  assert_eq 0 "$CAPTURE_STATUS" "saving an active replay failed: $CAPTURE_OUTPUT"
  assert_eq 'Replay save requested.' "$CAPTURE_OUTPUT" "active save confirmation is incorrect"
  assert_eq $'--user show gsr-replay.service --property=FragmentPath --value\n--user show gsr-replay.service --property=DropInPaths --value\n--user show gsr-replay-audio-monitor.service --property=FragmentPath --value\n--user show gsr-replay-audio-monitor.service --property=DropInPaths --value\n--user show gsr-replay-resume-monitor.service --property=FragmentPath --value\n--user show gsr-replay-resume-monitor.service --property=DropInPaths --value\n--user is-active --quiet gsr-replay.service\n--user kill --kill-whom=main --signal=SIGUSR1 gsr-replay.service' \
    "$(<"$systemctl_log")" "active save sent incorrect systemctl commands"
  assert_eq '' "$(<"$notify_log")" "active save should wait for the completion notification"
}

test_save_inactive() {
  local systemctl_log="$CASE_DIR/systemctl.log"
  local notify_log="$CASE_DIR/notify.log"
  local expected_notify

  : >"$systemctl_log"
  : >"$notify_log"
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_SYSTEMCTL_STATE=inactive
  FAKE_NOTIFY_LOG="$notify_log"
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE FAKE_NOTIFY_LOG
  make_fake_systemctl
  make_fake_notify_send
  install_expected_service
  write_test_config screen 120 default_output true "$CASE_DIR/replays"

  run_capture "$BASH_BIN" "$CLI" save
  assert_eq 1 "$CAPTURE_STATUS" "saving an inactive replay should fail after starting it"
  assert_eq 'Error: Replay buffer was not running. It has been started; try again in a moment.' \
    "$CAPTURE_OUTPUT" "inactive save error is incorrect"
  assert_eq $'--user show gsr-replay.service --property=FragmentPath --value\n--user show gsr-replay.service --property=DropInPaths --value\n--user show gsr-replay-audio-monitor.service --property=FragmentPath --value\n--user show gsr-replay-audio-monitor.service --property=DropInPaths --value\n--user show gsr-replay-resume-monitor.service --property=FragmentPath --value\n--user show gsr-replay-resume-monitor.service --property=DropInPaths --value\n--user is-active --quiet gsr-replay.service\n--user show gsr-replay.service --property=ActiveState --value\n--user reset-failed gsr-replay.service\n--user start gsr-replay.service' \
    "$(<"$systemctl_log")" "inactive save sent incorrect systemctl commands"
  expected_notify="$(printf '<%s>\n' \
    '--app-name=GSR Replay' \
    '--urgency=normal' \
    '--expire-time=5000' \
    'Replay buffer started' \
    '')"
  assert_eq "$expected_notify" "$(<"$notify_log")" "inactive save notification is incorrect"
}

test_service_notifications() {
  local action state title expected_notify notify_log="$CASE_DIR/notify.log"
  FAKE_NOTIFY_LOG="$notify_log"
  export FAKE_NOTIFY_LOG
  make_fake_systemctl
  make_fake_notify_send
  install_expected_service
  write_test_config screen 120 none true "$CASE_DIR/replays"
  for action in start stop restart toggle; do
    : >"$notify_log"
    state=active
    [[ "$action" != start ]] || state=inactive
    FAKE_SYSTEMCTL_STATE="$state"
    export FAKE_SYSTEMCTL_STATE
    run_capture "$BASH_BIN" "$CLI" "$action"
    assert_eq 0 "$CAPTURE_STATUS" "$action failed: $CAPTURE_OUTPUT"
    case "$action" in
      start | restart) title='Replay buffer started' ;;
      stop | toggle) title='Replay buffer stopped' ;;
    esac
    expected_notify="$(printf '<%s>\n' '--app-name=GSR Replay' '--urgency=normal' '--expire-time=5000' "$title" '')"
    assert_eq "$expected_notify" "$(<"$notify_log")" "$action notification must have only its title"
  done
  for action in start stop; do
    : >"$notify_log"
    FAKE_SYSTEMCTL_STATE=inactive
    [[ "$action" != start ]] || FAKE_SYSTEMCTL_STATE=active
    export FAKE_SYSTEMCTL_STATE
    run_capture "$BASH_BIN" "$CLI" "$action"
    assert_eq 0 "$CAPTURE_STATUS" "idempotent $action failed"
    assert_eq '' "$(<"$notify_log")" "unchanged state sent a notification"
  done
  write_test_config screen 120 none false "$CASE_DIR/replays"
  FAKE_SYSTEMCTL_STATE=inactive
  export FAKE_SYSTEMCTL_STATE
  run_capture "$BASH_BIN" "$CLI" start
  assert_eq 0 "$CAPTURE_STATUS" "start with disabled notifications failed"
  assert_eq '' "$(<"$notify_log")" "disabled notifications were ignored"
  write_test_config screen 120 none true "$CASE_DIR/replays"
  FAKE_SYSTEMCTL_ACTION_FAIL=start
  export FAKE_SYSTEMCTL_ACTION_FAIL
  run_capture "$BASH_BIN" "$CLI" start
  assert_eq 1 "$CAPTURE_STATUS" "failed start was ignored"
  assert_eq '' "$(<"$notify_log")" "failed start sent a success notification"
}

test_duration_changes() {
  local config="$XDG_CONFIG_HOME/gsr-replay/config" systemctl_log="$CASE_DIR/systemctl.log"
  local seconds state before
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  export FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  write_test_config screen 600 none false "$CASE_DIR/replays"
  printf '# Keep this custom comment\n' >>"$config"
  chmod 640 "$config"
  mkdir -p "$CASE_DIR/replays"
  printf 'saved clip\n' >"$CASE_DIR/replays/existing.mp4"
  run_capture "$BASH_BIN" "$CLI" duration
  assert_eq 0 "$CAPTURE_STATUS" "duration query failed"
  assert_eq 600 "$CAPTURE_OUTPUT" "legacy configuration should default to the whole buffer"
  for state in inactive active; do
    FAKE_SYSTEMCTL_STATE="$state"
    export FAKE_SYSTEMCTL_STATE
    for seconds in 60 600; do
      : >"$systemctl_log"
      run_capture "$BASH_BIN" "$CLI" duration "$seconds"
      assert_eq 0 "$CAPTURE_STATUS" "clip length update failed: $CAPTURE_OUTPUT"
      assert_file_contains "$config" "GSR_REPLAY_CLIP_SECONDS=$seconds" "clip length not persisted"
      assert_file_contains "$config" 'GSR_REPLAY_SECONDS=600' "buffer length changed"
      assert_file_contains "$config" '# Keep this custom comment' "selection update removed comments"
      assert_file_contains "$config" 'GSR_REPLAY_FPS=60' "selection update changed capture settings"
      assert_eq 640 "$(stat -c %a "$config")" "selection update changed permissions"
      assert_eq 'saved clip' "$(<"$CASE_DIR/replays/existing.mp4")" "selection changed a saved clip"
      assert_eq '' "$(<"$systemctl_log")" "selection controlled the recorder"
    done
  done
  before="$(<"$config")"
  run_capture "$BASH_BIN" "$CLI" duration 00600
  assert_eq 0 "$CAPTURE_STATUS" "decimal leading zeros were rejected"
  assert_eq "$before" "$(<"$config")" "unchanged selection rewrote configuration"
}

test_duration_validation() {
  local config="$XDG_CONFIG_HOME/gsr-replay/config" before value marker="$CASE_DIR/injected"
  write_test_config screen 600 none false "$CASE_DIR/replays"
  before="$(<"$config")"
  for value in 1 601 86401 -60 invalid "a[\$(touch $marker)]"; do
    run_capture "$BASH_BIN" "$CLI" duration "$value"
    assert_eq 1 "$CAPTURE_STATUS" "invalid clip length was accepted: $value"
    assert_eq "$before" "$(<"$config")" "invalid selection changed configuration"
  done
  [[ ! -e "$marker" ]] || fail "selection executed arithmetic syntax"
  write_test_config screen 600 none false "$CASE_DIR/replays" ram 200000
  before="$(<"$config")"
  run_capture "$BASH_BIN" "$CLI" duration 60
  assert_eq 1 "$CAPTURE_STATUS" "invalid oversized RAM buffer was accepted"
  assert_eq "$before" "$(<"$config")" "invalid RAM buffer changed configuration"
  mv "$config" "$config.target"
  ln -s "$config.target" "$config"
  run_capture "$BASH_BIN" "$CLI" duration 60
  assert_eq 1 "$CAPTURE_STATUS" "symlinked configuration was overwritten"
  [[ -L "$config" ]] || fail "selection replaced configuration symlink"
  assert_eq "$before" "$(<"$config.target")" "selection changed symlink target"
}

test_duration_preserves_pending_saves() {
  local config="$XDG_CONFIG_HOME/gsr-replay/config" request="$XDG_CONFIG_HOME/gsr-replay/save-request-time" before
  write_test_config screen 600 none false "$CASE_DIR/replays"
  printf '%s|pending\n' "$(date +%s)" >"$request"
  before="$(<"$request")"
  run_capture "$BASH_BIN" "$CLI" duration 60
  assert_eq 0 "$CAPTURE_STATUS" "pending save blocked independent clip selection"
  assert_file_contains "$config" 'GSR_REPLAY_CLIP_SECONDS=60' "clip selection was not persisted"
  assert_eq "$before" "$(<"$request")" "selection modified a pending save"
}

test_duration_never_restarts() {
  local config="$XDG_CONFIG_HOME/gsr-replay/config" systemctl_log="$CASE_DIR/systemctl.log"
  FAKE_SYSTEMCTL_STATE=active
  FAKE_SYSTEMCTL_ACTION_FAIL=restart
  FAKE_SYSTEMCTL_FRAGMENT="$CASE_DIR/foreign.service"
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  export FAKE_SYSTEMCTL_STATE FAKE_SYSTEMCTL_ACTION_FAIL FAKE_SYSTEMCTL_FRAGMENT FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  write_test_config screen 600 none false "$CASE_DIR/replays"
  : >"$systemctl_log"
  run_capture "$BASH_BIN" "$CLI" duration 60
  assert_eq 0 "$CAPTURE_STATUS" "selection depended on service control"
  assert_file_contains "$config" 'GSR_REPLAY_CLIP_SECONDS=60' "selection was not stored"
  assert_eq '' "$(<"$systemctl_log")" "selection inspected or restarted a recorder"
}

test_save_selected_length() {
  local cli_log="$CASE_DIR/gsr-cli.log" systemctl_log="$CASE_DIR/systemctl.log" seconds expected
  local request="$XDG_CONFIG_HOME/gsr-replay/save-request-time"
  FAKE_GSR_CLI_LOG="$cli_log"
  FAKE_SYSTEMCTL_STATE=active
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  export FAKE_GSR_CLI_LOG FAKE_SYSTEMCTL_STATE FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  install_expected_service
  write_test_config screen 600 none false "$CASE_DIR/replays"
  make_replay_socket
  for seconds in 60 600; do
    : >"$cli_log"
    : >"$systemctl_log"
    run_capture "$BASH_BIN" "$CLI" duration "$seconds"
    assert_eq 0 "$CAPTURE_STATUS" "clip selection failed"
    run_capture "$BASH_BIN" "$CLI" save
    assert_eq 0 "$CAPTURE_STATUS" "selected save failed: $CAPTURE_OUTPUT"
    expected="$(printf '<%s>\n' -ipc "$XDG_CONFIG_HOME/gsr-replay/runtime/recorder.sock" save-replay "$seconds" restart-replay=false)"
    assert_eq "$expected" "$(<"$cli_log")" "save requested the wrong trailing length or reset the buffer"
    assert_not_contains "$(<"$systemctl_log")" '--user restart' "saving restarted the recorder"
    assert_not_contains "$(<"$systemctl_log")" '--signal=SIGUSR1' "selected save fell back to full-buffer signal"
    rm -f -- "$request"
  done
  : >"$cli_log"
  run_capture "$BASH_BIN" "$CLI" save 60
  assert_eq 0 "$CAPTURE_STATUS" "explicit save length failed"
  assert_file_contains "$cli_log" '<60>' "explicit length did not override persisted selection"
  rm -f -- "$request"
  FAKE_GSR_CLI_FAIL=true
  export FAKE_GSR_CLI_FAIL
  run_capture "$BASH_BIN" "$CLI" save 60
  assert_eq 1 "$CAPTURE_STATUS" "failed IPC save was ignored"
  [[ ! -e "$request" ]] || fail "failed IPC save left a blocking request"
}

test_save_socket_ownership() {
  local cli_log="$CASE_DIR/gsr-cli.log" socket="$XDG_CONFIG_HOME/gsr-replay/runtime/recorder.sock"
  FAKE_GSR_CLI_LOG="$cli_log"
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_GSR_CLI_LOG FAKE_SYSTEMCTL_STATE
  make_fake_systemctl
  install_expected_service
  write_test_config screen 600 none false "$CASE_DIR/replays"
  : >"$cli_log"
  run_capture "$BASH_BIN" "$CLI" save 60
  assert_eq 1 "$CAPTURE_STATUS" "custom length silently saved the whole buffer without IPC"
  [[ ! -e "$XDG_CONFIG_HOME/gsr-replay/save-request-time" ]] || fail "missing IPC left a save request"
  make_replay_socket
  FAKE_SYSTEMCTL_MAIN_PID=1
  export FAKE_SYSTEMCTL_MAIN_PID
  run_capture "$BASH_BIN" "$CLI" save 60
  assert_eq 1 "$CAPTURE_STATUS" "foreign process socket was accepted"
  assert_contains "$CAPTURE_OUTPUT" 'does not belong to the managed recorder' "foreign socket error is unclear"
  assert_eq '' "$(<"$cli_log")" "foreign socket was controlled"
  FAKE_SYSTEMCTL_MAIN_PID="$SOCKET_PID"
  export FAKE_SYSTEMCTL_MAIN_PID
  mv "$socket" "$socket.target"
  ln -s "$socket.target" "$socket"
  run_capture "$BASH_BIN" "$CLI" save 60
  assert_eq 1 "$CAPTURE_STATUS" "symlinked IPC socket was accepted"
  assert_eq '' "$(<"$cli_log")" "symlinked socket was controlled"
}

test_cancel_save() {
  local request="$XDG_CONFIG_HOME/gsr-replay/save-request-time" log="$CASE_DIR/systemctl.log"
  local file="$CASE_DIR/replays/previous.mp4" variant
  FAKE_SYSTEMCTL_STATE=active
  FAKE_SYSTEMCTL_STATE_FILE="$CASE_DIR/service-state"
  FAKE_SYSTEMCTL_LOG="$log"
  export FAKE_SYSTEMCTL_STATE FAKE_SYSTEMCTL_STATE_FILE FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  install_expected_service
  write_test_config screen 600 none false "$CASE_DIR/replays"
  mkdir -p "$CASE_DIR/replays"
  printf 'saved video\n' >"$file"
  : >"$log"
  run_capture "$BASH_BIN" "$CLI" cancel-save
  assert_eq 0 "$CAPTURE_STATUS" "cancelling without a pending save failed"
  assert_not_contains "$(<"$log")" ' stop ' "cancelling after completion stopped recording"
  for variant in graceful stuck; do
    rm -f -- "$XDG_CONFIG_HOME/gsr-replay/save-cancelled-time"
    printf 'active\n' >"$FAKE_SYSTEMCTL_STATE_FILE"
    # Old requests must remain cancellable even after the usual save timeout.
    printf '%s|123:456\n' "$(( $(date +%s) - 700 ))" >"$request"
    FAKE_CANCEL_HANG=false
    [[ "$variant" != stuck ]] || FAKE_CANCEL_HANG=true
    export FAKE_CANCEL_HANG
    : >"$log"
    run_capture "$BASH_BIN" "$CLI" status-json
    assert_contains "$CAPTURE_OUTPUT" '"saving":true' "pending save is absent from widget status"
    run_capture "$BASH_BIN" "$CLI" cancel-save
    assert_eq 0 "$CAPTURE_STATUS" "pending save cancellation failed: $CAPTURE_OUTPUT"
    [[ ! -e "$request" ]] || fail "cancellation left a pending request"
    [[ -s "$XDG_CONFIG_HOME/gsr-replay/save-cancelled-time" ]] || fail "cancellation was not recorded"
    assert_eq 'saved video' "$(<"$file")" "cancellation modified a saved clip"
    assert_file_contains "$log" '--user --no-block stop gsr-replay.service' "cancellation did not stop the owned recorder"
    if [[ "$variant" == stuck ]]; then
      assert_file_contains "$log" '--user kill --kill-whom=all --signal=SIGKILL gsr-replay.service' "hung recorder was not terminated"
    else
      assert_not_contains "$(<"$log")" 'SIGKILL' "graceful cancellation force killed the recorder"
    fi
  done
  printf '%s|123:456\n' "$(date +%s)" >"$request"
  FAKE_SYSTEMCTL_FRAGMENT="$CASE_DIR/foreign.service"
  export FAKE_SYSTEMCTL_FRAGMENT
  : >"$log"
  run_capture "$BASH_BIN" "$CLI" cancel-save
  assert_eq 1 "$CAPTURE_STATUS" "cancellation accepted a shadowing recorder unit"
  assert_not_contains "$(<"$log")" ' stop ' "cancellation stopped a foreign unit"
  [[ -f "$request" ]] || fail "failed cancellation cleared the save request"
}

test_save_timeout_and_transitions() {
  local request="$XDG_CONFIG_HOME/gsr-replay/save-request-time" log="$CASE_DIR/systemctl.log" state
  FAKE_SYSTEMCTL_STATE=inactive
  FAKE_SYSTEMCTL_LOG="$log"
  export FAKE_SYSTEMCTL_STATE FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  install_expected_service
  write_test_config screen 600 none false "$CASE_DIR/replays"
  for state in activating deactivating; do
    FAKE_SYSTEMCTL_STATE="$state"
    export FAKE_SYSTEMCTL_STATE
    : >"$log"
    run_capture "$BASH_BIN" "$CLI" save 60
    assert_eq 1 "$CAPTURE_STATUS" "save overrode a recorder transition: $state"
    assert_not_contains "$(<"$log")" '--user start ' "save started a transitioning recorder"
    assert_not_contains "$(<"$log")" '--user reset-failed ' "save reset a transitioning recorder"
  done
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_STATE
  make_replay_socket
  cat >"$FAKE_BIN/timeout" <<'EOF'
#!/usr/bin/env bash
for argument in "$@"; do
  [[ "$argument" != gsr-cli ]] || exit 124
done
exec /usr/bin/timeout "$@"
EOF
  chmod +x "$FAKE_BIN/timeout"
  run_capture "$BASH_BIN" "$CLI" save 60
  assert_eq 1 "$CAPTURE_STATUS" "timed out save was reported as successful"
  assert_contains "$CAPTURE_OUTPUT" 'request remains pending' "timeout discarded a potentially active request"
  [[ -f "$request" ]] || fail "timeout removed the save request"
  run_capture "$BASH_BIN" "$CLI" save 60
  assert_eq 1 "$CAPTURE_STATUS" "timeout allowed an overlapping save"
  assert_contains "$CAPTURE_OUTPUT" 'already in progress' "timeout request no longer blocks another save"
}

test_cancel_races_and_recovery() {
  local request="$XDG_CONFIG_HOME/gsr-replay/save-request-time" lock="$XDG_CONFIG_HOME/gsr-replay/cancel-save.lock"
  local log="$CASE_DIR/systemctl.log" old_record now
  FAKE_SYSTEMCTL_STATE=active
  FAKE_SYSTEMCTL_STATE_FILE="$CASE_DIR/service-state"
  FAKE_SYSTEMCTL_LOG="$log"
  export FAKE_SYSTEMCTL_STATE FAKE_SYSTEMCTL_STATE_FILE FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  install_expected_service
  write_test_config screen 600 none false "$CASE_DIR/replays"
  printf 'active\n' >"$FAKE_SYSTEMCTL_STATE_FILE"
  now="$(date +%s)"
  old_record="$now|123:456"
  printf '%s\n' "$old_record" >"$request"
  exec 5>>"$lock"
  flock 5
  : >"$log"
  run_capture "$BASH_BIN" "$CLI" cancel-save
  assert_eq 1 "$CAPTURE_STATUS" "two cancellations were accepted concurrently"
  assert_not_contains "$(<"$log")" ' stop ' "second cancellation controlled recording"
  run_capture "$BASH_BIN" "$CLI" save
  assert_eq 1 "$CAPTURE_STATUS" "save was accepted during cancellation"
  assert_eq "$old_record" "$(<"$request")" "racing action replaced a pending request"
  flock -u 5
  exec 5>&-
  FAKE_CANCEL_HANG=true
  FAKE_MAINPID_CHANGE=true
  export FAKE_CANCEL_HANG FAKE_MAINPID_CHANGE
  : >"$log"
  run_capture "$BASH_BIN" "$CLI" cancel-save
  assert_eq 1 "$CAPTURE_STATUS" "changed recorder identity was ignored during cancellation"
  assert_not_contains "$(<"$log")" 'SIGKILL' "cancellation force killed a replacement recorder"
  assert_eq "$old_record" "$(<"$request")" "failed cancellation erased the save request"
  rm -f -- "$request"
  mkdir -p "$CASE_DIR/replays"
  printf '%s|inferred\0signature\0' "$now" >"$CASE_DIR/replays/.clip.mp4.gsr-replay-audio-pending"
  printf '%s\n' "$now" >"$XDG_CONFIG_HOME/gsr-replay/save-cancelled-time"
  run_capture "$BASH_BIN" "$CLI" status-json
  assert_contains "$CAPTURE_OUTPUT" '"saving":false' "cancelled recovery file kept the widget stuck saving"
}

test_status_starting() {
  FAKE_SYSTEMCTL_STATE=activating
  export FAKE_SYSTEMCTL_STATE
  make_fake_systemctl
  write_test_config screen 600 none false "$CASE_DIR/replays"
  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 0 "$CAPTURE_STATUS" "starting status failed"
  assert_contains "$CAPTURE_OUTPUT" '"class":"starting"' "starting recorder is not distinct from off"
  assert_contains "$CAPTURE_OUTPUT" '"seconds":600,"clip_seconds":600' "buffer and clip lengths are missing"
}

test_manual_recovery_resets_start_limit() {
  local systemctl_log="$CASE_DIR/systemctl.log" action
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_SYSTEMCTL_STATE=failed
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE
  make_fake_systemctl
  install_expected_service
  write_test_config screen 120 none false "$CASE_DIR/replays"

  for action in start restart toggle save; do
    : >"$systemctl_log"
    run_capture "$BASH_BIN" "$CLI" "$action"
    if [[ "$action" == save ]]; then
      assert_eq 1 "$CAPTURE_STATUS" "first save after failure must ask for buffer footage"
    else
      assert_eq 0 "$CAPTURE_STATUS" "manual $action failed: $CAPTURE_OUTPUT"
    fi
    assert_contains "$(<"$systemctl_log")" \
      $'--user reset-failed gsr-replay.service\n--user ' \
      "manual $action did not release the start limit before controlling the recorder"
  done

  : >"$systemctl_log"
  run_capture "$BASH_BIN" "$CLI" stop
  assert_eq 0 "$CAPTURE_STATUS" "manual stop failed: $CAPTURE_OUTPUT"
  assert_not_contains "$(<"$systemctl_log")" 'reset-failed' "stopping must not clear failure diagnostics"

  : >"$systemctl_log"
  FAKE_SYSTEMCTL_RESET_FAIL=true
  export FAKE_SYSTEMCTL_RESET_FAIL
  run_capture "$BASH_BIN" "$CLI" restart
  assert_eq 1 "$CAPTURE_STATUS" "reset failure should prevent a manual restart"
  assert_not_contains "$(<"$systemctl_log")" '--user restart ' "manual restart ignored a failed reset"
}

test_resume_recovers_active_buffer() {
  local systemctl_log="$CASE_DIR/systemctl.log" request_file="$XDG_CONFIG_HOME/gsr-replay/save-request-time"
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_BUSCTL_LOG="$CASE_DIR/busctl.log"
  FAKE_BUSCTL_EVENTS='b false'
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_LOG FAKE_BUSCTL_LOG FAKE_BUSCTL_EVENTS FAKE_SYSTEMCTL_STATE
  make_fake_systemctl
  make_fake_busctl
  install_expected_service

  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq 1 "$CAPTURE_STATUS" "a closed resume event stream must trigger reconnection"
  count_occurrences "$(<"$systemctl_log")" '--user --no-block --job-mode=fail try-restart gsr-replay.service'
  assert_eq 1 "$OCCURRENCES" "only the wake event should restart the recorder"
  count_occurrences "$(<"$systemctl_log")" '--user reset-failed gsr-replay.service'
  assert_eq 1 "$OCCURRENCES" "wake must reset the previous start limit"
  assert_not_contains "$(<"$systemctl_log")" '--user start ' "resume must not start a stopped recorder"
  assert_contains "$(<"$systemctl_log")" '--property=FragmentPath' "resume skipped unit validation"
  assert_file_contains "$FAKE_BUSCTL_LOG" \
    '--system --limit-messages=infinity wait org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager PrepareForSleep' \
    "resume listener must subscribe to logind without privileged monitoring"

  : >"$systemctl_log"
  FAKE_BUSCTL_EVENTS=$'b true extra\nb false extra\nfalse\ns false'
  export FAKE_BUSCTL_EVENTS
  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq '' "$(<"$systemctl_log")" "sleep or malformed events must not control the recorder"

  FAKE_BUSCTL_EVENTS='b false'
  FAKE_SYSTEMCTL_FRAGMENT="$CASE_DIR/foreign.service"
  export FAKE_BUSCTL_EVENTS FAKE_SYSTEMCTL_FRAGMENT
  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_not_contains "$(<"$systemctl_log")" 'try-restart' "resume restarted a shadowing recorder unit"
  unset FAKE_SYSTEMCTL_FRAGMENT

  : >"$systemctl_log"
  FAKE_RESUME_MONITOR_DROPINS="$CASE_DIR/foreign.conf"
  export FAKE_RESUME_MONITOR_DROPINS
  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_not_contains "$(<"$systemctl_log")" 'try-restart' "resume accepted a modified companion unit"

  # Starting a fresh recorder must also release a save left pending by a hang.
  write_test_config screen 120 none false "$CASE_DIR/replays"
  printf '%s|stale\n' "$(date +%s)" >"$request_file"
  mkdir -p "$HOME/.local/bin"
  cp "$CALLBACK" "$HOME/.local/bin/gsr-replay-callback"
  FAKE_GSR_LOG="$CASE_DIR/recorder.log"
  export FAKE_GSR_LOG
  make_fake_recorder
  run_capture "$BASH_BIN" "$CLI" run
  assert_eq 0 "$CAPTURE_STATUS" "fresh recorder failed: $CAPTURE_OUTPUT"
  [[ ! -e "$request_file" ]] || fail "recovery left a stale save request blocking new clips"
}

test_sleep_releases_gpu_before_wake() {
  FAKE_SYSTEMCTL_LOG="$CASE_DIR/systemctl.log"
  FAKE_SYSTEMCTL_STATE_FILE="$CASE_DIR/recorder-state"
  FAKE_INHIBIT_LOG="$CASE_DIR/inhibitor.log"
  FAKE_BUSCTL_EVENTS=$'b true\nb false'
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE_FILE FAKE_INHIBIT_LOG FAKE_BUSCTL_EVENTS
  printf 'active\n' >"$FAKE_SYSTEMCTL_STATE_FILE"
  make_fake_systemctl
  make_fake_busctl
  install_expected_service

  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq 1 "$CAPTURE_STATUS" "closed sleep event stream must reconnect: $CAPTURE_OUTPUT"
  assert_eq $'acquired\nrecorder-stopped\nreleased\nacquired\nreleased' "$(<"$FAKE_INHIBIT_LOG")" \
    "GPU must be released before releasing the sleep inhibitor; all inhibitors must be cleaned up"
  assert_contains "$(<"$FAKE_SYSTEMCTL_LOG")" '--user kill --kill-whom=main --signal=SIGINT gsr-replay.service' \
    "sleep must gracefully signal only the managed recorder"
  assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" '--user stop ' "sleep must keep the wake monitor alive"
  assert_contains "$(<"$FAKE_SYSTEMCTL_LOG")" '--user --no-block --job-mode=fail start gsr-replay.service' \
    "a recorder stopped for sleep must start after wake"

  # Explicit stop also stops the PartOf monitor and discards its resume intent.
  : >"$FAKE_SYSTEMCTL_LOG"
  FAKE_BUSCTL_EVENTS='b false'
  export FAKE_BUSCTL_EVENTS
  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" '--no-block' "a fresh monitor restarted an intentionally stopped recorder"

  : >"$FAKE_SYSTEMCTL_LOG"
  : >"$FAKE_INHIBIT_LOG"
  printf 'active\n' >"$FAKE_SYSTEMCTL_STATE_FILE"
  FAKE_BUSCTL_EVENTS='b true'
  FAKE_SYSTEMCTL_SLEEP_KILL_FAIL=true
  export FAKE_BUSCTL_EVENTS FAKE_SYSTEMCTL_SLEEP_KILL_FAIL
  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq 1 "$CAPTURE_STATUS" "failed recorder shutdown must be reported"
  assert_eq $'acquired\nreleased' "$(<"$FAKE_INHIBIT_LOG")" "failed shutdown leaked a sleep inhibitor"
  assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" '--no-block' "failed shutdown queued an unrequested start"

  : >"$FAKE_SYSTEMCTL_LOG"
  FAKE_INHIBIT_FAIL=true
  export FAKE_INHIBIT_FAIL
  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq 1 "$CAPTURE_STATUS" "unavailable inhibitor must fail closed"
  assert_contains "$CAPTURE_OUTPUT" 'Could not acquire the sleep delay lock' "inhibitor failure was not explained"
  assert_eq '' "$(<"$FAKE_SYSTEMCTL_LOG")" "recorder was signalled without a sleep delay lock"
}

test_capture_waits_for_device() {
  FAKE_CAPTURE_INFO_FILE="$CASE_DIR/capture-info"
  FAKE_CAPTURE_SLEEP_LOG="$CASE_DIR/sleep.log"
  FAKE_CAPTURE_PROBE_LOG="$CASE_DIR/probes.log"
  FAKE_BUSCTL_SLEEP_STATE_FILE="$CASE_DIR/sleep-state"
  FAKE_NVIDIA_RESUME_STATE_FILE="$CASE_DIR/nvidia-state"
  FAKE_CAPTURE_READY_INFO=$'display_server|wayland\ncard_path|/dev/dri/card2\nDP-4|1920x1080'
  export FAKE_CAPTURE_INFO_FILE FAKE_CAPTURE_SLEEP_LOG FAKE_CAPTURE_READY_INFO FAKE_CAPTURE_PROBE_LOG FAKE_BUSCTL_SLEEP_STATE_FILE FAKE_NVIDIA_RESUME_STATE_FILE
  printf 'b false\n' >"$FAKE_BUSCTL_SLEEP_STATE_FILE"
  printf 'inactive\n' >"$FAKE_NVIDIA_RESUME_STATE_FILE"
  make_fake_recorder
  make_fake_busctl
  make_fake_systemctl
  write_test_config DP-4 120 none false "$CASE_DIR/replays"
  cat >"$FAKE_BIN/sleep" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_CAPTURE_SLEEP_LOG"
count=$(wc -l <"$FAKE_CAPTURE_SLEEP_LOG")
if [[ -n "${FAKE_CAPTURE_READY_AFTER:-}" ]] && ((count == FAKE_CAPTURE_READY_AFTER)); then
  printf '%s\n' "$FAKE_CAPTURE_READY_INFO" >"$FAKE_CAPTURE_INFO_FILE"
  printf 'b false\n' >"$FAKE_BUSCTL_SLEEP_STATE_FILE"
  printf 'inactive\n' >"$FAKE_NVIDIA_RESUME_STATE_FILE"
fi
EOF
  chmod +x "$FAKE_BIN/sleep"

  printf 'display_server|wayland\ncard_path|\nDP-4|1920x1080\n' >"$FAKE_CAPTURE_INFO_FILE"
  FAKE_CAPTURE_READY_AFTER=2
  export FAKE_CAPTURE_READY_AFTER
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 0 "$CAPTURE_STATUS" "capture did not recover when its DRM card returned: $CAPTURE_OUTPUT"
  assert_eq $'1\n1' "$(<"$FAKE_CAPTURE_SLEEP_LOG")" "capture did not wait for device recovery"
  assert_eq $'probe\nprobe\nprobe' "$(<"$FAKE_CAPTURE_PROBE_LOG")" "capture readiness polling was incorrect"

  : >"$FAKE_CAPTURE_SLEEP_LOG"
  : >"$FAKE_CAPTURE_PROBE_LOG"
  printf 'b true\n' >"$FAKE_BUSCTL_SLEEP_STATE_FILE"
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 0 "$CAPTURE_STATUS" "capture did not wait for logind to finish sleep"
  assert_eq 'probe' "$(<"$FAKE_CAPTURE_PROBE_LOG")" "GPU was probed while logind was preparing sleep"
  assert_eq $'1\n1' "$(<"$FAKE_CAPTURE_SLEEP_LOG")" "sleep state was not respected"

  : >"$FAKE_CAPTURE_SLEEP_LOG"
  : >"$FAKE_CAPTURE_PROBE_LOG"
  printf 'activating\n' >"$FAKE_NVIDIA_RESUME_STATE_FILE"
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 0 "$CAPTURE_STATUS" "capture did not wait for NVIDIA resume to finish"
  assert_eq 'probe' "$(<"$FAKE_CAPTURE_PROBE_LOG")" "GPU was probed before NVIDIA completed its restore"
  assert_eq $'1\n1' "$(<"$FAKE_CAPTURE_SLEEP_LOG")" "NVIDIA restore state was not respected"

  unset FAKE_CAPTURE_READY_AFTER
  printf 'display_server|wayland\ncard_path|/dev/dri/card2\nDP-2|1920x1080\n' >"$FAKE_CAPTURE_INFO_FILE"
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 1 "$CAPTURE_STATUS" "capture accepted a missing configured monitor"
  assert_contains "$CAPTURE_OUTPUT" 'Capture device or display is still unavailable' "missing display error is unclear"

  printf '%s\n' "$FAKE_CAPTURE_READY_INFO" >"$FAKE_CAPTURE_INFO_FILE"
  FAKE_GSR_INFO_STATUS=1
  export FAKE_GSR_INFO_STATUS
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 1 "$CAPTURE_STATUS" "failed GPU probe was accepted despite its valid-looking output"
  unset FAKE_GSR_INFO_STATUS

  : >"$FAKE_CAPTURE_PROBE_LOG"
  FAKE_BUSCTL_PROPERTY_FAIL=true
  export FAKE_BUSCTL_PROPERTY_FAIL
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 1 "$CAPTURE_STATUS" "capture started with unknown sleep state"
  assert_eq '' "$(<"$FAKE_CAPTURE_PROBE_LOG")" "GPU was probed despite unreadable sleep state"
  unset FAKE_BUSCTL_PROPERTY_FAIL

  write_test_config portal 120 none false "$CASE_DIR/replays"
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 0 "$CAPTURE_STATUS" "portal capture should not require a DRM monitor"
  assert_eq '' "$(<"$FAKE_CAPTURE_PROBE_LOG")" "portal startup unnecessarily probed GPU capture"

  write_test_config focused 120 none false "$CASE_DIR/replays"
  printf 'display_server|x11\n' >"$FAKE_CAPTURE_INFO_FILE"
  run_capture "$BASH_BIN" "$CLI" wait-for-capture
  assert_eq 0 "$CAPTURE_STATUS" "X11 window capture should not require a DRM card"

  assert_file_contains "$ROOT_DIR/systemd/gsr-replay.service" 'ExecStartPre=%h/.local/bin/gsr-replay wait-for-capture' \
    "source service skips capture readiness"
  assert_file_contains "$ROOT_DIR/packaging/arch/gsr-replay.service" 'ExecStartPre=/usr/bin/gsr-replay wait-for-capture' \
    "packaged service skips capture readiness"
}

test_capture_waits_for_dpms() {
  local drm_root="$CASE_DIR/drm" info_file="$CASE_DIR/capture-info" connector
  connector="$drm_root/card2-DP-4"
  mkdir -p "$connector" "$drm_root/card2-DP-2"
  printf 'display_server|wayland\ncard_path|/dev/dri/card2\nDP-2|1920x1080\nDP-4|1920x1080\n' >"$info_file"
  # Expanded by the isolated bash process, not by this test runner.
  # shellcheck disable=SC2016
  local check='source "$1" help >/dev/null; GSR_REPLAY_MONITOR="$4"; capture_is_ready "$(cat "$2")" "$3"'

  printf 'enabled\n' >"$connector/enabled"
  printf 'Off\n' >"$connector/dpms"
  run_capture "$BASH_BIN" -c "$check" _ "$CLI" "$info_file" "$drm_root" DP-4
  assert_eq 1 "$CAPTURE_STATUS" "DPMS-off display was accepted while another display was awake"

  printf 'On\n' >"$connector/dpms"
  printf 'disabled\n' >"$connector/enabled"
  run_capture "$BASH_BIN" -c "$check" _ "$CLI" "$info_file" "$drm_root" DP-4
  assert_eq 1 "$CAPTURE_STATUS" "disabled scanout was accepted despite DPMS reporting On"

  printf 'enabled\n' >"$connector/enabled"
  run_capture "$BASH_BIN" -c "$check" _ "$CLI" "$info_file" "$drm_root" DP-4
  assert_eq 0 "$CAPTURE_STATUS" "capture did not recover after the display woke"

  printf 'Off\n' >"$connector/dpms"
  printf 'Off\n' >"$drm_root/card2-DP-2/dpms"
  run_capture "$BASH_BIN" -c "$check" _ "$CLI" "$info_file" "$drm_root" screen
  assert_eq 1 "$CAPTURE_STATUS" "whole-screen capture accepted only sleeping displays"
  printf 'On\n' >"$drm_root/card2-DP-2/dpms"
  run_capture "$BASH_BIN" -c "$check" _ "$CLI" "$info_file" "$drm_root" screen
  assert_eq 0 "$CAPTURE_STATUS" "whole-screen capture rejected an awake display"

  run_capture "$BASH_BIN" -c "$check" _ "$CLI" "$info_file" "$CASE_DIR/missing-sysfs" DP-4
  assert_eq 0 "$CAPTURE_STATUS" "drivers without DPMS attributes lost the --info fallback"
  printf 'display_server|x11\nDP-4|1920x1080\n' >"$info_file"
  run_capture "$BASH_BIN" -c "$check" _ "$CLI" "$info_file" "$drm_root" DP-4
  assert_eq 0 "$CAPTURE_STATUS" "X11 capture should not require matching DRM attributes"
}

test_capture_log_recovers_managed_recorder() {
  local input="$CASE_DIR/recorder-stderr" error state override
  error='gsr error: gsr_capture_kms_pre_capture: no drm found, capture will fail'
  FAKE_SYSTEMCTL_LOG="$CASE_DIR/systemctl.log"
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE
  make_fake_systemctl
  install_expected_service

  printf '%s\n%s\n%s\n' "$error" "$error" 'gsr info: later message' >"$input"
  run_capture "$BASH_BIN" "$CLI" capture-log 123 <"$input"
  assert_eq 0 "$CAPTURE_STATUS" "capture log monitor failed: $CAPTURE_OUTPUT"
  count_occurrences "$(<"$FAKE_SYSTEMCTL_LOG")" '--user --no-block --job-mode=fail try-restart gsr-replay.service'
  assert_eq 1 "$OCCURRENCES" "lost capture should request exactly one restart"
  assert_contains "$CAPTURE_OUTPUT" "$error" "original recorder error was hidden"
  assert_contains "$CAPTURE_OUTPUT" 'gsr info: later message' "logging stopped after recovery"
  assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" 'reset-failed' "capture recovery must respect start limits"

  for state in inactive deactivating failed activating; do
    : >"$FAKE_SYSTEMCTL_LOG"
    FAKE_SYSTEMCTL_STATE="$state"
    run_capture "$BASH_BIN" "$CLI" capture-log 123 <"$input"
    assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" 'try-restart' "capture monitor changed a $state buffer"
  done
  FAKE_SYSTEMCTL_STATE=active
  FAKE_SYSTEMCTL_MAIN_PID=456
  export FAKE_SYSTEMCTL_MAIN_PID
  : >"$FAKE_SYSTEMCTL_LOG"
  run_capture "$BASH_BIN" "$CLI" capture-log 123 <"$input"
  assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" 'try-restart' "old or manual recorder restarted a different MainPID"
  unset FAKE_SYSTEMCTL_MAIN_PID

  for override in FAKE_SYSTEMCTL_FRAGMENT FAKE_SYSTEMCTL_DROPINS FAKE_AUDIO_MONITOR_DROPINS FAKE_RESUME_MONITOR_DROPINS; do
    : >"$FAKE_SYSTEMCTL_LOG"
    export "$override=$CASE_DIR/foreign"
    run_capture "$BASH_BIN" "$CLI" capture-log 123 <"$input"
    assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" 'try-restart' "capture recovery accepted $override"
    assert_contains "$CAPTURE_OUTPUT" 'gsr info: later message' "validation failure closed recorder stderr"
    unset "$override"
  done
  install_expected_service
  FAKE_SYSTEMCTL_RESTART_FAIL=true
  export FAKE_SYSTEMCTL_RESTART_FAIL
  run_capture "$BASH_BIN" "$CLI" capture-log 123 <"$input"
  assert_contains "$CAPTURE_OUTPUT" 'automatic recovery of the lost capture failed' "rejected restart was not reported"
  assert_contains "$CAPTURE_OUTPUT" 'gsr info: later message' "rejected restart closed recorder stderr"

  : >"$FAKE_SYSTEMCTL_LOG"
  printf '%s\n' 'gsr info: update fps: 30, damage fps: 0' >"$input"
  run_capture "$BASH_BIN" "$CLI" capture-log 123 <"$input"
  assert_eq '' "$(<"$FAKE_SYSTEMCTL_LOG")" "healthy or static screen triggered service control"
  assert_contains "$CAPTURE_OUTPUT" 'damage fps: 0' "healthy capture log was lost"
}

test_resume_recovers_failed_buffer() {
  local systemctl_log="$CASE_DIR/systemctl.log" unit_dir unit
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_BUSCTL_EVENTS='b false'
  FAKE_SYSTEMCTL_STATE=failed
  export FAKE_SYSTEMCTL_LOG FAKE_BUSCTL_EVENTS FAKE_SYSTEMCTL_STATE
  make_fake_systemctl
  make_fake_busctl
  install_expected_service

  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq 1 "$CAPTURE_STATUS" "closed wake stream must reconnect"
  assert_contains "$(<"$systemctl_log")" \
    $'--user reset-failed gsr-replay.service\n--user --no-block --job-mode=fail start gsr-replay.service' \
    "failed recorder must get a fresh start budget and restart without replacing a pending stop"
  assert_not_contains "$(<"$systemctl_log")" 'try-restart' "try-restart cannot recover failed units"

  for unit_dir in systemd packaging/arch; do
    unit="$(<"$ROOT_DIR/$unit_dir/gsr-replay-resume-monitor.service")"
    assert_not_contains "$unit" 'BindsTo=' "wake monitor must survive a recorder failure"
    assert_contains "$unit" 'PartOf=gsr-replay.service graphical-session.target' \
      "wake monitor must stop on explicit user stop and logout"
    unit="$(<"$ROOT_DIR/$unit_dir/gsr-replay.service")"
    assert_contains "$unit" 'RestartSec=15' "device recovery retries are too closely spaced"
    assert_contains "$unit" 'StartLimitBurst=10' "device recovery must allow slow wakeups"
    assert_contains "$unit" 'RestartPreventExitStatus=78' "permanent failures must still stop retries"
  done

  : >"$systemctl_log"
  FAKE_SYSTEMCTL_RESET_FAIL=true
  export FAKE_SYSTEMCTL_RESET_FAIL
  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq 1 "$CAPTURE_STATUS" "reset failure must fail closed"
  assert_not_contains "$(<"$systemctl_log")" '--no-block' "restart was queued after a failed reset"
}

test_resume_preserves_stopped_buffer() {
  local systemctl_log="$CASE_DIR/systemctl.log" state
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_BUSCTL_EVENTS=$'b true\nb false'
  export FAKE_SYSTEMCTL_LOG FAKE_BUSCTL_EVENTS
  make_fake_systemctl
  make_fake_busctl
  install_expected_service

  for state in inactive deactivating unavailable; do
    : >"$systemctl_log"
    FAKE_SYSTEMCTL_STATE="$state"
    export FAKE_SYSTEMCTL_STATE
    run_capture "$BASH_BIN" "$CLI" resume-monitor
    assert_eq 1 "$CAPTURE_STATUS" "a closed or unreadable event stream must reconnect"
    assert_not_contains "$(<"$systemctl_log")" '--no-block' "wake controlled a $state recorder"
    assert_not_contains "$(<"$systemctl_log")" 'reset-failed' "wake reset a $state recorder"
  done
}

test_resume_diagnostics() {
  FAKE_SYSTEMCTL_LOG="$CASE_DIR/systemctl.log"
  FAKE_SYSTEMCTL_STATE=active
  FAKE_BUSCTL_WAIT_SUPPORTED=false
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE FAKE_BUSCTL_WAIT_SUPPORTED
  make_fake_systemctl
  make_fake_busctl
  install_expected_service
  make_fake_recorder
  make_fake_ffprobe
  write_test_config portal 120 none false "$CASE_DIR/replays"
  mkdir -p "$HOME/.local/bin"
  cp "$CALLBACK" "$HOME/.local/bin/gsr-replay-callback"

  run_capture "$BASH_BIN" "$CLI" resume-monitor
  assert_eq 0 "$CAPTURE_STATUS" "old systemd should disable recovery without a restart loop"
  assert_contains "$CAPTURE_OUTPUT" 'systemd 257 or newer' "unsupported recovery needs a clear explanation"
  [[ ! -e "$FAKE_SYSTEMCTL_LOG" ]] || fail "unsupported recovery controlled the recorder"

  run_capture "$BASH_BIN" "$CLI" doctor
  assert_contains "$CAPTURE_OUTPUT" 'Resume recovery' "doctor omitted unavailable wake recovery"
  assert_contains "$CAPTURE_OUTPUT" 'systemd 257 or newer' "doctor missed the missing busctl wait capability"

  FAKE_BUSCTL_WAIT_SUPPORTED=true
  FAKE_RESUME_MONITOR_STATE=failed
  export FAKE_BUSCTL_WAIT_SUPPORTED FAKE_RESUME_MONITOR_STATE
  run_capture "$BASH_BIN" "$CLI" doctor
  assert_contains "$CAPTURE_OUTPUT" 'Monitor inactive' "doctor missed a stopped wake monitor"
}

test_callback_notifications() {
  local notify_log="$CASE_DIR/notify.log"
  local installed_dir="$HOME/.local/bin"
  local output_dir="$CASE_DIR/replays"
  local replay_file="$output_dir/a replay clip.mp4"
  local second_file="$output_dir/notifications-disabled.mp4"
  local expected_notify first_log ffmpeg_log="$CASE_DIR/ffmpeg.log" end_time

  mkdir -p "$output_dir"
  : >"$notify_log"
  printf 'saved replay\n' >"$replay_file"
  printf 'saved replay\n' >"$second_file"
  FAKE_NOTIFY_LOG="$notify_log"
  export FAKE_NOTIFY_LOG
  make_fake_notify_send
  FAKE_FFMPEG_LOG="$ffmpeg_log"
  FAKE_FFPROBE_LOG="$CASE_DIR/ffprobe.log"
  export FAKE_FFMPEG_LOG FAKE_FFPROBE_LOG
  make_fake_ffmpeg
  mkdir -p "$installed_dir" || fail "could not create callback installation directory"
  cp "$CLI" "$installed_dir/gsr-replay"
  cp "$CALLBACK" "$installed_dir/gsr-replay-callback"
  chmod +x "$installed_dir/gsr-replay" "$installed_dir/gsr-replay-callback"
  write_test_config screen 120 default_output true "$output_dir"

  run_capture "$installed_dir/gsr-replay-callback" "$replay_file"
  assert_eq 0 "$CAPTURE_STATUS" "callback failed for a saved replay: $CAPTURE_OUTPUT"
  assert_eq '' "$CAPTURE_OUTPUT" "callback unexpectedly wrote output"
  expected_notify="$(printf '<%s>\n' \
    '--app-name=GSR Replay' \
    '--urgency=normal' \
    '--expire-time=7000' \
    'Replay clip saved' \
    "$replay_file")"
  first_log="$(<"$notify_log")"
  assert_eq "$expected_notify" "$first_log" "callback save notification is incorrect"
  assert_contains "$(<"$ffmpeg_log")" $'<-map>\n<0:a:0>' "line out should keep only desktop audio"
  assert_not_contains "$(<"$ffmpeg_log")" 'amix=' "line out unexpectedly mixed microphone audio"
  count_occurrences "$(<"$FAKE_FFPROBE_LOG")" '.mp4'
  assert_eq 3 "$OCCURRENCES" "audio finalization should probe the source twice and the result once"

  run_capture "$installed_dir/gsr-replay-callback" "$CASE_DIR/missing.mp4"
  assert_eq 0 "$CAPTURE_STATUS" "callback should ignore a missing replay file"
  assert_eq "$first_log" "$(<"$notify_log")" "callback notified for a missing replay file"

  write_test_config screen 120 default_output false "$output_dir"
  end_time="$(stat -c %W -- "$second_file")"
  [[ "$end_time" =~ ^[0-9]+$ && "$end_time" -gt 0 ]] || end_time="$(stat -c %Y -- "$second_file")"
  printf '%s|%s\n' \
    "$((end_time - 200))" desktop-only \
    "$((end_time - 100))" desktop-with-microphone \
    "$((end_time - 70))" desktop-only \
    "$((end_time - 50))" desktop-with-microphone \
    "$((end_time - 10))" desktop-only >"$XDG_CONFIG_HOME/gsr-replay/audio-state.log"
  printf '%s|test\n' "$end_time" >"$XDG_CONFIG_HOME/gsr-replay/save-request-time"
  run_capture "$installed_dir/gsr-replay-callback" "$second_file"
  assert_eq 0 "$CAPTURE_STATUS" "callback failed when notifications were disabled"
  assert_eq "$first_log" "$(<"$notify_log")" "callback ignored the notifications setting"
  [[ ! -e "$XDG_CONFIG_HOME/gsr-replay/save-request-time" ]] || fail "matching callback left its save request behind"
  assert_contains "$(<"$ffmpeg_log")" 'between(t,20,50) + between(t,70,110)' \
    "callback did not limit microphone audio to headphone intervals"
}

test_saved_media_validation() {
  local output_dir="$CASE_DIR/replays" variant clip
  mkdir -p "$output_dir"
  write_test_config screen 120 default_output false "$output_dir"
  FAKE_FFMPEG_LOG="$CASE_DIR/ffmpeg.log"
  export FAKE_FFMPEG_LOG
  make_fake_ffmpeg

  for variant in probe-error missing-video extra-audio invalid-duration missing-final-audio; do
    clip="$output_dir/$variant.mp4"
    printf 'original clip\n' >"$clip"
    FAKE_FFPROBE_FAIL_FILE=__never__
    FAKE_FFPROBE_VIDEO_STREAMS=1
    FAKE_FFPROBE_AUDIO_STREAMS=2
    FAKE_FFPROBE_DURATION=120.0
    FAKE_FFPROBE_TEMP_AUDIO_STREAMS=1
    case "$variant" in
      probe-error) FAKE_FFPROBE_FAIL_FILE="$variant.mp4" ;;
      missing-video) FAKE_FFPROBE_VIDEO_STREAMS=0 ;;
      extra-audio) FAKE_FFPROBE_AUDIO_STREAMS=3 ;;
      invalid-duration) FAKE_FFPROBE_DURATION=N/A ;;
      missing-final-audio) FAKE_FFPROBE_TEMP_AUDIO_STREAMS=0 ;;
    esac
    export FAKE_FFPROBE_FAIL_FILE FAKE_FFPROBE_VIDEO_STREAMS FAKE_FFPROBE_AUDIO_STREAMS
    export FAKE_FFPROBE_DURATION FAKE_FFPROBE_TEMP_AUDIO_STREAMS
    run_capture "$BASH_BIN" "$CLI" saved "$clip" replay
    assert_eq 1 "$CAPTURE_STATUS" "callback accepted $variant media"
    assert_eq 'original clip' "$(<"$clip")" "callback changed the original after $variant"
  done

  FAKE_FFPROBE_TEMP_AUDIO_STREAMS=1
  for FAKE_FFPROBE_AUDIO_STREAMS in 0 1; do
    clip="$output_dir/$FAKE_FFPROBE_AUDIO_STREAMS-audio.mp4"
    printf 'valid clip\n' >"$clip"
    : >"$FAKE_FFMPEG_LOG"
    run_capture "$BASH_BIN" "$CLI" saved "$clip" replay
    assert_eq 0 "$CAPTURE_STATUS" "callback rejected a clip with $FAKE_FFPROBE_AUDIO_STREAMS audio streams"
    [[ ! -s "$FAKE_FFMPEG_LOG" ]] || fail "callback unnecessarily remuxed a clip with at most one audio stream"
  done
}

test_delayed_replay_archiving() {
  local staging="$CASE_DIR/staging"
  local archive="$CASE_DIR/archive"
  local old_clip="$staging/old clip.mp4"
  local fresh_clip="$staging/fresh clip.mp4"
  local unavailable_clip="$staging/waits for disk.mp4"

  FAKE_FFPROBE_AUDIO_STREAMS=1
  export FAKE_FFPROBE_AUDIO_STREAMS
  make_fake_ffprobe
  make_fake_findmnt
  FAKE_FINDMNT_ARCHIVE_PREFIX="$archive"
  FAKE_FINDMNT_ARCHIVE_UUID=A1B2-C3D4
  export FAKE_FINDMNT_ARCHIVE_PREFIX FAKE_FINDMNT_ARCHIVE_UUID
  mkdir -p "$staging" "$archive"
  printf 'new version\n' >"$old_clip"
  printf 'fresh\n' >"$fresh_clip"
  printf 'existing version\n' >"$archive/old clip.mp4"
  touch -d '31 minutes ago' "$old_clip"
  write_test_config screen 120 none false "$staging" disk 12345 '' "$archive" 1800
  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 1 "$CAPTURE_STATUS" "archive storage without a pinned filesystem UUID should be rejected"
  assert_contains "$CAPTURE_OUTPUT" 'must have a required filesystem UUID' "missing archive UUID error is unclear"
  [[ -e "$old_clip" ]] || fail "archive moved a clip without a pinned filesystem UUID"

  write_test_config screen 120 none false "$staging" disk 12345 '' "$archive" 01800 A1B2-C3D4

  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 0 "$CAPTURE_STATUS" "archiving due replay clips failed: $CAPTURE_OUTPUT"
  [[ ! -e "$old_clip" ]] || fail "due replay clip remained in staging"
  assert_eq 'existing version' "$(<"$archive/old clip.mp4")" "archive collision overwrote an existing clip"
  assert_eq 'new version' "$(<"$archive/old clip (1).mp4")" "archive collision did not preserve the due clip"
  [[ -e "$fresh_clip" ]] || fail "fresh replay clip was archived before its delay elapsed"

  printf 'waiting\n' >"$unavailable_clip"
  touch -d '31 minutes ago' "$unavailable_clip"
  FAKE_FINDMNT_ARCHIVE_UUID=FFFF-0000
  export FAKE_FINDMNT_ARCHIVE_UUID
  write_test_config screen 120 none false "$staging" disk 12345 '' "$archive" 1800 A1B2-C3D4
  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 0 "$CAPTURE_STATUS" "unavailable archive filesystem should be retried later"
  [[ -e "$unavailable_clip" ]] || fail "clip was deleted while archive filesystem was unavailable"
  [[ ! -e "$archive/waits for disk.mp4" ]] || fail "clip was archived to the wrong filesystem"
}

test_archive_recovers_idempotently() {
  local staging="$CASE_DIR/staging" archive="$CASE_DIR/archive"
  local source="$staging/clip.mp4" queued="$staging/queued.mp4"
  local duplicate="$staging/duplicate.mp4" unsafe="$staging/unsafe.mp4"
  local stale_part="$archive/.gsr-replay.abcd.part" outside="$CASE_DIR/outside.mp4"
  local pending="$staging/.clip.mp4.gsr-replay-archive-pending"
  local queued_pending="$staging/.queued.mp4.gsr-replay-archive-pending"
  local unsafe_pending="$staging/.unsafe.mp4.gsr-replay-archive-pending"
  local orphan_pending="$staging/.missing.mp4.gsr-replay-archive-pending"
  local orphan_audio_pending="$staging/.missing.mp4.gsr-replay-audio-pending"
  local archive_identity

  FAKE_FFPROBE_AUDIO_STREAMS=1
  export FAKE_FFPROBE_AUDIO_STREAMS
  make_fake_ffprobe
  make_fake_findmnt
  FAKE_FINDMNT_ARCHIVE_PREFIX="$archive"
  FAKE_FINDMNT_ARCHIVE_UUID=A1B2-C3D4
  export FAKE_FINDMNT_ARCHIVE_PREFIX FAKE_FINDMNT_ARCHIVE_UUID
  mkdir -p "$staging" "$archive"
  printf 'new version\n' >"$source"
  printf 'queued version\n' >"$queued"
  printf 'same legitimate content\n' >"$duplicate"
  printf 'unsafe marker content\n' >"$unsafe"
  printf 'old version\n' >"$archive/clip.mp4"
  cp "$source" "$archive/clip (1).mp4"
  cp "$duplicate" "$archive/duplicate.mp4"
  printf 'outside remains unchanged\n' >"$outside"
  printf 'interrupted copy\n' >"$stale_part"
  touch -d '31 minutes ago' "$source" "$queued" "$duplicate" "$unsafe"
  archive_identity="$(printf '%s\n%s' "$(realpath -e -- "$archive")" 'a1b2-c3d4')"
  printf '%s\0%s\0%s\0' "$(stat -c '%d:%i:%s:%y:%z' -- "$source")" 'clip (1).mp4' "$archive_identity" \
    >"$pending"
  printf '%s\0%s\0%s\0' "$(stat -c '%d:%i:%s:%y:%z' -- "$queued")" 'queued.mp4' "$archive_identity" \
    >"$queued_pending"
  printf '%s\0%s\0%s\0' "$(stat -c '%d:%i:%s:%y:%z' -- "$unsafe")" '../outside.mp4' "$archive_identity" \
    >"$unsafe_pending"
  printf 'orphaned transaction\n' >"$orphan_pending"
  printf 'orphaned audio recovery\n' >"$orphan_audio_pending"
  write_test_config screen 120 none false "$staging" disk 12345 '' "$archive" 1800 A1B2-C3D4

  # Recovery of a published clip must succeed even when another copy cannot be
  # written. Other clips still need their normal copy and collision handling.
  FAKE_ARCHIVE_RECOVERED_SOURCE="$source"
  FAKE_ARCHIVE_REAL_CP="$(command -v cp)"
  export FAKE_ARCHIVE_RECOVERED_SOURCE FAKE_ARCHIVE_REAL_CP
  cat >"$FAKE_BIN/cp" <<'EOF'
#!/usr/bin/env bash
for argument in "$@"; do
  if [[ "$argument" == "$FAKE_ARCHIVE_RECOVERED_SOURCE" ]]; then
    printf 'A redundant copy of the recovered clip cannot be written.\n' >&2
    exit 1
  fi
done
exec "$FAKE_ARCHIVE_REAL_CP" "$@"
EOF
  chmod +x "$FAKE_BIN/cp"

  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 0 "$CAPTURE_STATUS" "archive recovery failed: $CAPTURE_OUTPUT"
  [[ ! -e "$source" ]] || fail "idempotent recovery left the staged clip behind"
  [[ ! -e "$pending" ]] || fail "idempotent recovery left its transaction marker behind"
  [[ ! -e "$stale_part" ]] || fail "archive recovery left a stale partial copy"
  [[ ! -e "$archive/clip (2).mp4" ]] || fail "archive recovery duplicated an already copied collision"
  [[ ! -e "$queued" && ! -e "$queued_pending" ]] || fail "pre-copy transaction recovery left staging state behind"
  assert_eq 'queued version' "$(<"$archive/queued.mp4")" "pre-copy transaction recovery lost the queued clip"
  [[ ! -e "$duplicate" ]] || fail "legitimate duplicate clip remained in staging"
  assert_eq 'same legitimate content' "$(<"$archive/duplicate (1).mp4")" \
    "an identical clip without a transaction marker was incorrectly discarded"
  [[ ! -e "$unsafe" && ! -e "$unsafe_pending" ]] || fail "invalid transaction marker was not replaced safely"
  assert_eq 'unsafe marker content' "$(<"$archive/unsafe.mp4")" "invalid marker recovery lost its source clip"
  assert_eq 'outside remains unchanged' "$(<"$outside")" "invalid marker escaped the archive directory"
  [[ ! -e "$orphan_pending" ]] || fail "orphaned archive transaction marker was not cleaned"
  [[ ! -e "$orphan_audio_pending" ]] || fail "orphaned audio recovery marker was not cleaned"
}

test_archive_checks_source_and_continues() {
  local staging="$CASE_DIR/staging" archive="$CASE_DIR/archive"
  local first="$staging/first.mp4" second="$staging/second.mp4"

  FAKE_FFPROBE_AUDIO_STREAMS=1
  export FAKE_FFPROBE_AUDIO_STREAMS
  make_fake_ffprobe
  mkdir -p "$staging" "$archive"
  printf 'first\n' >"$first"
  printf 'second\n' >"$second"
  touch -d '31 minutes ago' "$first" "$second"
  make_fake_findmnt
  FAKE_FINDMNT_SOURCE_PREFIX="$staging"
  FAKE_FINDMNT_ARCHIVE_PREFIX="$archive"
  FAKE_FINDMNT_SOURCE_UUID=WRONG
  FAKE_FINDMNT_ARCHIVE_UUID=A1B2-C3D4
  export FAKE_FINDMNT_SOURCE_PREFIX FAKE_FINDMNT_ARCHIVE_PREFIX FAKE_FINDMNT_SOURCE_UUID FAKE_FINDMNT_ARCHIVE_UUID
  write_test_config screen 120 none false "$staging" disk 12345 CAFE-BABE "$archive" 1800 A1B2-C3D4

  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 0 "$CAPTURE_STATUS" "unavailable staging filesystem should be retried later"
  [[ -e "$first" && -e "$second" ]] || fail "archive removed a clip from the wrong staging filesystem"
  [[ ! -e "$archive/first.mp4" && ! -e "$archive/second.mp4" ]] || fail "archive copied from the wrong staging filesystem"

  FAKE_FINDMNT_SOURCE_UUID=CAFE-BABE
  export FAKE_FINDMNT_SOURCE_UUID
  FAKE_FFPROBE_NO_VIDEO_FILE=first.mp4
  export FAKE_FFPROBE_NO_VIDEO_FILE
  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 1 "$CAPTURE_STATUS" "one failed clip should make the archive run fail"
  [[ -e "$first" ]] || fail "failed archive source was deleted"
  [[ -f "$archive/second.mp4" ]] || fail "archive stopped before processing the later valid clip"
}

test_audio_failure_is_retried_before_archive() {
  local staging="$CASE_DIR/staging" archive="$CASE_DIR/archive"
  local clip="$CASE_DIR/staging/Replay_2026-08-13_10-00-00.mp4"
  local restart_clip="$CASE_DIR/staging/Replay_2026-08-13_11-00-00.mp4"
  local pending="$CASE_DIR/staging/.Replay_2026-08-13_10-00-00.mp4.gsr-replay-audio-pending"
  local ffmpeg_log="$CASE_DIR/ffmpeg.log"

  mkdir -p "$staging" "$archive"
  printf 'two-track clip\n' >"$clip"
  touch -d '31 minutes ago' "$clip"
  FAKE_FFMPEG_LOG="$ffmpeg_log"
  FAKE_FFMPEG_FAIL=true
  export FAKE_FFMPEG_LOG FAKE_FFMPEG_FAIL
  make_fake_ffmpeg
  make_fake_findmnt
  FAKE_FINDMNT_ARCHIVE_PREFIX="$archive"
  FAKE_FINDMNT_ARCHIVE_UUID=A1B2-C3D4
  export FAKE_FINDMNT_ARCHIVE_PREFIX FAKE_FINDMNT_ARCHIVE_UUID
  write_test_config screen 120 default_output false "$staging" disk 12345 '' "$archive" 1800 A1B2-C3D4

  run_capture "$BASH_BIN" "$CLI" saved "$clip" replay
  assert_eq 1 "$CAPTURE_STATUS" "failed audio processing should fail the callback"
  [[ -e "$clip" && -f "$pending" ]] || fail "failed audio processing did not leave recoverable state"
  printf 'replacement bytes\n' >>"$clip"
  touch -d '31 minutes ago' "$clip"
  write_test_config screen 120 none false "$staging" disk 12345 '' "$archive" 1800 A1B2-C3D4

  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 1 "$CAPTURE_STATUS" "archive should not move a clip with failed audio processing"
  [[ -e "$clip" && ! -e "$archive/$(basename -- "$clip")" ]] || fail "archive moved an unprocessed two-track clip"

  FAKE_FFMPEG_FAIL=false
  export FAKE_FFMPEG_FAIL
  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 0 "$CAPTURE_STATUS" "archive did not retry completed audio processing: $CAPTURE_OUTPUT"
  [[ ! -e "$clip" && ! -e "$pending" ]] || fail "audio recovery left staging state behind"
  [[ -f "$archive/$(basename -- "$clip")" ]] || fail "audio-recovered clip was not archived"

  printf 'two-track clip saved before restart\n' >"$restart_clip"
  touch -d '31 minutes ago' "$restart_clip"
  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 0 "$CAPTURE_STATUS" "archive did not recover a two-track clip without callback state: $CAPTURE_OUTPUT"
  [[ ! -e "$restart_clip" ]] || fail "restart-recovered clip remained in staging"
  [[ -f "$archive/$(basename -- "$restart_clip")" ]] || fail "restart-recovered clip was not archived"
}

test_save_requests_are_serialized() {
  local systemctl_log="$CASE_DIR/systemctl.log" request_file="$XDG_CONFIG_HOME/gsr-replay/save-request-time"
  local delayed_clip="$CASE_DIR/replays/Replay_2000-01-01_00-00-00.mp4" request_before

  : >"$systemctl_log"
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE
  make_fake_systemctl
  install_expected_service
  write_test_config screen 120 default_output false "$CASE_DIR/replays"

  run_capture "$BASH_BIN" "$CLI" save
  assert_eq 0 "$CAPTURE_STATUS" "first replay save request failed: $CAPTURE_OUTPUT"
  [[ -f "$request_file" ]] || fail "first replay save did not persist request state"
  run_capture "$BASH_BIN" "$CLI" save
  assert_eq 1 "$CAPTURE_STATUS" "a second in-flight replay save should be rejected"
  assert_contains "$CAPTURE_OUTPUT" 'already in progress' "duplicate save error is unclear"

  FAKE_FFPROBE_AUDIO_STREAMS=1
  export FAKE_FFPROBE_AUDIO_STREAMS
  make_fake_ffprobe
  printf 'delayed old callback\n' >"$delayed_clip"
  request_before="$(<"$request_file")"
  run_capture "$BASH_BIN" "$CLI" saved "$delayed_clip" replay
  assert_eq 0 "$CAPTURE_STATUS" "delayed callback failed unexpectedly: $CAPTURE_OUTPUT"
  assert_eq "$request_before" "$(<"$request_file")" "delayed callback consumed a newer save request"

  rm -f -- "$request_file"
  FAKE_SYSTEMCTL_KILL_FAIL=true
  export FAKE_SYSTEMCTL_KILL_FAIL
  run_capture "$BASH_BIN" "$CLI" save
  assert_eq 1 "$CAPTURE_STATUS" "a failed recorder signal should fail the save command"
  [[ ! -e "$request_file" ]] || fail "failed recorder signal left a blocking save request"
}

test_save_filename_collision() {
  local clip="$CASE_DIR/replays/Replay_2001-02-03_04-05-06.mp4" variant
  FAKE_SYSTEMCTL_STATE=active
  FAKE_SYSTEMCTL_LOG="$CASE_DIR/systemctl.log"
  export FAKE_SYSTEMCTL_STATE FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  install_expected_service
  write_test_config screen 120 none false "$CASE_DIR/replays"
  mkdir -p "$CASE_DIR/replays"
  cat >"$FAKE_BIN/date" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == '+%Y-%m-%d_%H-%M-%S' ]]; then
  printf '2001-02-03_04-05-06\n'
else
  exec /usr/bin/date "$@"
fi
EOF
  chmod +x "$FAKE_BIN/date"
  printf 'previous clip\n' >"$CASE_DIR/previous"
  for variant in file symlink; do
    if [[ "$variant" == file ]]; then cp "$CASE_DIR/previous" "$clip"; else ln -s "$CASE_DIR/previous" "$clip"; fi
    run_capture "$BASH_BIN" "$CLI" save
    assert_eq 1 "$CAPTURE_STATUS" "save accepted a colliding output: $variant"
    assert_contains "$CAPTURE_OUTPUT" 'already exists for this second' "collision error is unclear"
    assert_files_equal "$CASE_DIR/previous" "$clip" "previous clip was changed"
    [[ ! -e "$XDG_CONFIG_HOME/gsr-replay/save-request-time" ]] || fail "collision left a save request"
    assert_not_contains "$(<"$FAKE_SYSTEMCTL_LOG")" 'SIGUSR1' "collision still signalled the recorder"
    rm -f -- "$clip"
  done
}

test_state_lock_symlinks_are_rejected() {
  local staging="$CASE_DIR/staging" archive="$CASE_DIR/archive"
  local clip="$staging/clip.mp4" target="$CASE_DIR/do-not-touch"

  FAKE_FFPROBE_AUDIO_STREAMS=1
  export FAKE_FFPROBE_AUDIO_STREAMS
  make_fake_ffprobe
  mkdir -p "$staging" "$archive" "$XDG_CONFIG_HOME/gsr-replay"
  printf 'clip\n' >"$clip"
  printf 'unchanged\n' >"$target"
  touch -d '31 minutes ago' "$clip"
  ln -s "$target" "$XDG_CONFIG_HOME/gsr-replay/archive.lock"
  write_test_config screen 120 none false "$staging" disk 12345 '' "$archive" 1800 A1B2-C3D4

  run_capture "$BASH_BIN" "$CLI" archive
  assert_eq 1 "$CAPTURE_STATUS" "archive should reject a symlinked state lock"
  assert_eq 'unchanged' "$(<"$target")" "archive lock handling modified the symlink target"
  [[ -e "$clip" ]] || fail "archive moved a clip without acquiring its trusted lock"
}

test_auxiliary_units_are_validated() {
  local overriding_timer="$CASE_DIR/override-archive.timer"

  make_fake_systemctl
  install_expected_service
  write_test_config screen 120 none false "$CASE_DIR/replays"
  FAKE_AUDIO_MONITOR_DROPINS="$CASE_DIR/audio-override.conf"
  export FAKE_AUDIO_MONITOR_DROPINS
  run_capture "$BASH_BIN" "$CLI" start
  assert_eq 1 "$CAPTURE_STATUS" "an audio-monitor drop-in should block replay service control"
  assert_contains "$CAPTURE_OUTPUT" 'loaded audio monitor service has unsupported drop-ins' \
    "audio-monitor unit validation did not identify the override"

  FAKE_AUDIO_MONITOR_DROPINS=""
  FAKE_ARCHIVE_TIMER_FRAGMENT="$overriding_timer"
  export FAKE_AUDIO_MONITOR_DROPINS FAKE_ARCHIVE_TIMER_FRAGMENT
  printf '[Timer]\nOnCalendar=daily\n' >"$overriding_timer"
  mkdir -p "$CASE_DIR/archive"
  write_test_config screen 120 none false "$CASE_DIR/replays" disk 12345 '' "$CASE_DIR/archive" 1800 A1B2-C3D4
  run_capture "$BASH_BIN" "$CLI" doctor
  assert_eq 1 "$CAPTURE_STATUS" "doctor should reject a shadowing archive timer"
  assert_contains "$CAPTURE_OUTPUT" "Loaded from $overriding_timer" \
    "doctor did not identify the effective archive timer"
}

test_waybar_json() {
  local monitor='DP-"1\test'
  local expected expected_status

  make_fake_systemctl
  write_test_config "$monitor" 120 default_output true "$CASE_DIR/replays"

  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_STATE
  run_capture "$BASH_BIN" "$CLI" waybar
  assert_eq 0 "$CAPTURE_STATUS" "active Waybar status failed: $CAPTURE_OUTPUT"
  assert_waybar_json "$CAPTURE_OUTPUT"
  expected='{"text":"●","alt":"active","tooltip":"Replay buffer is active\nDisplay: DP-\"1\\test\nBuffer: 2 minutes\nLeft-click: Save clip\nRight-click: Stop","class":"active"}'
  assert_eq "$expected" "$CAPTURE_OUTPUT" "active Waybar JSON is incorrect or improperly escaped"

  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 0 "$CAPTURE_STATUS" "desktop-neutral JSON status failed: $CAPTURE_OUTPUT"
  expected_status='{"text":"REC","alt":"active","tooltip":"Replay buffer is active\nDisplay: DP-\"1\\test\nBuffer: 2 minutes\nLeft-click: Save clip\nRight-click: Stop","class":"active","seconds":120,"clip_seconds":120,"monitor":"DP-\"1\\test","resolution":"1280x720","fps":60,"saving":false}'
  assert_eq "$expected_status" "$CAPTURE_OUTPUT" "status-json changed its desktop-neutral text contract"

  FAKE_SYSTEMCTL_STATE=inactive
  export FAKE_SYSTEMCTL_STATE
  run_capture "$BASH_BIN" "$CLI" waybar
  assert_eq 0 "$CAPTURE_STATUS" "inactive Waybar status failed: $CAPTURE_OUTPUT"
  assert_waybar_json "$CAPTURE_OUTPUT"
  expected='{"text":"●","alt":"inactive","tooltip":"Replay buffer is off\nRight-click: Start","class":"inactive"}'
  assert_eq "$expected" "$CAPTURE_OUTPUT" "inactive Waybar JSON is incorrect"

  FAKE_SYSTEMCTL_STATE=failed
  export FAKE_SYSTEMCTL_STATE
  run_capture "$BASH_BIN" "$CLI" waybar
  assert_eq 0 "$CAPTURE_STATUS" "failed Waybar status failed: $CAPTURE_OUTPUT"
  assert_waybar_json "$CAPTURE_OUTPUT"
  expected='{"text":"●","alt":"failed","tooltip":"Replay buffer failed\nRight-click: Start again","class":"failed"}'
  assert_eq "$expected" "$CAPTURE_OUTPUT" "failed Waybar JSON is incorrect"
}

test_service_fragment_mismatch() {
  local expected_service="$XDG_CONFIG_HOME/systemd/user/gsr-replay.service"
  local overriding_service="$CASE_DIR/legacy-gsr-replay.service"

  make_fake_systemctl
  mkdir -p "$(dirname -- "$expected_service")"
  printf '[Service]\nExecStart=/bin/true\n' >"$expected_service"
  printf '[Service]\nExecStart=/bin/false\n' >"$overriding_service"
  FAKE_SYSTEMCTL_FRAGMENT="$overriding_service"
  export FAKE_SYSTEMCTL_FRAGMENT
  write_test_config screen 120 none false "$CASE_DIR/replays"

  run_capture "$BASH_BIN" "$CLI" start
  assert_eq 1 "$CAPTURE_STATUS" "a shadowing user unit should block service control"
  assert_contains "$CAPTURE_OUTPUT" "The loaded user service is $overriding_service" \
    "the shadowing unit error does not identify the effective fragment"
  assert_contains "$CAPTURE_OUTPUT" "expects $expected_service" \
    "the shadowing unit error does not identify the expected fragment"
}

test_service_dropin_mismatch() {
  make_fake_systemctl
  install_expected_service
  FAKE_SYSTEMCTL_DROPINS="$CASE_DIR/override.conf"
  export FAKE_SYSTEMCTL_DROPINS
  write_test_config screen 120 none false "$CASE_DIR/replays"

  run_capture "$BASH_BIN" "$CLI" start
  assert_eq 1 "$CAPTURE_STATUS" "a service drop-in should block service control"
  assert_contains "$CAPTURE_OUTPUT" "unsupported drop-ins: $FAKE_SYSTEMCTL_DROPINS" \
    "the drop-in error does not identify the effective override"
}

test_status_json_rejects_arithmetic_injection() {
  local marker="$CASE_DIR/arithmetic-injection-ran"
  local seconds="BASH_VERSINFO[\$(touch $marker)0]"

  make_fake_systemctl
  write_test_config screen "$seconds" none false "$CASE_DIR/replays"
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_STATE

  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 1 "$CAPTURE_STATUS" "status-json should reject a non-integer duration"
  [[ ! -e "$marker" ]] || fail "status-json executed arithmetic syntax from configuration"
}

test_status_json_handles_leading_zero_duration() {
  make_fake_systemctl
  write_test_config screen 0360 none false "$CASE_DIR/replays"
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_STATE

  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 0 "$CAPTURE_STATUS" "a decimal duration with leading zero should remain valid: $CAPTURE_OUTPUT"
  assert_contains "$CAPTURE_OUTPUT" 'Buffer: 6 minutes' "duration was reinterpreted as octal"
}

test_status_json_rejects_control_characters() {
  local monitor="DP-1"$'\b'"hidden"

  make_fake_systemctl
  write_test_config "$monitor" 120 none false "$CASE_DIR/replays"
  FAKE_SYSTEMCTL_STATE=active
  export FAKE_SYSTEMCTL_STATE

  run_capture "$BASH_BIN" "$CLI" status-json
  assert_eq 1 "$CAPTURE_STATUS" "status-json should reject C0 control characters"
}

test_recorder_uses_isolated_process_name() {
  # shellcheck disable=SC2016 # Check the literal command in the script.
  assert_file_contains "$CLI" 'exec -a gsr-replay-buffer "$RECORDER_COMMAND"' \
    "replay recorder does not use its isolated process identity"
}

test_waybar_rejects_unsafe_layouts() {
  local waybar_dir="$XDG_CONFIG_HOME/waybar"
  local inline_config="$waybar_dir/inline.jsonc"
  local multi_config="$waybar_dir/multi.jsonc"
  local style="$waybar_dir/style.css"
  local inline_snapshot="$CASE_DIR/inline.before"
  local multi_snapshot="$CASE_DIR/multi.before"
  local style_snapshot="$CASE_DIR/style.before"
  local -a config_backups style_backups

  make_fake_omarchy
  mkdir -p "$waybar_dir" || fail "could not create Waybar directory"
  cat >"$inline_config" <<'EOF'
{
  "modules-left": [],
  "modules-center": [],
  "modules-right": ["tray"]
}
EOF
  cat >"$multi_config" <<'EOF'
[
  {
    "modules-right": [
      "tray"
    ]
  },
  {
    "modules-right": [
      "clock"
    ]
  }
  ]
EOF
  printf '#waybar { color: white; }\n' >"$style"
  cp "$inline_config" "$inline_snapshot"
  cp "$multi_config" "$multi_snapshot"
  cp "$style" "$style_snapshot"

  run_capture "$BASH_BIN" "$CLI" waybar-install "$inline_config" "$style" right
  assert_eq 1 "$CAPTURE_STATUS" "inline Waybar module arrays should be rejected"
  assert_contains "$CAPTURE_OUTPUT" 'Unsupported Waybar layout: modules-right must use a multiline array.' \
    "inline Waybar rejection did not explain the required layout"
  assert_files_equal "$inline_snapshot" "$inline_config" "inline Waybar config was modified after rejection"
  assert_files_equal "$style_snapshot" "$style" "stylesheet was modified after rejecting inline config"

  run_capture "$BASH_BIN" "$CLI" waybar-install "$multi_config" "$style" right
  assert_eq 1 "$CAPTURE_STATUS" "multi-bar Waybar configs should be rejected"
  assert_contains "$CAPTURE_OUTPUT" 'Only a single-object Waybar config is supported; no changes were made.' \
    "multi-bar Waybar rejection did not explain the supported layout"
  assert_files_equal "$multi_snapshot" "$multi_config" "multi-bar Waybar config was modified after rejection"
  assert_files_equal "$style_snapshot" "$style" "stylesheet was modified after rejecting multi-bar config"

  shopt -s nullglob
  config_backups=("$inline_config".gsr-replay.bak.* "$multi_config".gsr-replay.bak.*)
  style_backups=("$style".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 0 "${#config_backups[@]}" "rejected Waybar configs unexpectedly received backups"
  assert_eq 0 "${#style_backups[@]}" "stylesheet unexpectedly received a backup after config rejection"
}

test_waybar_moves_managed_module() {
  local waybar_dir="$XDG_CONFIG_HOME/waybar"
  local config="$waybar_dir/config.jsonc"
  local style="$waybar_dir/style.css"
  local manifest="$XDG_CONFIG_HOME/gsr-replay/waybar-install"
  local content
  local -a config_backups style_backups

  make_fake_omarchy
  mkdir -p "$waybar_dir" || fail "could not create Waybar directory"
  cat >"$config" <<'EOF'
{
  "modules-left": [
    "clock"
  ],
  "modules-center": [
  ],
  "modules-right": [
    "tray"
  ]
}
EOF
  printf '#waybar { color: white; }\n' >"$style"

  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" right
  assert_eq 0 "$CAPTURE_STATUS" "initial right-side Waybar install failed: $CAPTURE_OUTPUT"
  content="$(<"$config")"
  assert_contains "$content" $'"modules-right": [\n    // gsr-replay:module-start\n    "custom/gsr-replay",' \
    "managed module was not initially installed on the right"

  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" left
  assert_eq 0 "$CAPTURE_STATUS" "moving the managed Waybar module to the left failed: $CAPTURE_OUTPUT"
  content="$(<"$config")"
  assert_contains "$content" $'"modules-left": [\n    // gsr-replay:module-start\n    "custom/gsr-replay",' \
    "managed module was not moved to the left"
  assert_not_contains "$content" $'"modules-right": [\n    // gsr-replay:module-start' \
    "managed module remains on the right after reinstall"
  assert_contains "$content" $'"modules-right": [\n    "tray"' "existing right-side modules changed during the move"
  count_occurrences "$content" '"custom/gsr-replay"'
  assert_eq 1 "$OCCURRENCES" "moving the managed module created a duplicate"
  count_occurrences "$content" '// gsr-replay:module-start'
  assert_eq 1 "$OCCURRENCES" "moving the managed module left duplicate marker blocks"
  assert_eq "$config"$'\n'"$style"$'\nleft' "$(<"$manifest")" "Waybar manifest did not record the new position"

  shopt -s nullglob
  config_backups=("$config".gsr-replay.bak.*)
  style_backups=("$style".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 2 "${#config_backups[@]}" "moving the module did not create one config backup per change"
  assert_eq 1 "${#style_backups[@]}" "moving the module unnecessarily rewrote the managed stylesheet"
}

test_malformed_css_markers_are_preserved() {
  local waybar_dir="$XDG_CONFIG_HOME/waybar"
  local config="$waybar_dir/config.jsonc"
  local style="$waybar_dir/style.css"
  local style_snapshot="$CASE_DIR/style.before"
  local -a style_backups

  make_fake_omarchy
  mkdir -p "$waybar_dir" || fail "could not create Waybar directory"
  cat >"$config" <<'EOF'
{
  "modules-left": [
  ],
  "modules-center": [
  ],
  "modules-right": [
    "tray"
  ]
}
EOF
  cat >"$style" <<'EOF'
#waybar { color: white; }
/* gsr-replay:start */
#custom-gsr-replay { color: red; }
#sentinel { color: green; }
EOF
  cp "$style" "$style_snapshot"

  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" right
  assert_eq 1 "$CAPTURE_STATUS" "install should reject malformed CSS markers"
  assert_contains "$CAPTURE_OUTPUT" "Malformed gsr-replay CSS markers in $style; no changes were made." \
    "install did not report malformed CSS markers"
  assert_files_equal "$style_snapshot" "$style" "install truncated or rewrote malformed CSS"

  run_capture "$BASH_BIN" "$CLI" waybar-uninstall "$config" "$style"
  assert_eq 1 "$CAPTURE_STATUS" "uninstall should reject malformed CSS markers"
  assert_contains "$CAPTURE_OUTPUT" "Malformed gsr-replay CSS markers in $style; no changes were made." \
    "uninstall did not report malformed CSS markers"
  assert_files_equal "$style_snapshot" "$style" "uninstall truncated or rewrote malformed CSS"
  assert_file_contains "$style" '#sentinel { color: green; }' "malformed CSS lost trailing content"

  cat > "$style" <<'EOF'
#waybar { color: white; }
/* gsr-replay:end */
#sentinel { color: green; }
/* gsr-replay:start */
#trailing { color: blue; }
EOF
  cp "$style" "$style_snapshot"
  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" right
  assert_eq 1 "$CAPTURE_STATUS" "install should reject reversed CSS markers"
  assert_contains "$CAPTURE_OUTPUT" "Malformed gsr-replay CSS markers in $style; no changes were made." \
    "install did not report reversed CSS markers"
  assert_files_equal "$style_snapshot" "$style" "install truncated styles after reversed markers"
  assert_file_contains "$style" '#trailing { color: blue; }' "reversed CSS markers lost trailing content"

  shopt -s nullglob
  style_backups=("$style".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 0 "${#style_backups[@]}" "malformed CSS was backed up despite remaining unchanged"
}

test_waybar_install_idempotency_and_uninstall() {
  local waybar_dir="$XDG_CONFIG_HOME/waybar"
  local config="$waybar_dir/config.jsonc"
  local style="$waybar_dir/style.css"
  local module="$XDG_CONFIG_HOME/gsr-replay/waybar.jsonc"
  local config_content config_after style_after
  local -a config_backups style_backups

  make_fake_omarchy
  mkdir -p "$waybar_dir" || fail "could not create Waybar directory"
  cat >"$config" <<'EOF'
{
  "modules-left": [
    "clock"
  ],
  "modules-center": [
  ],
  "modules-right": [
    "tray"
  ]
}
EOF
  printf '#waybar { color: white; }\n' >"$style"

  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" right
  assert_eq 0 "$CAPTURE_STATUS" "Waybar install failed: $CAPTURE_OUTPUT"
  assert_contains "$CAPTURE_OUTPUT" "Waybar integration installed in $config." "Waybar install reported the wrong config"
  [[ -f "$module" ]] || fail "Waybar module include was not created"
  assert_file_contains "$module" '"return-type": "json"' "Waybar module does not request JSON"
  config_content="$(<"$config")"
  count_occurrences "$config_content" "$module"
  assert_eq 1 "$OCCURRENCES" "Waybar module include was not installed exactly once"
  count_occurrences "$config_content" '"custom/gsr-replay"'
  assert_eq 1 "$OCCURRENCES" "Waybar custom module was not installed exactly once"
  count_occurrences "$(<"$style")" '/* gsr-replay:start */'
  assert_eq 1 "$OCCURRENCES" "Waybar style block was not installed exactly once"

  shopt -s nullglob
  config_backups=("$config".gsr-replay.bak.*)
  style_backups=("$style".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 1 "${#config_backups[@]}" "Waybar config backup was not created"
  assert_eq 1 "${#style_backups[@]}" "Waybar style backup was not created"

  config_after="$(<"$config")"
  style_after="$(<"$style")"
  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" right
  assert_eq 0 "$CAPTURE_STATUS" "second Waybar install failed: $CAPTURE_OUTPUT"
  assert_eq "$config_after" "$(<"$config")" "second Waybar install changed the config"
  assert_eq "$style_after" "$(<"$style")" "second Waybar install changed the stylesheet"
  shopt -s nullglob
  config_backups=("$config".gsr-replay.bak.*)
  style_backups=("$style".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 1 "${#config_backups[@]}" "idempotent install created another config backup"
  assert_eq 1 "${#style_backups[@]}" "idempotent install created another style backup"

  run_capture "$BASH_BIN" "$CLI" waybar-uninstall "$config" "$style"
  assert_eq 0 "$CAPTURE_STATUS" "Waybar uninstall failed: $CAPTURE_OUTPUT"
  assert_eq 'Waybar integration removed.' "$CAPTURE_OUTPUT" "Waybar uninstall output is incorrect"
  [[ ! -e "$module" ]] || fail "Waybar module include remains after uninstall"
  config_content="$(<"$config")"
  assert_not_contains "$config_content" 'custom/gsr-replay' "Waybar module remains in config after uninstall"
  assert_not_contains "$config_content" "$module" "Waybar include remains in config after uninstall"
  assert_contains "$config_content" '"tray"' "Waybar uninstall removed an existing module"
  assert_not_contains "$(<"$style")" 'gsr-replay:start' "Waybar style remains after uninstall"
  assert_file_contains "$style" '#waybar { color: white; }' "Waybar uninstall removed existing styles"
}

test_symlinked_waybar_config() {
  local waybar_dir="$XDG_CONFIG_HOME/waybar"
  local profile_dir="$XDG_CONFIG_HOME/profiles"
  local target="$profile_dir/main.jsonc"
  local config="$waybar_dir/config.jsonc"
  local style="$waybar_dir/style.css"
  local module="$XDG_CONFIG_HOME/gsr-replay/waybar.jsonc"
  local -a target_backups link_backups

  make_fake_omarchy
  mkdir -p "$waybar_dir" "$profile_dir" || fail "could not create symlinked Waybar directories"
  cat >"$target" <<'EOF'
{
  "modules-left": [
  ],
  "modules-center": [
    "clock"
  ],
  "modules-right": [
  ]
}
EOF
  printf '#waybar {}\n' >"$style"
  ln -s '../profiles/main.jsonc' "$config"

  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" center
  assert_eq 0 "$CAPTURE_STATUS" "install through a symlinked Waybar config failed: $CAPTURE_OUTPUT"
  [[ -L "$config" ]] || fail "Waybar config symlink was replaced during install"
  assert_file_contains "$target" '"custom/gsr-replay"' "symlink target was not patched"
  assert_file_contains "$target" "$module" "symlink target did not receive the module include"
  assert_contains "$CAPTURE_OUTPUT" "installed in $target." "Waybar install did not report the canonical config path"

  shopt -s nullglob
  target_backups=("$target".gsr-replay.bak.*)
  link_backups=("$config".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 1 "${#target_backups[@]}" "symlink target backup was not created"
  assert_eq 0 "${#link_backups[@]}" "backup was incorrectly created beside the symlink"

  run_capture "$BASH_BIN" "$CLI" waybar-uninstall "$config" "$style"
  assert_eq 0 "$CAPTURE_STATUS" "uninstall through a symlinked Waybar config failed: $CAPTURE_OUTPUT"
  [[ -L "$config" ]] || fail "Waybar config symlink was replaced during uninstall"
  assert_not_contains "$(<"$target")" 'custom/gsr-replay' "symlink target retains the module after uninstall"
  assert_not_contains "$(<"$target")" "$module" "symlink target retains the include after uninstall"
  assert_file_contains "$target" '"clock"' "symlink target lost existing configuration"
}

test_waybar_tray_anchor_and_style_upgrade() {
  local waybar_dir="$XDG_CONFIG_HOME/waybar"
  local config="$waybar_dir/config.jsonc"
  local style="$waybar_dir/style.css"
  local config_snapshot="$CASE_DIR/waybar.before"
  local content

  make_fake_omarchy
  mkdir -p "$waybar_dir" || fail "could not create Waybar directory"
  cat > "$config" <<'EOF'
{
  "modules-left": [
  ],
  "modules-center": [
  ],
  "modules-right": [
    "group/tray-expander"
  ]
}
EOF
  cp "$config" "$config_snapshot"
  cat > "$style" <<'EOF'
#waybar { color: white; }

/* gsr-replay:start */
#custom-gsr-replay {
  margin: 0 6px;
  font-weight: bold;
}

#custom-gsr-replay.active {
  color: #e06c75;
}

#custom-gsr-replay.inactive {
  opacity: 0.45;
}

#custom-gsr-replay.failed {
  color: #e5c07b;
}
/* gsr-replay:end */
EOF

  run_capture "$BASH_BIN" "$CLI" waybar-install "$config" "$style" right
  assert_eq 0 "$CAPTURE_STATUS" "Waybar tray-anchored install failed: $CAPTURE_OUTPUT"
  content="$(<"$config")"
  assert_contains "$content" $'"group/tray-expander"\n    // gsr-replay:module-start\n    ,\n    "custom/gsr-replay",' \
    "replay indicator was not placed immediately after the tray expander"
  assert_contains "$content" $'// gsr-replay:module-end\n  ]' \
    "replay indicator did not remain inside the right module list"
  assert_file_contains "$style" 'color: #808080;' "inactive replay indicator is not gray"
  assert_file_contains "$style" 'font-size: 13px;' "replay indicator is not styled as a compact dot"
  assert_not_contains "$(<"$style")" 'opacity: 0.45;' "old inactive Waybar style was not upgraded"
  assert_not_contains "$(<"$style")" 'font-weight: bold;' "old REC label styling was not removed"

  run_capture "$BASH_BIN" "$CLI" waybar-uninstall "$config" "$style"
  assert_eq 0 "$CAPTURE_STATUS" "tray-anchored Waybar uninstall failed: $CAPTURE_OUTPUT"
  assert_files_equal "$config_snapshot" "$config" "Waybar uninstall did not restore the original tray syntax"
}

test_hyprland_hotkey_install_and_uninstall() {
  local hyprland_dir="$XDG_CONFIG_HOME/hypr"
  local config="$hyprland_dir/hyprland.conf"
  local fragment="$XDG_CONFIG_HOME/gsr-replay/hyprland.conf"
  local manifest="$XDG_CONFIG_HOME/gsr-replay/hyprland-install"
  local config_after fragment_after content
  local -a config_backups

  mkdir -p "$hyprland_dir" || fail "could not create Hyprland directory"
  cat > "$config" <<'EOF'
source = ~/.config/hypr/bindings.conf
bindd = SUPER, C, Existing replay command, exec, old-replay-save
EOF

  run_capture "$BASH_BIN" "$CLI" hotkeys-install "$config" 'SUPER ALT, R' 'alt super, r'
  assert_eq 1 "$CAPTURE_STATUS" "equivalent Hyprland bindings should be rejected"
  assert_contains "$CAPTURE_OUTPUT" 'Hyprland toggle and save bindings must be different.' \
    "equivalent hotkey rejection is unclear"
  assert_not_contains "$(<"$config")" 'gsr-replay:hotkeys' "rejected equivalent hotkeys changed the Hyprland config"
  [[ ! -e "$fragment" ]] || fail "hotkey fragment was created for equivalent bindings"

  run_capture "$BASH_BIN" "$CLI" hotkeys-install "$config" 'SUPER ALT, R' 'SUPER, C'
  assert_eq 0 "$CAPTURE_STATUS" "Hyprland hotkey install failed: $CAPTURE_OUTPUT"
  assert_contains "$CAPTURE_OUTPUT" "Hyprland hotkeys installed in $config." "hotkey install reported the wrong config"
  [[ -f "$fragment" ]] || fail "Hyprland hotkey fragment was not created"
  [[ -f "$manifest" ]] || fail "Hyprland hotkey manifest was not created"
  assert_file_contains "$config" '# gsr-replay:hotkeys-start' "Hyprland config is missing managed markers"
  assert_file_contains "$config" "source = $fragment" "Hyprland config does not source the generated fragment"
  assert_file_contains "$config" 'Existing replay command' "hotkey install removed an existing binding"
  assert_file_contains "$fragment" 'unbind = SUPER ALT, R' "toggle hotkey does not override a previous binding safely"
  assert_file_contains "$fragment" "bindd = SUPER ALT, R, Toggle replay buffer, exec, $CLI toggle" "toggle hotkey command is incorrect"
  assert_file_contains "$fragment" 'unbind = SUPER, C' "save hotkey does not override a previous binding safely"
  assert_file_contains "$fragment" "bindd = SUPER, C, Save replay clip, exec, $CLI save" "save hotkey command is incorrect"
  assert_eq "$config" "$(<"$manifest")" "Hyprland manifest recorded the wrong config"

  config_after="$(<"$config")"
  fragment_after="$(<"$fragment")"
  run_capture "$BASH_BIN" "$CLI" hotkeys-install "$config" 'SUPER ALT, R' 'SUPER, C'
  assert_eq 0 "$CAPTURE_STATUS" "second Hyprland hotkey install failed: $CAPTURE_OUTPUT"
  assert_eq "$config_after" "$(<"$config")" "idempotent hotkey install changed the Hyprland config"
  assert_eq "$fragment_after" "$(<"$fragment")" "idempotent hotkey install changed the generated fragment"
  shopt -s nullglob
  config_backups=("$config".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 1 "${#config_backups[@]}" "idempotent hotkey install created another config backup"

  run_capture "$BASH_BIN" "$CLI" hotkeys-uninstall "$config"
  assert_eq 0 "$CAPTURE_STATUS" "Hyprland hotkey uninstall failed: $CAPTURE_OUTPUT"
  assert_eq 'Hyprland hotkeys removed.' "$CAPTURE_OUTPUT" "hotkey uninstall output is incorrect"
  [[ ! -e "$fragment" ]] || fail "Hyprland hotkey fragment remains after uninstall"
  [[ ! -e "$manifest" ]] || fail "Hyprland hotkey manifest remains after uninstall"
  content="$(<"$config")"
  assert_not_contains "$content" 'gsr-replay:hotkeys' "managed hotkey markers remain after uninstall"
  assert_not_contains "$content" "$fragment" "generated hotkey source remains after uninstall"
  assert_contains "$content" 'Existing replay command' "hotkey uninstall removed the previous binding"
}

test_hyprland_reload_rollback() {
  local hyprland_dir="$XDG_CONFIG_HOME/hypr"
  local config="$hyprland_dir/hyprland.conf"
  local snapshot="$CASE_DIR/hyprland.before"
  local fragment="$XDG_CONFIG_HOME/gsr-replay/hyprland.conf"
  local manifest="$XDG_CONFIG_HOME/gsr-replay/hyprland-install"

  mkdir -p "$hyprland_dir" || fail "could not create Hyprland directory"
  printf 'bindd = SUPER, RETURN, Terminal, exec, terminal\n' > "$config"
  cp "$config" "$snapshot"
  make_fake_hyprctl
  HYPRLAND_INSTANCE_SIGNATURE="test"
  FAKE_HYPR_STATE="$CASE_DIR/hyprland-reloaded"
  FAKE_HYPR_ERRORS_BEFORE=""
  FAKE_HYPR_ERRORS_AFTER="invalid generated binding"
  export HYPRLAND_INSTANCE_SIGNATURE FAKE_HYPR_STATE FAKE_HYPR_ERRORS_BEFORE FAKE_HYPR_ERRORS_AFTER

  run_capture "$BASH_BIN" "$CLI" hotkeys-install "$config" 'SUPER ALT, R' 'SUPER, C'
  assert_eq 1 "$CAPTURE_STATUS" "new Hyprland errors should fail hotkey installation"
  assert_contains "$CAPTURE_OUTPUT" 'invalid generated binding' "hotkey reload failure omitted the Hyprland error"
  assert_contains "$CAPTURE_OUTPUT" 'previous Hyprland configuration was restored' "hotkey reload failure omitted rollback confirmation"
  assert_files_equal "$snapshot" "$config" "failed hotkey reload did not restore the Hyprland config"
  [[ ! -e "$fragment" ]] || fail "failed hotkey reload left the generated fragment"
  [[ ! -e "$manifest" ]] || fail "failed hotkey reload left the install manifest"

  rm -f "$FAKE_HYPR_STATE"
  FAKE_HYPR_ERRORS_BEFORE="existing unrelated error"
  FAKE_HYPR_ERRORS_AFTER=""
  export FAKE_HYPR_ERRORS_BEFORE FAKE_HYPR_ERRORS_AFTER
  run_capture "$BASH_BIN" "$CLI" hotkeys-install "$config" 'SUPER ALT, R' 'SUPER, C'
  assert_eq 0 "$CAPTURE_STATUS" "hotkey install should allow a reload that fixes an existing error: $CAPTURE_OUTPUT"
  [[ -f "$fragment" && -f "$manifest" ]] || fail "successful repaired reload did not install hotkeys"
}

test_malformed_hyprland_markers_are_preserved() {
  local hyprland_dir="$XDG_CONFIG_HOME/hypr"
  local config="$hyprland_dir/hyprland.conf"
  local snapshot="$CASE_DIR/hyprland.before"
  local -a config_backups

  mkdir -p "$hyprland_dir" || fail "could not create Hyprland directory"
  cat > "$config" <<'EOF'
bindd = SUPER, RETURN, Terminal, exec, terminal
# gsr-replay:hotkeys-start
source = /tmp/missing-gsr-replay-hotkeys.conf
EOF
  cp "$config" "$snapshot"

  run_capture "$BASH_BIN" "$CLI" hotkeys-install "$config" 'SUPER ALT, R' 'SUPER, C'
  assert_eq 1 "$CAPTURE_STATUS" "install should reject malformed Hyprland markers"
  assert_contains "$CAPTURE_OUTPUT" "Malformed gsr-replay hotkey markers in $config; no changes were made." \
    "hotkey install did not explain malformed markers"
  assert_files_equal "$snapshot" "$config" "hotkey install modified malformed Hyprland config"
  [[ ! -e "$XDG_CONFIG_HOME/gsr-replay/hyprland.conf" ]] || fail "hotkey fragment was created after preflight failure"

  shopt -s nullglob
  config_backups=("$config".gsr-replay.bak.*)
  shopt -u nullglob
  assert_eq 0 "${#config_backups[@]}" "malformed Hyprland config unexpectedly received a backup"
}

test_uninstall_accepts_older_cli() {
  local installed_bin="$HOME/.local/bin"
  local installed_cli="$installed_bin/gsr-replay"

  mkdir -p "$installed_bin" || fail "could not create local bin directory"
  cat > "$installed_cli" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  help) printf '%s\n' 'waybar-install waybar-uninstall' ;;
  waybar-uninstall) printf '%s\n' 'Waybar integration removed.' ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$installed_cli"
  make_fake_systemctl
  FAKE_SYSTEMCTL_FRAGMENT=/usr/lib/systemd/user/gsr-replay.service
  FAKE_SYSTEMCTL_LOG="$CASE_DIR/systemctl.log"
  export FAKE_SYSTEMCTL_FRAGMENT FAKE_SYSTEMCTL_LOG

  run_capture "$BASH_BIN" "$UNINSTALLER"
  assert_eq 0 "$CAPTURE_STATUS" "uninstaller rejected an older CLI without hotkey artifacts: $CAPTURE_OUTPUT"
  assert_contains "$CAPTURE_OUTPUT" 'Removed gsr-replay.' "uninstaller did not complete for an older CLI"
  [[ ! -e "$installed_cli" ]] || fail "uninstaller left the older CLI installed"
  assert_eq '--user daemon-reload' "$(<"$FAKE_SYSTEMCTL_LOG")" \
    "source uninstaller controlled a service without an owned unit file"
}

test_uninstall_validates_units_and_stop() {
  local installed_bin="$HOME/.local/bin" variable
  local systemctl_log="$CASE_DIR/systemctl.log" video="$CASE_DIR/replays/saved.mp4"
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  export FAKE_SYSTEMCTL_LOG
  make_fake_systemctl
  install_expected_service
  mkdir -p "$installed_bin" "$(dirname -- "$video")"
  cp "$CLI" "$installed_bin/gsr-replay"
  cp "$CALLBACK" "$installed_bin/gsr-replay-callback"
  write_test_config screen 120 none false "$CASE_DIR/replays"
  printf 'saved clip\n' >"$video"

  for variable in FAKE_SYSTEMCTL_FRAGMENT FAKE_AUDIO_MONITOR_FRAGMENT FAKE_RESUME_MONITOR_FRAGMENT \
    FAKE_ARCHIVE_SERVICE_FRAGMENT FAKE_ARCHIVE_TIMER_FRAGMENT; do
    : >"$systemctl_log"
    printf -v "$variable" '%s' "$CASE_DIR/shadow.service"
    export "${variable?}"
    run_capture "$BASH_BIN" "$UNINSTALLER"
    assert_eq 1 "$CAPTURE_STATUS" "uninstaller accepted shadowing unit $variable"
    assert_contains "$CAPTURE_OUTPUT" 'expects' "unit validation failure is unclear"
    assert_not_contains "$(<"$systemctl_log")" 'disable' "uninstaller disabled a unit before validating companions"
    assert_not_contains "$(<"$systemctl_log")" '--user stop' "uninstaller stopped a shadowing unit"
    [[ -x "$installed_bin/gsr-replay" ]] || fail "failed preflight removed the CLI"
    unset "$variable"
    FAKE_SYSTEMCTL_FRAGMENT="$XDG_CONFIG_HOME/systemd/user/gsr-replay.service"
    export FAKE_SYSTEMCTL_FRAGMENT
  done

  : >"$systemctl_log"
  FAKE_RESUME_MONITOR_DROPINS="$CASE_DIR/override.conf"
  export FAKE_RESUME_MONITOR_DROPINS
  run_capture "$BASH_BIN" "$UNINSTALLER"
  assert_eq 1 "$CAPTURE_STATUS" "uninstaller accepted companion drop-ins"
  assert_not_contains "$(<"$systemctl_log")" 'disable' "uninstaller controlled overridden units"
  unset FAKE_RESUME_MONITOR_DROPINS

  FAKE_SYSTEMCTL_STOP_FAIL=true
  export FAKE_SYSTEMCTL_STOP_FAIL
  run_capture "$BASH_BIN" "$UNINSTALLER"
  assert_eq 1 "$CAPTURE_STATUS" "uninstaller ignored failure to stop the archiver"
  [[ -x "$installed_bin/gsr-replay" ]] || fail "stop failure removed the CLI"
  [[ -f "$FAKE_SYSTEMCTL_FRAGMENT" ]] || fail "stop failure removed the unit"
  unset FAKE_SYSTEMCTL_STOP_FAIL FAKE_SYSTEMCTL_ACTION_FAIL

  : >"$systemctl_log"
  run_capture "$BASH_BIN" "$UNINSTALLER"
  assert_eq 0 "$CAPTURE_STATUS" "valid uninstall failed: $CAPTURE_OUTPUT"
  assert_contains "$(<"$systemctl_log")" '--user stop gsr-replay-archive.service' "uninstall left an archiver running"
  assert_contains "$(<"$systemctl_log")" '--user stop gsr-replay-resume-monitor.service' "uninstall left wake recovery running"
  [[ ! -e "$installed_bin/gsr-replay" ]] || fail "uninstall left the CLI installed"
  [[ ! -e "$XDG_CONFIG_HOME/systemd/user/gsr-replay-resume-monitor.service" ]] || fail "uninstall left the wake unit installed"
  [[ -f "$XDG_CONFIG_HOME/gsr-replay/config" ]] || fail "normal uninstall removed user configuration"
  assert_file_contains "$video" 'saved clip' "uninstall lost a saved clip"
}

test_source_archive_includes_resume_units() {
  local source_dir="$CASE_DIR/source" extracted="$CASE_DIR/extracted" archive
  mkdir -p "$source_dir/packaging/arch" "$extracted"
  cp -a "$ROOT_DIR"/{AGENTS.md,CHANGELOG.md,CONTRIBUTING.md,LICENSE,README.md,SECURITY.md,bin,systemd,tests,install.sh,uninstall.sh} "$source_dir/"
  cp -a "$ROOT_DIR/packaging/arch/"{PKGBUILD,create-source-archive,gsr-replay.install,*.service,*.timer} "$source_dir/packaging/arch/"
  run_capture "$BASH_BIN" "$source_dir/packaging/arch/create-source-archive"
  assert_eq 0 "$CAPTURE_STATUS" "source archive creation failed: $CAPTURE_OUTPUT"
  local -a archives=("$source_dir/packaging/arch"/gsr-replay-*.tar.gz)
  assert_eq 1 "${#archives[@]}" "expected one source archive"
  archive="${archives[0]}"
  tar -xzf "$archive" --strip-components=1 -C "$extracted" || fail "could not extract source archive"
  assert_files_equal "$ROOT_DIR/systemd/gsr-replay-resume-monitor.service" \
    "$extracted/systemd/gsr-replay-resume-monitor.service" "release archive omits the user resume monitor"
  assert_files_equal "$ROOT_DIR/packaging/arch/gsr-replay-resume-monitor.service" \
    "$extracted/packaging/arch/gsr-replay-resume-monitor.service" "release archive omits the packaged resume monitor"
  make_fake_systemctl
  run_capture "$BASH_BIN" "$extracted/install.sh" --no-setup
  assert_eq 0 "$CAPTURE_STATUS" "installing the source archive failed: $CAPTURE_OUTPUT"
}

test_install_no_setup() {
  local systemctl_log="$CASE_DIR/systemctl.log"
  local installed_bin="$HOME/.local/bin"
  local installed_service="$XDG_CONFIG_HOME/systemd/user/gsr-replay.service"
  local installed_archive_service="$XDG_CONFIG_HOME/systemd/user/gsr-replay-archive.service"
  local installed_archive_timer="$XDG_CONFIG_HOME/systemd/user/gsr-replay-archive.timer"
  local installed_audio_monitor="$XDG_CONFIG_HOME/systemd/user/gsr-replay-audio-monitor.service"
  local installed_resume_monitor="$XDG_CONFIG_HOME/systemd/user/gsr-replay-resume-monitor.service"

  : >"$systemctl_log"
  FAKE_SYSTEMCTL_LOG="$systemctl_log"
  FAKE_SYSTEMCTL_STATE=inactive
  export FAKE_SYSTEMCTL_LOG FAKE_SYSTEMCTL_STATE
  make_fake_systemctl

  run_capture "$BASH_BIN" "$INSTALLER" --no-setup
  assert_eq 0 "$CAPTURE_STATUS" "install.sh --no-setup failed: $CAPTURE_OUTPUT"
  assert_contains "$CAPTURE_OUTPUT" "Installed gsr-replay in $installed_bin." "installer reported the wrong destination"
  assert_contains "$CAPTURE_OUTPUT" "Run \"$installed_bin/gsr-replay setup\"" "installer omitted the setup instruction"
  assert_not_contains "$CAPTURE_OUTPUT" 'GSR Replay setup' "--no-setup unexpectedly ran onboarding"
  [[ -x "$installed_bin/gsr-replay" ]] || fail "installer did not install the CLI as executable"
  [[ -x "$installed_bin/gsr-replay-callback" ]] || fail "installer did not install the callback as executable"
  [[ -f "$installed_service" ]] || fail "installer did not install the user service under XDG_CONFIG_HOME"
  [[ -f "$installed_archive_service" ]] || fail "installer did not install the archive service"
  [[ -f "$installed_archive_timer" ]] || fail "installer did not install the archive timer"
  [[ -f "$installed_audio_monitor" ]] || fail "installer did not install the audio monitor service"
  assert_files_equal "$CLI" "$installed_bin/gsr-replay" "installed CLI differs from the source"
  assert_files_equal "$CALLBACK" "$installed_bin/gsr-replay-callback" "installed callback differs from the source"
  assert_files_equal "$ROOT_DIR/systemd/gsr-replay.service" "$installed_service" "installed service differs from the source"
  assert_files_equal "$ROOT_DIR/systemd/gsr-replay-archive.service" "$installed_archive_service" "installed archive service differs from the source"
  assert_files_equal "$ROOT_DIR/systemd/gsr-replay-archive.timer" "$installed_archive_timer" "installed archive timer differs from the source"
  assert_files_equal "$ROOT_DIR/systemd/gsr-replay-audio-monitor.service" "$installed_audio_monitor" "installed audio monitor differs from the source"
  assert_files_equal "$ROOT_DIR/systemd/gsr-replay-resume-monitor.service" "$installed_resume_monitor" "installed resume monitor differs from the source"
  assert_eq '--user daemon-reload' "$(<"$systemctl_log")" "installer sent incorrect systemctl commands"
  [[ ! -e "$XDG_CONFIG_HOME/gsr-replay/config" ]] || fail "--no-setup unexpectedly created a replay config"
}

run_test() {
  local description="$1" function_name="$2"
  ((TEST_NUMBER += 1))
  if (setup_case; "$function_name"); then
    printf 'ok %d - %s\n' "$TEST_NUMBER" "$description"
    ((PASSED += 1))
  else
    printf 'not ok %d - %s\n' "$TEST_NUMBER" "$description"
    ((FAILED += 1))
  fi
}

printf 'TAP version 13\n'
printf '1..65\n'
run_test 'help and version commands' test_help_and_version
run_test 'recorder argument construction and audio omission' test_recorder_arguments
run_test 'NVIDIA encoder failures fall back without restart loops' test_nvidia_encoder_fallbacks
run_test 'pinned recorder uses its own NVENC backend and rejects altered binaries' test_pinned_recorder
run_test 'pinned recorder rejects unsafe paths and permissions' test_pinned_recorder_paths
run_test 'recorder captures separate desktop and microphone tracks' test_recorder_captures_separate_audio_tracks
run_test 'recorder captures one track per configured application source' test_recorder_captures_application_tracks
run_test 'portal recording restores its portal session' test_portal_recorder_arguments
run_test 'config values are parsed as data without shell evaluation' test_config_values_are_data
run_test 'configured output skips discovery and missing output keeps desktop defaults' test_output_directory_discovery
run_test 'unsafe oversized RAM buffers are rejected' test_oversized_ram_config
run_test 'required output filesystem UUID is enforced' test_required_output_filesystem
run_test 'output verification and doctor enforce required storage' test_output_verification_and_doctor
run_test 'missing configuration blocks every start path' test_missing_config_blocks_start_paths
run_test 'saving an active replay signals the recorder' test_save_active
run_test 'saving an inactive replay starts the service' test_save_inactive
run_test 'service notifications reflect successful start and stop transitions' test_service_notifications
run_test 'clip selection preserves the running ten-minute buffer' test_duration_changes
run_test 'duration validation rejects unsafe inputs and storage requirements' test_duration_validation
run_test 'duration changes preserve pending clip saves' test_duration_preserves_pending_saves
run_test 'clip selection never inspects or restarts a recorder' test_duration_never_restarts
run_test 'selected saves request the trailing length and preserve the buffer' test_save_selected_length
run_test 'selected saves validate socket ownership and reject unsafe fallback' test_save_socket_ownership
run_test 'save cancellation stops only the owned recorder and preserves saved clips' test_cancel_save
run_test 'saves respect recorder transitions and retain timed out requests' test_save_timeout_and_transitions
run_test 'cancellation guards process identity, concurrent requests, and recovery state' test_cancel_races_and_recovery
run_test 'JSON distinguishes a starting recorder and clip length' test_status_starting
run_test 'manual recovery resets exhausted start limits after validation' test_manual_recovery_resets_start_limit
run_test 'resume recovers the recorder safely and releases stale saves' test_resume_recovers_active_buffer
run_test 'sleep releases the managed GPU under an inhibitor and restores only prior recording' test_sleep_releases_gpu_before_wake
run_test 'startup waits for logind, the DRM card, and the configured display' test_capture_waits_for_device
run_test 'startup waits for DPMS and scanout on the selected DRM display' test_capture_waits_for_dpms
run_test 'lost DRM capture recovers only the current validated running recorder' test_capture_log_recovers_managed_recorder
run_test 'resume recovers failed recorders and resets exhausted start limits' test_resume_recovers_failed_buffer
run_test 'resume leaves stopped and stopping recorders untouched' test_resume_preserves_stopped_buffer
run_test 'doctor reports unsupported or inactive resume recovery' test_resume_diagnostics
run_test 'callback notifications respect file and config state' test_callback_notifications
run_test 'callback mixes application tracks first and keeps them named' test_callback_keeps_named_application_tracks
run_test 'combined media probes reject invalid clips without replacing originals' test_saved_media_validation
run_test 'due replay clips move safely to archive storage' test_delayed_replay_archiving
run_test 'archive recovery is idempotent and removes stale partial files' test_archive_recovers_idempotently
run_test 'archive validates staging storage and continues after per-file errors' test_archive_checks_source_and_continues
run_test 'failed audio finalization is retried before archiving' test_audio_failure_is_retried_before_archive
run_test 'replay save requests are serialized' test_save_requests_are_serialized
run_test 'rapid saves preserve existing files and symlink targets' test_save_filename_collision
run_test 'state lock symlinks are rejected without touching their targets' test_state_lock_symlinks_are_rejected
run_test 'auxiliary systemd units reject shadowing fragments and drop-ins' test_auxiliary_units_are_validated
run_test 'Waybar emits valid active, inactive, and failed JSON' test_waybar_json
run_test 'service control rejects a shadowing user unit' test_service_fragment_mismatch
run_test 'service control rejects execution-changing drop-ins' test_service_dropin_mismatch
run_test 'status-json rejects arithmetic injection in numeric config' test_status_json_rejects_arithmetic_injection
run_test 'status-json treats leading-zero durations as decimal' test_status_json_handles_leading_zero_duration
run_test 'status-json rejects JSON-breaking control characters' test_status_json_rejects_control_characters
run_test 'recorder uses the replay-specific process identity' test_recorder_uses_isolated_process_name
run_test 'Waybar rejects inline and multi-bar layouts without modification' test_waybar_rejects_unsafe_layouts
run_test 'Waybar reinstall moves its managed module between positions' test_waybar_moves_managed_module
run_test 'malformed Waybar CSS markers fail without truncation' test_malformed_css_markers_are_preserved
run_test 'Waybar install is idempotent and uninstall is clean' test_waybar_install_idempotency_and_uninstall
run_test 'symlinked Waybar configs preserve and patch their target' test_symlinked_waybar_config
run_test 'Waybar anchors after the tray expander and upgrades managed styles' test_waybar_tray_anchor_and_style_upgrade
run_test 'Hyprland hotkey install is idempotent and uninstall preserves existing bindings' test_hyprland_hotkey_install_and_uninstall
run_test 'Hyprland reload failures roll back while repaired errors are accepted' test_hyprland_reload_rollback
run_test 'malformed Hyprland hotkey markers fail without modification' test_malformed_hyprland_markers_are_preserved
run_test 'uninstaller accepts older CLIs without hotkey artifacts' test_uninstall_accepts_older_cli
run_test 'uninstall validates owned units, stops companions, and preserves recordings' test_uninstall_validates_units_and_stop
run_test 'source archives include both resume units and remain installable' test_source_archive_includes_resume_units
run_test 'install.sh --no-setup stays inside an isolated home' test_install_no_setup

printf '# %d passed, %d failed\n' "$PASSED" "$FAILED"
((FAILED == 0))
