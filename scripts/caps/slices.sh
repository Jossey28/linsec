#!/usr/bin/env bash





#
# Modify/Verify
#
# Some invalid settings generate warnings with a successful exit status.
slices=(cnf/rsc-caps/slice-individual.slice cnf/rsc-caps/slice-shared.slice)
command -v systemd-analyze &>/dev/null || exit 11
while true; do
	if diagnostics="$(LC_ALL=C systemd-analyze verify "${slices[@]}" 2>&1)" &&
		[[ ${diagnostics} != *Invalid* && ${diagnostics} != *'Failed to parse'* &&
			${diagnostics} != *'Unknown key'* && ${diagnostics} != *'Unknown lvalue'* ]]; then
		break
	fi
	log w "${diagnostics}"
	"${EDITOR}" "${slices[@]}" cnf/rsc-caps/limits.conf || exit 1
done





#
# Install
#
install -m 640 -o 0 -g 0 -D -v cnf/rsc-caps/slice-individual.slice /etc/systemd/system/user-.slice.d/override.conf || exit 1
install -m 640 -o 0 -g 0 -D -v cnf/rsc-caps/slice-shared.slice /etc/systemd/system/user.slice.d/override.conf || exit 1
#
# Reload SystemD
systemctl daemon-reload
