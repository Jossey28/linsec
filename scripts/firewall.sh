#!/usr/bin/env bash





#
# Environment Setup
#
suffix="-$(date +%s).bak"
firewalls=(
	'Uncomplicated Firewall (UFW)'
	'Firewall Daemon (FirewallD)'
)
if hash pfctl &>/dev/null; then
	selection='Packet Filters (pf)'
else
	selection="$(PS2='Select your firewall of choice' cl-new "${firewalls[@]}")"
fi





#
# Main
#
case "${selection}" in
*'(UFW)'*)
	for module in ip_tables iptable_filter; do
		modprobe "${module}" &&
			log i "${module} kernel module is loaded."
	done
	mv -v /etc/ufw{,"${suffix}"}
	case "${pkg_backend}" in
	'apt-get')
		"${pkg_backend}" install --reinstall -y\
			-o Dpkg::Options::='--force-confnew'\
			-o Dpkg::Options::='--force-confmiss'\
			ufw
		;;
	'dnf'|'yum')
		"${pkg_backend}" install -y ufw
		;;
	'pacman')
		"${pkg_backend}" -S ufw --noconfirm
		;;
	esac
	mkdir -p /etc/ufw
	touch /etc/ufw/before.rules /etc/ufw/before6.rules /etc/ufw/after.rules /etc/ufw/after6.rules
	ufw reset
	ufw default deny incoming
	ufw default allow outgoing
	systemctl unmask ufw
	systemctl enable --now ufw
	ufw --force enable
	;;
*'(FirewallD)'*)
	mv -v /etc/firewalld{,"${suffix}"}
	case "${pkg_backend}" in
	'apt-get')
		"${pkg_backend}" install --reinstall -y firewalld -o Dpkg::Options::='--force-confnew' -o Dpkg::Options::='--force-confmiss'
		;;
	'dnf'|'yum')
		"${pkg_backend}" install -y firewalld
		;;
	'pacman')
		"${pkg_backend}" -S --noconfirm firewalld
		;;
	esac
	systemctl unmask firewalld
	systemctl enable --now firewalld
	firewall-cmd --reset-to-defaults
	firewall-cmd --set-default-zone public
	firewall-cmd --permanent --load-zone-defaults public
	firewall-cmd --permanent --add-icmp-block echo-request && log i 'Blocked ICMP echo requests.'
	firewall-cmd --permanent --add-icmp-block timestamp-reply && log i 'Blocked ICMP timestamp replies.'
	firewall-cmd --permanent --add-icmp-block timestamp-request && log i 'Blocked ICMP timestamp requests.'
	firewall-cmd --permanent --add-icmp-block redirect && log i 'Blocked ICMP redirects.'
	firewall-cmd --permanent --add-icmp-block address-mask-request && log i 'Blocked ICMP address mask requests.'
	firewall-cmd --permanent --add-icmp-block address-mask-reply && log i 'Blocked ICMP address mask replies.'
	firewall-cmd --permanent --add-icmp-block router-solicitation && log i 'Blocked ICMP router solicitation requests.'
	firewall-cmd --permanent --add-icmp-block router-advertisement && log i 'Blocked ICMP router advertisement requests.'
	firewall-cmd --permanent --add-icmp-block information-request && log i 'Blocked ICMP information requests.'
	firewall-cmd --permanent --add-icmp-block information-reply && log i 'Blocked ICMP information replies.'
	firewall-cmd --reload
	;;
*'(pf)'*)
	pkg install -f -y FreeBSD-pf && log i 'Reinstalled pf.'
	backup="/etc/pf.conf${suffix}"
	if [[ -e /etc/pf.conf ]]; then
		mv -v /etc/pf.conf "${backup}" || exit 11
		log i 'Backed up current pf configuration.'
	fi
	if install -o 0 -g wheel -m 640 cnf/pf.conf /etc/pf.conf &&
		pfctl -n -f /etc/pf.conf && pfctl -f /etc/pf.conf; then
		log i 'Reloaded pf configuration.'
		[[ ! -f ${backup} ]] || rm -v "${backup}"
	else
		log e 'Failed to install, validate or load the new pf configuration.'
		if [[ -f ${backup} ]]; then
			mv -v -f "${backup}" /etc/pf.conf || exit 11
			pfctl -f /etc/pf.conf && log i 'Reloaded original pf configuration.'
		else
			rm -f /etc/pf.conf
		fi
		exit 11
	fi
	sysrc pf_enable=YES
	service pf restart
	;;
esac
