#!/usr/bin/env bash





#
# Environment Setup
#
mapfile -t shells < <(grep -E '^/' /etc/shells)
#
# Map display labels back to account names and retain the UID seen at startup.
# Keep low-UID accounts with interactive shells visible in either mode.
exclude_nonlogin=0
if confirm 'Exclude accounts with nologin or false shells from audit'; then
	exclude_nonlogin=1
fi
declare -A reverse_lookup selected_uids
user_vanities=()
group_vanities=()
for entry in "${passwd_arr[@]}"; do
	IFS=':' read -r -d $'\n' user _ uid gid _ _ shell <<<"${entry}"
	if ((exclude_nonlogin)) && [[ ${shell} =~ /(nologin|false)$ ]]; then
		continue
	fi
	if ! identity="$(id -- "${user}" 2>/dev/null)"; then
		log w "Could not resolve ${user@Q}, skipping."
		continue
	fi
	selected_uids["${user}"]="${uid}"
	user_vanities+=("${identity} sh=${shell@Q}")
	reverse_lookup["${user_vanities[-1]}"]="${user}"
done
for entry in "${groups_arr[@]}"; do
	IFS=':' read -r -d $'\n' group _ gid _ <<<"${entry}"
	group_vanities+=("gid=${gid}(${group})")
	reverse_lookup["${group_vanities[-1]}"]="${group}"
done





#
# Account Task
#
((${#user_vanities[@]})) || exit 0
account_task="$(PS2='Select account task' cl-new -o 'Modify user accounts' 'Delete users')" || exit "$?"
if [[ ${account_task} == 'Delete users' ]]; then
	mapfile -t -d '' selections < <(PS2='Select users to delete' cl-new -m -o -- "${user_vanities[@]}")
	((${#selections[@]})) || exit 0
	targets=()
	for selection in "${selections[@]}"; do
		targets+=("${reverse_lookup["${selection}"]:?Unknown account selection}")
	done
	confirm "Delete these users and keep their home directories: ${targets[*]}" || exit 0
	#
	# Read sessions after confirmation and recheck each UID just before deletion.
	operator="$(logname 2>/dev/null)" || operator=''
	if ! current="$(id -un)" || [[ -z ${current} ]]; then
		log e 'Unable to identify the current user. No accounts were removed.'
		exit 1
	fi
	if ! sessions="$(who)"; then
		log e 'Unable to check active sessions. No accounts were removed.'
		exit 1
	fi
	declare -A active=()
	while read -r login _; do
		[[ -n ${login} ]] && active["${login}"]=1
	done <<<"${sessions}"
	failures=0
	for user in "${targets[@]}"; do
		if [[ ${user} == root || ${user} == "${SUDO_USER:-}" || ${user} == "${USER:-}" ||
			${user} == "${operator}" || ${user} == "${current}" || -n ${active["${user}"]} ||
			${selected_uids["${user}"]} == 0 ]]; then
			log e "Refusing to delete protected account ${user@Q}."
		elif ! live_uid="$(id -u -- "${user}" 2>/dev/null)" || [[ ! ${live_uid} =~ ^[1-9][0-9]*$ ||
			${live_uid} != "${selected_uids["${user}"]}" || ${live_uid} == "${SUDO_UID:-}" ]]; then
			log e "Identity changed or could not be verified for ${user@Q}. Skipping."
		elif userdel -- "${user}"; then
			continue
		else
			log e "Could not delete ${user@Q} (userdel exited ${?})."
		fi
		((failures += 1))
	done
	if ((failures)); then
		log e "Failed to remove ${failures} of ${#targets[@]} selected accounts."
		exit 1
	fi
	exit 0
elif [[ ${account_task} != 'Modify user accounts' ]]; then
	exit 0
fi





#
# Modify Accounts
#
modify_status=0
mapfile -t -d '' selections < <(PS2='Select users to modify' cl-new -m -o "${user_vanities[@]}")
for selection in "${selections[@]}"; do
	declare -A index=()
	choices=(
		'Lock user'
		'Remove password'
		'Set manual password'
		'Set random password'
		'Expire password'
		'Change shell'
		'Change UID'
		'Change GID'
		'Change supplementary groups'
	)
	mapfile -t -d '' selections_2 < <(PS2='Modifying user: '"${selection}" cl-new -m -o "${choices[@]}")
	for selection_2 in "${selections_2[@]}"; do
		index["${selection_2}"]=1
	done
	if ((index['Remove password'] && (index['Set manual password'] + index['Set random password']))); then
		log e 'users.sh: [Remove password] is mutually exclusive with [Set manual/random password].'
		log i "users.sh: skipping all processing (as a result of the above error) for user: ${selection@Q}"
		continue
	elif ((index['Set random password'] && index['Set manual password'])); then
		log e 'users.sh: [Set manual/random password] are mutually exclusive with each other.'
		log i "users.sh: skipping all processing (as a result of the above error) for user: ${selection@Q}"
		continue
	fi
	user="${reverse_lookup["${selection}"]}"
	if ((index['Lock user'])); then
		if [[ ${user} == root || ${user} == "${SUDO_USER:-}" || ${user} == "$(logname 2>/dev/null)" ]]; then
			confirm "Are you really sure you want to lock ${user@Q}" || continue
		fi
		passwd -l "${user}" || modify_status=$?
	fi
	if ((index['Remove password'])); then
		passwd "${user}" -d || modify_status=$?
	fi
	if ((index['Set manual password'])); then
		passwd "${user}" || modify_status=$?
	fi
	if ((index['Set random password'])); then
		symbols="$(tr < /dev/random --complement --delete '[0-9!@#$%^&*()[]{};,.`~]' | head -c 6)"
		alnums_1="$(mktemp XXXX --dry-run)"
		alnums_2="$(mktemp XXXX --dry-run)"
		rng_passwd="${symbols:0:3}${alnums_1,,}${alnums_2^^}${symbols:3:3}"
		echo "${user}:${rng_passwd}"
		chpasswd <<<"${user}:${rng_passwd}" || modify_status=$?
	fi
	if ((index['Expire password'])); then
		passwd -e "${user}" || modify_status=$?
	fi
	if ((index['Change shell'])); then
		unset shell
		if shell="$(PS2="Pick the new shell for user: ${user@Q}" cl-new "${shells[@]}")" && [[ -n ${shell} ]]; then
			usermod -s "${shell}" "${user}" || modify_status=$?
		fi
	fi
	if ((index['Change UID'])); then
		unset uid
		while read -e -r -p 'Enter the new UID: ' uid; do
			[[ ${uid} =~ ^[0-9]+$ ]] || continue
			id -n -u "${uid}" &>/dev/null && continue
			usermod -u "${uid}" "${user}" || modify_status=$?
			break
		done
	fi
	if ((index['Change GID'])); then
		unset primary_group
		if group_selection="$(PS2="Select the new primary group for ${user@Q}" cl-new -o "${group_vanities[@]}")" && [[ -n ${group_selection} ]]; then
			primary_group="${reverse_lookup["${group_selection}"]}"
			if [[ -n ${primary_group} ]]; then
				usermod -g "${primary_group}" "${user}" || modify_status=$?
			fi
		fi
	fi
	if ((index['Change supplementary groups'])); then
		unset supplementary_groups selections_3
		mapfile -t -d '' selections_3 < <(PS2="Select new supplementary groups for ${user@Q}" cl-new -m -o "${group_vanities[@]}")
		for selection_3 in "${selections_3[@]}"; do
			supplementary_groups+=("${reverse_lookup["${selection_3}"]}")
		done
		group_list="${supplementary_groups[*]}"
		if [[ -n ${group_list} ]]; then
			usermod -G "${group_list// /,}" "${user}" || modify_status=$?
		fi
	fi
done
exit "${modify_status}"
