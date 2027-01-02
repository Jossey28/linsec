#!/usr/bin/env bash





#
# Environment
#
# Test BASH_VERSION when the login shell sources the profile.
# shellcheck disable=SC2016
profile=('[ -n "${BASH_VERSION:-}" ] || return 0')





#
# Shell Opts (via set)
#
declare -A unselected=()
while read -r index _; do
	unselected["${index}"]=''
done < <(set -o)
selected=()
while IFS='' read -r -d '' index; do
	selected+=("${index}")
	unset "unselected[${index}]"
done < <(PS2='Select sets to enable (unselected ones are presumed disabled)' cl-new -m -o "${!unselected[@]}")
for index in "${selected[@]}"; do
	profile+=("set -o ${index}")
done
for index in "${!unselected[@]}"; do
	profile+=("set +o ${index}")
done





#
# Shell Opts (via shopt)
#
declare -A unselected=()
while IFS=$' \t' read -r shopt _; do
	unselected+=(["${shopt}"]='')
done < <(shopt)
selected=()
while IFS='' read -r -d '' index; do
	selected+=("${index}")
	unset "unselected[${index}]"
done < <(PS2='Select shell options to enable, ones not selected will be disabled.' cl-new -m -o "${!unselected[@]}")
((${#selected[@]})) && profile+=("shopt -s ${selected[*]}")
((${#unselected[@]})) && profile+=("shopt -u ${!unselected[*]}")





#
# Builtins
#
declare -A unselected=()
while IFS=$' ' read -r _ builtin; do
	unselected+=(["${builtin}"]='')
done < <(enable)
disables=()
while IFS='' read -r -d '' index; do
	disables+=("${index}")
done < <(PS2='Select Bash builtins to disable.' cl-new -m -o "${!unselected[@]}")
((${#disables[@]})) && profile+=("enable -n ${disables[*]}")





#
# Umask
#
until [[ ${umask} =~ ^[0-7]{1,4}$ ]]; do
	IFS='' read -r -p 'Please enter a UMASK: ' umask || exit 1
done
profile+=("umask ${umask}")





#
# Miscellaneous
#
declare -A unselected=(
	['Disable LD_PRELOAD']="declare -r LD_PRELOAD=''"
	['Harden LOGNAME']='declare -r LOGNAME'
	['Harden Bash history']="declare -r HISTFILE HISTSIZE='-1' HISTFILESIZE='-1' HISTIGNORE='' HISTCONTROL='ignoreboth'"
)
while IFS='' read -r -d '' index; do
	profile+=("${unselected["${index}"]}")
done < <(PS2='Select miscellaneous configurations to apply' cl-new -m -o "${!unselected[@]}")





#
# Apply
#
mapfile -t -d '' existing < <(find /etc/profile.d -type f -name 'linsec-profile-*.sh' -print0)
if ((${#existing[@]})); then
	log w 'Confirmed presence of existing Linsec shell profile(s).'
	selection="$(PS2='Delete, disable or keep?' cl-new Keep Disable Delete)"
	case "${selection}" in
	'Disable')
		for path in "${existing[@]}"; do
			mv -v -- "${path}"{,'.bak'}
		done
		;;
	'Delete')
		rm -v -- "${existing[@]}"
		;;
	esac
fi
file_export="$(mktemp /etc/profile.d/linsec-profile-XXXXXXXX.sh)" || exit 1
printf '%s\n' "${profile[@]}" >"${file_export}" && chmod 644 "${file_export}"
