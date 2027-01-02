#!/usr/bin/env bash





#
# Reset & Regen
#
# Record the service state before reinstalling so only an active daemon is restarted.
declare -A ssh
ssh[root]='/etc/ssh'
ssh[backup]="${ssh[root]}.$(date +%s).bak"
ssh[service]=sshd
[[ ${pkg_backend} == apt-get ]] && ssh[service]=ssh
ssh[active]=0
if [[ ${init} == systemd ]]; then
	systemctl is-active --quiet "${ssh[service]}" && ssh[active]=1
elif service "${ssh[service]}" status &>/dev/null; then
	ssh[active]=1
fi
restart_ssh() {
	((ssh[active])) || return 0
	if [[ ${init} != systemd ]]; then
		service "${ssh[service]}" restart
	elif [[ ${ssh[service]} == ssh ]]; then
		systemctl restart ssh
	else
		systemctl restart sshd
	fi
}
restore_ssh() {
	log e 'SSH setup failed.'
	if [[ -d ${ssh[backup]} ]]; then
		if [[ -e ${ssh[root]} ]]; then
			mv -v "${ssh[root]}" "${ssh[backup]}.failed" || exit 11
		fi
		mv -v "${ssh[backup]}" "${ssh[root]}" || exit 11
		log i 'Restored the previous SSH configuration.'
		restart_ssh || log e 'Could not restart SSH with the restored configuration.'
	fi
	exit 11
}
if [[ -e ${ssh[backup]} || -e ${ssh[backup]}.failed ]]; then
	log e 'SSH backup path already exists.'
	exit 11
fi
if [[ -d ${ssh[root]} ]]; then
	mv -v "${ssh[root]}" "${ssh[backup]}" || exit 11
fi
#
# Reinstall SSHD
case "${pkg_backend}" in
	'apt-get') "${pkg_backend}" install --reinstall openssh-server -y -o Dpkg::Options::='--force-confnew' -o Dpkg::Options::='--force-confmiss' ;;
	'dnf') "${pkg_backend}" reinstall openssh-server -y ;;
	'yum') "${pkg_backend}" reinstall openssh-server -y ;;
	'pacman') "${pkg_backend}" -S openssh --noconfirm ;;
	'pkg') "${pkg_backend}" install -f sshd ;;
	*) restore_ssh ;;
esac || restore_ssh
#
# Generate missing host keys before checking the preset.
ssh-keygen -A || restore_ssh





#
# Validation
#
# Keep the backup until both validation and any required restart succeed.
sshd -t -f "${PWD}/cnf/sshd_config" || restore_ssh
install -o 0 -g 0 -m 640 -v cnf/sshd_config /etc/ssh/sshd_config || restore_ssh
restart_ssh || restore_ssh
ssh-keygen -f /root/.ssh/known_hosts -R localhost





#
# Optional Hardening
#
# Install fail2ban with the standard SSHD jails.
if confirm 'Install, enable and configure fail2ban for SSHD'; then
	case "${pkg_backend}" in
	'apt-get') "${pkg_backend}" install --reinstall fail2ban -y -o Dpkg::Options::='--force-confmiss' ;;
	'dnf') "${pkg_backend}" reinstall fail2ban -y ;;
	'yum') "${pkg_backend}" reinstall fail2ban -y ;;
	'pacman') "${pkg_backend}" -S fail2ban --noconfirm ;;
	'pkg') "${pkg_backend}" install -f fail2ban ;;
	esac
	mkdir -v -p /etc/fail2ban/jail.d
	install -v -m 640 -o 0 -g 0 cnf/f2b/sshd.local /etc/fail2ban/jail.d/sshd.local
	systemctl enable --now fail2ban
fi
