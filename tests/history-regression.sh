#!/usr/bin/env bash
# Reproduce historical script behavior with fake system commands and paths.
# shellcheck disable=SC1091,SC2329
set -eo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
log() { :; }
mkdir -p "$tmp"/{bin,etc/modprobe.d,proc,lib/modules/test/extra}
for cmd in awk sort sed grep find cut uniq comm; do
	ln -s "$(type -P "$cmd")" "$tmp/bin/$cmd"
done

# c0187a9 and db40cb6. Only users with existing crontabs should be prompted.
cat >"$tmp/bin/crontab" <<'STUB'
#!/bin/sh
echo "$*" >>"$calls"
[ "$2" != empty ]
STUB
chmod 700 "$tmp/bin/crontab"
passwd_arr=('empty:x:1000:1000::/home/empty:/bin/bash' 'owner:x:1001:1001::/home/owner:/bin/bash')
(
	export calls="$tmp/calls"
	PATH="$tmp/bin"
	pause() { :; }
	source scripts/cron/crontab.sh
)
[[ $(<"$tmp/calls") == $'-u empty -l\n-u owner -l\n-e -u owner\n-r -i -u owner' ]] || fail 'crontab lookup'
status=0
( PATH="$tmp"; source scripts/cron/crontab.sh ) || status=$?
[[ $status == 11 ]] || fail 'missing crontab was ignored'
echo 'PASS crontab availability and per-user review'

# b8a3ca6. Interactive prompts must not consume the list of tasks.
(
	PATH="$tmp/bin"
	EDITOR=review
	find() { printf '%s\0' 'one job' $'second\njob'; }
	pause() { read -r reply; }
	review() { printf '%s\0' "$reply" "$2" >>"$tmp/edits"; }
	rm() { :; }
	source scripts/cron/anacron-cron.sh
) <<< $'yes\nno'
printf '%s\0' yes 'one job' no $'second\njob' >"$tmp/expected"
cmp "$tmp/expected" "$tmp/edits" || fail 'cron prompt consumed a task'
echo 'PASS task descriptors and unusual filenames'

# 41951c5 and 5ed4703. The UFW reset is deliberate. Preserve its ordering.
sed "s|/etc/|$tmp/etc/|g" scripts/firewall.sh >"$tmp/firewall.sh"
(
	PATH="$tmp/bin"
	pkg_backend=apt-get
	date() { echo 123; }
	cl-new() { echo 'Uncomplicated Firewall (UFW)'; }
	modprobe() { echo "module $*" >>"$tmp/ufw"; }
	touch() { echo "rules ${#}" >>"$tmp/ufw"; }
	mv() { :; }
	mkdir() { :; }
	apt-get() { :; }
	systemctl() { :; }
	ufw() { echo "$*" >>"$tmp/ufw"; }
	source "$tmp/firewall.sh"
)
[[ $(<"$tmp/ufw") == $'module ip_tables\nmodule iptable_filter\nrules 4\nreset\ndefault deny incoming\ndefault allow outgoing\n--force enable' ]] ||
	fail 'UFW setup order'
echo 'PASS individual module loads, rule files and UFW defaults'

# 3c459d0. A failed PF validation must restore the backup from this run.
move="$(type -P mv)"
touch "$tmp/bin/pfctl"
chmod 700 "$tmp/bin/pfctl"
echo original >"$tmp/etc/pf.conf"
status=0
(
	PATH="$tmp/bin"
	date() { echo 123; }
	pkg() { :; }
	install() { echo rejected >"$tmp/etc/pf.conf"; }
	pfctl() { [[ $1 != -n ]]; }
	mv() { "$move" "$@" >/dev/null; }
	rm() { echo "unexpected removal $*" >>"$tmp/unexpected"; }
	service() { echo restart >>"$tmp/unexpected"; }
	sysrc() { :; }
	source "$tmp/firewall.sh"
) || status=$?
[[ $status != 0 && ! -e $tmp/unexpected && $(<"$tmp/etc/pf.conf") == original ]] || fail 'PF rollback'
echo 'PASS timestamped PF rollback'

# 7e4ecf9 and 675f95d. Subtract loaded names from installed names, including
# compressed files, duplicates, aliases and loaded modules absent from disk.
sed -e "s|/lib/modules/|$tmp/lib/modules/|g" -e "s|/proc/modules|$tmp/proc/modules|g" \
	-e "s|/etc/modprobe.d/|$tmp/etc/modprobe.d/|g" scripts/kernel/inactive-modules.sh >"$tmp/modules.sh"
touch "$tmp/lib/modules/test"/{in_use.ko.xz,idle.ko.zst,extra/idle.ko,other.ko}
printf 'in_use 1 0\nloaded_only 1 0\n' >"$tmp/proc/modules"
modules() (
	PATH="$tmp/bin"
	uname() { echo test; }
	confirm() { return 0; }
	source "$tmp/modules.sh"
)
rules="$tmp/etc/modprobe.d/hardening.conf"
modules
[[ $(<"$rules") == $'install idle /bin/false\ninstall other /bin/false' ]] || fail 'incorrect inactive module list'
printf 'idle 1 0\nother 1 0\n' >>"$tmp/proc/modules"
: >"$rules"
modules
[[ ! -s $rules ]] || fail 'empty result wrote an install rule'
echo 'PASS installed-only kernel module selection and empty list'

# b3734e9, b8e3f88 and 66cd3fb. Generate a usable profile, leave the
# caller's positional parameters intact and disable only the old profile.
mkdir -p "$tmp/etc/profile.d" "$tmp/work"
old="$tmp/etc/profile.d/linsec-profile-old.sh"
echo old >"$old"
sed "s|/etc/profile.d|$tmp/etc/profile.d|g" scripts/caps/profile.sh >"$tmp/profile.sh"
(
	cd "$tmp/work"
	cl-new() {
		case "$PS2" in
		'Select sets'*) printf '%s\0' pipefail noclobber ;;
		'Select shell options to enable'*) printf '%s\0' globstar ;;
		'Delete, disable or keep?'*) echo Disable ;;
		esac
	}
	source "$tmp/profile.sh" <<<027
) >/dev/null
[[ -f $old.bak && ! -e $old ]] || fail 'old profile not disabled'
profiles=("$tmp/etc/profile.d"/linsec-profile-*.sh)
[[ ${#profiles[@]} == 1 && -s ${profiles[0]} ]] || fail 'missing or empty profile'
[[ -z $(find "$tmp/work" -type f -print -quit) ]] || fail 'profile written to descriptor number as path'
bash -n "${profiles[0]}"
bash --noprofile --norc -c '
	shopt -s nullglob
	source "$1"
	[[ $2 == sentinel && $# == 2 && -o pipefail && -o noclobber && $(umask) == 0027 ]] &&
		shopt -q globstar && ! shopt -q nullglob
' bash "${profiles[0]}" sentinel || fail 'profile options or positional parameters'
echo 'PASS profile content, previous profile handling and shell options'

# 89ec4ce. systemd-analyze can report an invalid limit and still return 0.
slices() (
	PATH="$tmp/bin"
	EDITOR=edit
	edit() {
		[[ ! -e $tmp/edited ]] || exit 90
		: >"$tmp/edited"
	}
	systemd-analyze() {
		echo "$*" >>"$tmp/verification"
		if [[ ! -e $tmp/edited ]]; then
			echo "$diagnostic" >&2
			return 0
		fi
		return 0
	}
	install() { [[ -f $tmp/edited ]] || exit 91; echo "$*" >>"$tmp/installed"; }
	systemctl() { echo "$*" >>"$tmp/installed"; }
	source scripts/caps/slices.sh
)
for diagnostic in 'Invalid memory limit' 'Unknown key in section [Slice]' 'Failed to parse CPU quota'; do
	rm -f -- "$tmp/edited" "$tmp/verification" "$tmp/installed"
	slices || fail "slice validation loop for $diagnostic"
	[[ $(grep -c 'slice-individual.slice.*slice-shared.slice' "$tmp/verification") == 2 ]] ||
		fail 'both slices must be validated after edits'
	[[ $(<"$tmp/installed") == *'user-.slice.d/override.conf'*'user.slice.d/override.conf'*'daemon-reload' ]] ||
		fail 'missing slice installation or daemon reload'
done
echo 'PASS slice warnings, revalidation and daemon reload'

# 94a7660. Rerun the Nginx setup with an existing include at end of line.
mkdir -p "$tmp/etc/nginx"
conf="$tmp/etc/nginx/nginx.conf"
printf 'http {\n  server {\n    include %s/etc/nginx/snippets/security-hardening.conf;\n  }\n}\n' "$tmp" >"$conf"
sed "s|/etc/nginx|$tmp/etc/nginx|g" scripts/software/mains/nginx.sh >"$tmp/nginx.sh"
(
	source bash-lib/config.sh
	source bash-lib/insq.sh
	systemctl() { :; }
	nginx() { return 0; }
	openssl() { :; }
	perm-fix() { :; }
	confirm() { return 1; }
	install() { cp "${@: -2}"; }
	source "$tmp/nginx.sh"
) >/dev/null
for snippet in security-hardening ssl-hardening server-tls; do
	[[ $(grep -Fc "include $tmp/etc/nginx/snippets/$snippet.conf;" "$conf") == 1 ]] || fail "duplicate or missing $snippet"
done
echo 'PASS Nginx snippet deduplication'

# 9ebaf00. No reinstall on an empty selection.
ln -s "$(type -P xargs)" "$tmp/bin/xargs"
cat >"$tmp/bin/dpkg" <<'STUB'
#!/bin/sh
case "$1" in
-V) echo '..5....T.  c /etc/foo' ;;
-S) echo 'example: /etc/foo' ;;
esac
STUB
chmod 700 "$tmp/bin/dpkg"
(
	PATH="$tmp/bin"
	pkg_backend=apt-get
	init=other
	confirm() { return 1; }
	cl-new() { echo "$*" >"$tmp/menu"; }
	apt-get() { echo "$*" >"$tmp/actions"; }
	source scripts/software/integrity.sh
)
[[ $(<"$tmp/menu") == *example && ! -e $tmp/actions ]] || fail 'cancelled reinstall'
echo 'PASS canceled integrity menu'

# 86a9dea, 36ab7af, 100d3ba, b1b05ea, c769a6f and 3627cb8.
if grep -Eq 'pam_pwquality[.]so.*remember=' cnf/auth/pwquality; then fail 'history option on pwquality'; fi
awk -F= '/^[a-z]/ { gsub(/[[:space:]]/, "", $1); if (++seen[$1] > 1) exit 1 }' cnf/sysctl/*/*.conf ||
	fail 'duplicate sysctl key'
grep -Fxq 'filter = nginx-bad-request' cnf/f2b/nginx.local || fail 'incorrect Nginx jail filter'
if grep -q '^sysrc' cnf/pf.conf; then fail 'shell command in pf.conf'; fi
grep -Fxq 'local_enable=YES' cnf/vsftpd.conf || fail 'local FTP disabled'
grep -Fxq 'anonymous_enable=NO' cnf/vsftpd.conf || fail 'FTP access defaults'
if grep -Eq '^[[:space:]]*deb.*-proposed' cnf/sources/ubuntu.repo; then fail 'proposed apt repository'; fi
echo 'PASS PAM, sysctl, Fail2ban, PF, FTP and APT defaults'

# 675f95d and 2c03ba3. main.sh sources this script with its own selections.
sed -e "s|/proc/modules|$tmp/proc/modules|g" -e "s|/etc/modprobe.d/|$tmp/etc/modprobe.d/|g" \
	scripts/kernel/active-modules.sh >"$tmp/active.sh"
ln -s "$(type -P tr)" "$tmp/bin/tr"
active_modules() (
	PATH="$tmp/bin"
	selections=('scripts/kernel/active-modules.sh' 'scripts/auth.sh')
	choice="$1"
	modinfo() {
		if [[ $1 == -d ]]; then echo description; elif [[ $1 == idle ]]; then echo one_dep; fi
	}
	cl-new() {
		shift 2
		printf '%s\n' "$@" >"$tmp/mod-menu"
		[[ -z $choice ]] || printf '%s\0' "$choice"
	}
	modprobe() { echo "$*" >"$tmp/mod-action"; }
	perm-fix() { :; }
	source "$tmp/active.sh"
)
active_modules ''
[[ ! -s $rules && ! -e $tmp/mod-action ]] || fail 'cancel inherited script filenames'
grep -q '^idle: .*Depends on one_dep$' "$tmp/mod-menu" || fail 'single dependency hidden'
active_modules 'idle: description - Depends on one_dep'
[[ $(<"$tmp/mod-action") == '-r idle' && $(<"$rules") == 'install idle /bin/false' ]] || fail 'wrong module selected'
echo 'PASS active module dependencies, cancellation and script selection isolation'

# a11f1af. Simulate a permission reset that strips SGID on directories.
mkdir -p "$tmp/logs/app"
sed -n '/^# General Logs$/,/^# AuditD logs$/p' scripts/filesystem.sh |
	sed "s|/var/log|$tmp/logs|g" >"$tmp/logs.sh"
(
	perm-fix() {
		if [[ $3 == 750 ]]; then
			while IFS='' read -r -d '' path; do
				[[ $path == "$tmp/logs/"* ]] || exit 1
				chmod g-s -- "$path"
			done
		fi
	}
	chmod 2750 "$tmp/logs/app"
	source "$tmp/logs.sh"
	[[ -g $tmp/logs/app ]] || fail 'lost log SGID'
	chmod g-s "$tmp/logs/app"
	source "$tmp/logs.sh"
	[[ ! -g $tmp/logs/app ]] || fail 'SGID added to unmarked directory'
)
echo 'PASS SGID restoration with and without marked log directories'

# 2cac5b7. A diff exit status of 1 is expected after a successful correction.
(
	hook="$PWD/hooks/lint.sh"
	mkdir "$tmp/repo"
	cd "$tmp/repo"
	unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
	git init -q
	printf '#!/usr/bin/env bash\n#\n# Header\n#\necho ok\n' >sample.sh
	git add sample.sh
	bash "$hook" --staged --fix >"$tmp/lint" 2>&1
	git diff --quiet -- sample.sh || fail 'header correction missing from index'
	[[ $(sed -n '7p' sample.sh) == '#' ]] || fail 'header spacing'
)
echo 'PASS staged header correction and lint continuation'
