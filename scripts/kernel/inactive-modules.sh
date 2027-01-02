#!/usr/bin/env bash





#
# Inactive Module Management
#
# Block all currently inactive modules from ever loading.
if [[ ! -d /lib/modules/$(uname -r) ]]; then
	log e 'The kernel modules for your active kernel no longer exist on the disk, please restart your machine.'
	exit 11
fi
#
# Compare normalized names, counting duplicate module files only once.
if ! inactive="$(
	find "/lib/modules/$(uname -r)" -type f -name '*.ko*' -printf '%f\n' |
		awk '
			{ gsub(/_/, "-", $1) }
			FILENAME == ARGV[1] { loaded[$1] = 1; next }
			{ sub(/[.]ko.*/, "", $1) }
			!($1 in loaded) { print $1 }
		' /proc/modules - | sort -u
)"; then
	log e 'Could not determine inactive kernel modules.'
	exit 11
fi
[[ -n ${inactive} ]] || exit 0
mapfile -t mods <<<"${inactive}"
if confirm 'Prevent currently unused kernel modules from ever being loaded'; then
	printf 'install %s /bin/false\n' "${mods[@]}" >>/etc/modprobe.d/hardening.conf || exit 11
	log i 'The new blacklist can be found at "/etc/modprobe.d/hardening.conf".'
fi
