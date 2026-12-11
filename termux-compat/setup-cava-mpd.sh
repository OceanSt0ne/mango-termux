#!/data/data/com.termux/files/usr/bin/bash
# Configure the mpd -> FIFO -> cava visualizer chain, plus a PulseAudio monitor
# fallback for when mpd is not running.
#
# The script is idempotent and fail-soft. It rewrites only the mpd/cava config
# files (backing them up once), writes the fallback cava config, and installs
# the cava-mango wrapper. It never starts or stops a user service and exits 0
# when mpd/cava are not installed, so it is safe to call from setup/update.
set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
TMPDIR="${TMPDIR:-$PREFIX/tmp}"

quiet=0
fifo="$TMPDIR/mpd.fifo"
mpd_dir="$HOME/.config/mpd"
mpd_conf="$mpd_dir/mpd.conf"
cava_dir="$HOME/.config/cava"
cava_conf="$cava_dir/config"
cava_pulse="$cava_dir/config.pulse"

usage() {
	cat <<'EOF'
Usage: setup-cava-mpd.sh [--quiet]

Configure mpd's FIFO audio output and cava's fifo input, write a PulseAudio
monitor fallback config, and install the cava-mango wrapper that picks the
right config at runtime.

Options:
      --quiet   suppress informational output (warnings still go to stderr)
  -h, --help    show this help

Existing mpd.conf and cava config are backed up once as *.mango-bak. The script
does not start or stop mpd/cava and exits 0 when they are not installed.
EOF
}

info() { ((quiet)) || printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }

# Fail soft: an unexpected failure stops the remaining steps but must not fail
# the enclosing installer/update run.
trap 'warn "setup-cava-mpd: unexpected failure; stopping early"; exit 0' ERR

while (($#)); do
	case "$1" in
		--quiet)
			quiet=1
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			usage >&2
			exit 2
			;;
	esac
	shift
done

backup_once() {
	local file="$1" bak="$1.mango-bak"
	if [[ ! -f "$file" ]]; then
		return 0
	fi
	if [[ -e "$bak" ]]; then
		return 0
	fi
	cp -p "$file" "$bak" || warn "could not back up $file"
}

# Replace dest with tmp only when the content differs. Returns 0 either way.
commit_tmp() {
	local tmp="$1" dest="$2"
	if [[ -f "$dest" ]] && cmp -s "$tmp" "$dest"; then
		rm -f "$tmp"
		return 0
	fi
	mv -f "$tmp" "$dest" || {
		rm -f "$tmp"
		warn "could not write $dest"
	}
	return 0
}

apply_mpd() {
	local tmp
	mkdir -p "$mpd_dir/playlists" || {
		warn "could not create $mpd_dir/playlists"
		return 0
	}
	if [[ ! -e "$mpd_conf" ]]; then
		: >"$mpd_conf" || {
			warn "could not create $mpd_conf"
			return 0
		}
	fi
	backup_once "$mpd_conf"

	tmp="$(mktemp "$TMPDIR/mango-mpd.XXXXXX")" || {
		warn "could not create a temporary file in $TMPDIR"
		return 0
	}
	if ! awk -v fifo="$fifo" '
		function emit() {
			print "# mango-cava-fifo begin"
			print "audio_output {"
			print "    type \"fifo\""
			print "    name \"mango-cava\""
			print "    path \"" fifo "\""
			print "    format \"44100:16:2\""
			print "    mixer_type \"software\""
			print "    enabled \"yes\""
			print "}"
			print "# mango-cava-fifo end"
		}
		{ line[NR] = $0 }
		END {
			seen = 0
			for (i = 1; i <= NR; i++) {
				if (line[i] ~ /^# mango-cava-fifo begin[[:space:]]*$/) {
					j = i + 1
					end = 0
					while (j <= NR) {
						if (line[j] ~ /^# mango-cava-fifo end[[:space:]]*$/) {
							end = 1
							break
						}
						j++
					}
					if (end) {
						if (!seen) {
							emit()
							seen = 1
						}
						i = j
						continue
					}
				}
				print line[i]
			}
			if (!seen) {
				if (NR > 0) {
					print ""
				}
				emit()
			}
		}
	' "$mpd_conf" >"$tmp"; then
		rm -f "$tmp"
		warn "could not update $mpd_conf"
		return 0
	fi
	if cmp -s "$tmp" "$mpd_conf"; then
		rm -f "$tmp"
		info "mpd.conf already has the mango-cava FIFO output"
	else
		commit_tmp "$tmp" "$mpd_conf"
		info "configured mpd FIFO output in $mpd_conf"
	fi
}

apply_cava() {
	local tmp
	mkdir -p "$cava_dir" || {
		warn "could not create $cava_dir"
		return 0
	}
	backup_once "$cava_conf"

	tmp="$(mktemp "$TMPDIR/mango-cava.XXXXXX")" || {
		warn "could not create a temporary file in $TMPDIR"
		return 0
	}
	local input_file="/dev/null"
	if [[ -f "$cava_conf" ]]; then
		input_file="$cava_conf"
	fi
	if ! awk -v fifo="$fifo" '
		BEGIN {
			in_input = 0
			saw_input = 0
		}
		function emit() {
			print "method = fifo"
			print "source = " fifo
			print "sample_rate = 44100"
			print "sample_bits = 16"
			print "channels = 2"
		}
		/^\[/ {
			if ($0 ~ /^\[input\][[:space:]]*$/) {
				in_input = 1
				print
				if (!saw_input) {
					saw_input = 1
					emit()
				}
				next
			}
			in_input = 0
			print
			next
		}
		in_input && /^[[:space:]]*(method|source|sample_rate|sample_bits|channels)[[:space:]]*=/ {
			next
		}
		{ print }
		END {
			if (!saw_input) {
				if (NR > 0) {
					print ""
				}
				print "[input]"
				emit()
			}
		}
	' "$input_file" >"$tmp"; then
		rm -f "$tmp"
		warn "could not update $cava_conf"
		return 0
	fi
	if [[ -f "$cava_conf" ]] && cmp -s "$tmp" "$cava_conf"; then
		rm -f "$tmp"
		info "cava config already uses the mpd FIFO input"
	else
		commit_tmp "$tmp" "$cava_conf"
		info "configured cava FIFO input in $cava_conf"
	fi
}

apply_pulse() {
	local monitor="auto" sink tmp
	if command -v pactl >/dev/null 2>&1; then
		if [[ -n "${MANGO_AUDIO_MONITOR:-}" ]]; then
			monitor="$MANGO_AUDIO_MONITOR"
		elif [[ -n "${PULSE_SERVER:-}" ]]; then
			sink="$(pactl get-default-sink 2>/dev/null || true)"
			if [[ -n "$sink" ]]; then
				monitor="${sink}.monitor"
			fi
		fi
	fi
	if [[ -z "$monitor" ]]; then
		monitor="auto"
	fi

	tmp="$(mktemp "$TMPDIR/mango-cava-pulse.XXXXXX")" || {
		warn "could not create a temporary file in $TMPDIR"
		return 0
	}
	printf '[input]\nmethod = pulse\nsource = %s\n' "$monitor" >"$tmp" || {
		rm -f "$tmp"
		warn "could not write $cava_pulse"
		return 0
	}
	if [[ -f "$cava_pulse" ]] && cmp -s "$tmp" "$cava_pulse"; then
		rm -f "$tmp"
		info "PulseAudio fallback config already current ($monitor)"
	else
		commit_tmp "$tmp" "$cava_pulse"
		info "wrote PulseAudio fallback config ($monitor) to $cava_pulse"
	fi
}

install_wrapper() {
	local src dest tmp script_dir
	script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)" || script_dir=""
	if [[ -z "$script_dir" ]]; then
		warn "could not locate the wrapper next to this script; skipping install"
		return 0
	fi
	src="$script_dir/cava-mango"
	dest="$PREFIX/bin/cava-mango"
	if [[ ! -f "$src" ]]; then
		warn "cava-mango wrapper not found next to this script; skipping install"
		return 0
	fi
	if [[ ! -d "$PREFIX/bin" ]]; then
		warn "$PREFIX/bin does not exist; skipping cava-mango install"
		return 0
	fi
	if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
		info "cava-mango already installed at $dest"
		return 0
	fi
	tmp="$(mktemp "$TMPDIR/mango-cava-wrap.XXXXXX")" || {
		warn "could not create a temporary file in $TMPDIR"
		return 0
	}
	if ! cp "$src" "$tmp" || ! chmod 0755 "$tmp"; then
		rm -f "$tmp"
		warn "could not stage cava-mango"
		return 0
	fi
	if ! mv -f "$tmp" "$dest"; then
		rm -f "$tmp"
		warn "could not install $dest"
		return 0
	fi
	info "installed cava-mango at $dest"
}

main() {
	if ! command -v mpd >/dev/null 2>&1 || ! command -v cava >/dev/null 2>&1; then
		info "mpd/cava not installed; skipping"
		return 0
	fi
	mkdir -p "$TMPDIR" || {
		warn "could not create $TMPDIR"
		return 0
	}
	apply_mpd
	apply_cava
	apply_pulse
	install_wrapper
	info "cava-mango configured; start mpd for the FIFO input, or run it without mpd for the PulseAudio fallback"
}

main "$@"
