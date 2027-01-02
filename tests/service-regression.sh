#!/usr/bin/env bash
# Offline fixtures for service configuration, package checks and sync failures.
# shellcheck disable=SC1091,SC2329
set -eo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
log() { :; }
confirm() { return 1; }
mkdir -p "$tmp/bin" "$tmp/systemd" "$tmp/log"
for cmd in awk find sed mv mkdir cp; do
	ln -s "$(type -P "$cmd")" "$tmp/bin/$cmd"
done

# 77ad5a5 and 680b2a7. Use the real parser with active, commented and invalid bounds.
cat >"$tmp/login.defs" <<'DEFS'
  UID_MIN 1100
# UID_MIN 500
#UID_MIN 600
SYS_UID_MAX 900
SYS_UID_MAX 400invalid
DEFS
sed -n '/^declare -A id_bounds=/,/^done .*login[.]defs/p' main.sh |
	sed "s|/etc/login.defs|$tmp/login.defs|g" >"$tmp/bounds.sh"
(
	source "$tmp/bounds.sh"
	[[ ${#id_bounds[@]} == 8 && ${id_bounds[UID_MIN]} == 1100 && ${id_bounds[SYS_UID_MAX]} == 900 &&
		${id_bounds[GID_MIN]} == 1000 ]] || fail 'login.defs comments or invalid bounds'
)
echo 'PASS active UID bounds and fallback defaults'

# 4469937. Raw NUL-delimited paths must survive spaces, quotes and newlines.
unit="$tmp/systemd/"$'owner\'s\ncustom.service'
touch "$unit"
sed "s|/etc/systemd/system|$tmp/systemd|g" scripts/software/service-baselining.sh >"$tmp/baseline.sh"
(
	init=systemd
	log_dir="$tmp/log"
	source "$tmp/baseline.sh"
)
printf '%s\0' "$unit" >"$tmp/expected"
cmp "$tmp/expected" "$tmp/log/custom-services.txt" || fail 'quoted unit path'
[[ ! -s $tmp/log/masked-services.txt ]] || fail 'phantom masked service'
echo 'PASS exact unit paths and empty logs'

# 07f335a. Missing files can make pacman return nonzero. Do not report a
# clean audit if the command itself failed.
pacman_check() (
	PATH="$tmp/bin"
	pkg_backend=pacman
	init=other
	mode="$1"
	pacman() {
		[[ $* == '-Q -k' ]] || exit 90
		[[ $mode == report ]] || return 2
		printf '%s\n' 'clean: 3 total files, 0 missing files' 'one: 1 total file, 1 missing file' 'two: 4 total files, 2 missing files'
		return 1
	}
	cl-new() { shift 2; printf '%s\n' "$@" >"$tmp/packages"; }
	source scripts/software/integrity.sh
)
pacman_check report
[[ $(<"$tmp/packages") == $'one\ntwo' ]] || fail 'pacman missing-file selection'
if pacman_check error; then fail 'pacman error reported as clean'; fi
echo 'PASS pacman singular, plural, zero and failure cases'

# c22ec2f and d9b3ede. Use fixture directories and no real package or service tools.
ssh_setup() (
	mode="$1"
	root="$tmp/$mode"
	mkdir -p "$root/etc/ssh"
	echo original >"$root/etc/ssh/sshd_config"
	sed -e "s|/etc/ssh|$root/etc/ssh|g" -e "s|/root/|$root/root/|g" scripts/software/mains/ssh.sh >"$root/script"
	PATH="$tmp/bin"
	init=systemd
	pkg_backend=apt-get
	date() { echo 123; }
	systemctl() {
		if [[ $1 == is-active ]]; then [[ $mode != inactive ]]; return; fi
		[[ $* == 'restart ssh' ]] || exit 91
		echo "restart $(<"$root/etc/ssh/sshd_config")" >>"$root/events"
		[[ $mode != restart-error || $(<"$root/etc/ssh/sshd_config") == original ]]
	}
	apt-get() {
		[[ $* == *'--reinstall openssh-server'* ]] || exit 92
		mkdir -p "$root/etc/ssh"
		echo reinstall >>"$root/events"
		[[ $mode != package-error ]]
	}
	ssh-keygen() { :; }
	sshd() {
		[[ $1 == -t && $2 == -f && -s $3 ]] || exit 93
		echo validate >>"$root/events"
		[[ $mode != invalid ]]
	}
	install() {
		[[ ${!#} == "$root/etc/ssh/sshd_config" ]] || exit 94
		echo preset >"${!#}"
	}
	source "$root/script"
)
ssh_setup active >/dev/null
[[ $(<"$tmp/active/events") == $'reinstall\nvalidate\nrestart preset' ]] || fail 'SSH restart order'
ssh_setup inactive >/dev/null
[[ $(<"$tmp/inactive/events") == $'reinstall\nvalidate' ]] || fail 'started inactive SSH'
for mode in package-error invalid restart-error; do
	status=0
	ssh_setup "$mode" >/dev/null || status=$?
	[[ $status == 11 && $(<"$tmp/$mode/etc/ssh/sshd_config") == original &&
		$(tail -1 "$tmp/$mode/events") == 'restart original' ]] || fail "SSH rollback on $mode"
done
echo 'PASS SSH validation, active service restart and rollback'

# 8427fb0. Extract only the fetch step. Never execute the commit or push.
mkdir -p "$tmp/sync/cnf/nginx"
sed -n '/^ *git config user.email/,/^ *git add /{ /^ *git /!p; }' .github/workflows/sync-upstream.yml >"$tmp/download"
(
	cd "$tmp/sync"
	echo original >cnf/nginx/security-hardening.conf
	mktemp() { echo "$tmp/downloaded"; }
	curl() {
		if [[ $1 != --fail ]]; then
			echo 'error page'
			return 0
		fi
		echo 'error page' >"${!#}"
		return 22
	}
	PATH="$tmp/bin"
	status=0
	( source "$tmp/download" ) || status=$?
	[[ $status == 1 && $(<cnf/nginx/security-hardening.conf) == original ]] || fail 'failed sync overwrote snippet'
)
echo 'PASS HTTP error preserves the existing Nginx snippet'
