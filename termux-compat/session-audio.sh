#!/data/data/com.termux/files/usr/bin/bash
#
# session-audio.sh - keep one PulseAudio daemon and a monitor source alive for
# the mango-termux session.
#
# This file is sourced by run-mango.sh.  It never exits, never kills a running
# daemon, and never fails the session: every failure path returns 0 after at
# most one warning.  Calling session_audio_init twice reuses the daemon and the
# null sink created by the first call.
#
# Exports:
#   PREFIX
#   XDG_RUNTIME_DIR
#   PULSE_RUNTIME_PATH   default: $XDG_RUNTIME_DIR/pulse
#   PULSE_SERVER         default: unix:$PULSE_RUNTIME_PATH/native
#   MANGO_AUDIO_MONITOR  "<sink>.monitor" for cava / Noctalia / mpd
#
# Set MANGO_AUDIO_DEBUG=1 to print progress on stderr.
set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-${TMPDIR:-$PREFIX/tmp}}"
PULSE_RUNTIME_PATH="${PULSE_RUNTIME_PATH:-$XDG_RUNTIME_DIR/pulse}"
PULSE_SERVER="unix:$PULSE_RUNTIME_PATH/native"
MANGO_AUDIO_MONITOR="${MANGO_AUDIO_MONITOR:-}"
export PREFIX XDG_RUNTIME_DIR PULSE_RUNTIME_PATH PULSE_SERVER MANGO_AUDIO_MONITOR

warn() {
	printf 'session-audio: %s\n' "$*" >&2
	return 0
}

session_audio_debug() {
	if [[ ${MANGO_AUDIO_DEBUG:-0} == 1 ]]; then
		printf 'session-audio: %s\n' "$*" >&2
	fi
	return 0
}

# True while the daemon behind $PULSE_SERVER answers.
session_audio_probe() {
	pactl --server "$PULSE_SERVER" info >/dev/null 2>&1
}

# Wait for a freshly started daemon, ~5 s total.
session_audio_wait() {
	local attempt
	for ((attempt = 0; attempt < 50; attempt++)); do
		if session_audio_probe; then
			return 0
		fi
		sleep 0.1
	done
	return 0
}

# Start a daemon only when the probe already failed, so a live server is never
# touched and a second instance is never spawned.
session_audio_start() {
	command -v pulseaudio >/dev/null 2>&1 || return 0

	# A probe failure means these are leftovers of a dead daemon.
	rm -f "$PULSE_RUNTIME_PATH/pid" "$PULSE_RUNTIME_PATH/native" 2>/dev/null || true
	mkdir -p "$PREFIX/tmp" 2>/dev/null || true

	session_audio_debug "starting pulseaudio on $PULSE_SERVER"
	pulseaudio --daemonize=yes \
		--exit-idle-time=-1 \
		--log-target=file:"$PREFIX/tmp/mango-audio.log" \
		>/dev/null 2>&1 || true
	session_audio_wait
	return 0
}

# Print one sink name per line.
session_audio_sinks() {
	pactl --server "$PULSE_SERVER" list short sinks 2>/dev/null | awk 'NF >= 2 { print $2 }' || true
}

# Create mango_null_sink only when the daemon has no sink at all.  If the
# module is already loaded, its sink is in the list and nothing is duplicated.
session_audio_ensure_sink() {
	local sinks modules
	sinks="$(session_audio_sinks)" || true

	modules="$(pactl --server "$PULSE_SERVER" list short modules 2>/dev/null || true)"
	if [[ -z $sinks ]] && ! grep -q 'sink_name=mango_null_sink' <<<"$modules"; then
		session_audio_debug "loading module-null-sink sink_name=mango_null_sink"
		pactl --server "$PULSE_SERVER" load-module module-null-sink \
			sink_name=mango_null_sink rate=48000 channels=2 \
			>/dev/null 2>&1 || true
		sinks="$(session_audio_sinks)" || true
	fi

	[[ -n $sinks ]] || return 0

	local sink default
	default="$(pactl --server "$PULSE_SERVER" get-default-sink 2>/dev/null || true)"
	if [[ -n $default ]] && grep -qxF "$default" <<<"$sinks"; then
		sink=$default
	else
		sink="$(head -n 1 <<<"$sinks")"
	fi
	[[ -n $sink ]] || return 0

	MANGO_AUDIO_MONITOR="$sink.monitor"
	export MANGO_AUDIO_MONITOR
	session_audio_debug "monitor source: $MANGO_AUDIO_MONITOR"
	return 0
}

session_audio_monitor_source() {
	if [[ -z ${MANGO_AUDIO_MONITOR:-} ]]; then
		session_audio_init
	fi
	printf '%s\n' "${MANGO_AUDIO_MONITOR:-}"
	return 0
}

session_audio_init() {
	mkdir -p "$PULSE_RUNTIME_PATH" 2>/dev/null || {
		warn "cannot create $PULSE_RUNTIME_PATH"
		return 0
	}
	chmod 700 "$PULSE_RUNTIME_PATH" 2>/dev/null || true

	if ! command -v pactl >/dev/null 2>&1; then
		session_audio_debug "pactl not installed; audio disabled"
		return 0
	fi

	if ! session_audio_probe; then
		if command -v pulseaudio >/dev/null 2>&1; then
			session_audio_start
		fi
	fi

	if ! session_audio_probe; then
		warn "PulseAudio is unavailable; continuing without audio"
		return 0
	fi

	session_audio_ensure_sink
	return 0
}
