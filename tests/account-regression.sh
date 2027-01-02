#!/usr/bin/env bash
# Only stubs are available for commands that change accounts.
# shellcheck disable=SC1091,SC2329
set -eo pipefail
export LC_ALL=C
runner_path="$PATH"
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
mkdir "$tmp/bin"
ln -s "$(type -P grep)" "$tmp/bin/grep"
USER=operator SUDO_USER=admin SUDO_UID=1002

batch() (
	PATH="$tmp/bin"
	passwd_arr=() groups_arr=()
	declare -A ids=([root]=0 [alias]=0 [operator]=1000 [console]=1001 [admin]=1002 [remote]=1003
		[gone]=1004 [changed]=1005 [busy]=1006 [alice]=1007 [bob]=1008 [current]=1009)
	for name in root alias operator console admin remote gone changed busy alice bob current; do
		passwd_arr+=("$name:x:${ids[$name]}:100::/home/$name:/bin/bash")
	done
	mode="$1"
	: >"$tmp/actions"
	: >"$tmp/review"
	: >"$tmp/messages"
	log() { echo "$*" >>"$tmp/messages"; }
	confirm() {
		[[ $1 == Exclude* ]] && return 1
		echo "$1" >>"$tmp/review"
		[[ $mode != decline ]]
	}
	logname() { echo console; }
	who() { [[ $mode != unavailable ]] || return 1; echo 'remote pts/0'; }
	id() {
		case "$1" in
		--) echo "$2" ;;
		-un) [[ $mode != unidentified ]] || return 1; echo current ;;
		-u)
			case "$3" in
			gone) return 1 ;;
			changed) echo 2020 ;;
			*) echo "${ids[$3]}" ;;
			esac
			;;
		esac
	}
	userdel() {
		echo "$*" >>"$tmp/actions"
		if [[ $2 == busy ]]; then return 9; fi
	}
	cl-new() {
		case "$PS2" in
		'Select account task')
			[[ $mode == cancel ]] || printf 'Delete users'
			;;
		'Select users to delete')
			[[ $mode == empty ]] && return 0
			shift 3
			for row in "$@"; do
				if [[ $mode == mixed || $row == 'alice '* || $row == 'bob '* ]]; then
					printf '%s\0' "$row"
				fi
			done
			;;
		esac
	}
	source scripts/users.sh
)

for mode in cancel empty decline; do
	batch "$mode"
	[[ ! -s $tmp/actions ]] || fail "$mode called userdel"
done
batch accepted
[[ $(<"$tmp/actions") == $'-- alice\n-- bob' ]] || fail 'unexpected removal arguments'
[[ $(<"$tmp/review") == 'Delete these users and keep their home directories: alice bob' ]] || fail 'expected one review with both names'
for mode in unavailable unidentified; do
	if batch "$mode"; then fail "$mode lookup failure not reported"; fi
	[[ ! -s $tmp/actions ]] || fail "$mode allowed deletion"
done
if batch mixed; then fail 'batch failures not reported'; fi
[[ $(<"$tmp/actions") == $'-- busy\n-- alice\n-- bob' ]] || fail 'protected, missing or changed user reached userdel, or batch stopped early'
grep -q 'userdel exited 9' "$tmp/messages" || fail 'lost userdel status'
echo 'PASS batch confirmation, cancellation, home preservation, identity and session guards, continuation'

# Use the real menus to select two accounts and answer the single review prompt.
(
	source bash-lib/config.sh
	source bash-lib/cl-new.sh
	source bash-lib/confirm.sh
	PATH="$tmp/bin"
	passwd_arr=('alice:x:1007:100::/home/alice:/bin/sh' 'bob:x:1008:100::/home/bob:/bin/sh')
	groups_arr=()
	clear() { :; }
	logname() { echo operator; }
	who() { :; }
	id() {
		case "$*" in
		-un) echo operator ;;
		--*) echo "$2" ;;
		'-u -- alice') echo 1007 ;;
		'-u -- bob') echo 1008 ;;
		*) return 1 ;;
		esac
	}
	userdel() { echo "$*" >>"$tmp/selected"; }
	source scripts/users.sh
) <<< $'n\n\e[B \n \e[B \ny' 2>"$tmp/ui"
[[ $(<"$tmp/selected") == $'-- alice\n-- bob' ]] || fail 'menu selection or confirmation'
echo 'PASS batch deletion through the library menus'

# A failed edit must survive a later success. EOF cancels a partial UID entry.
(
	PATH="$tmp/bin"
	passwd_arr=('alice:x:1001:100::/home/alice:/bin/sh')
	groups_arr=()
	id() { [[ $1 == -- ]] && echo "$2"; }
	confirm() { return 1; }
	cl-new() {
		case "$PS2" in
		'Select account task') printf 'Modify user accounts' ;;
		'Select users to modify') printf '%s\0' "${!#}" ;;
		'Modifying user:'*) printf '%s\0' 'Set manual password' 'Expire password' 'Change UID' ;;
		esac
	}
	passwd() { echo "$*" >>"$tmp/edits"; [[ $1 == -e ]] || return 8; }
	usermod() { echo "$*" >>"$tmp/edits"; }
	status=0
	( source scripts/users.sh ) < <(printf 1234) || status=$?
	[[ $status == 8 && $(<"$tmp/edits") == $'alice\n-e alice' ]] || fail 'edit status or partial UID'
)
echo 'PASS account edit failures and incomplete UID input'

# Run the actual selection loop against dummy scripts with startup probes stubbed.
sandbox="$tmp/runner"
mkdir -p "$sandbox"/{scripts,bash-lib,bin}
cp main.sh "$sandbox/"
cat >"$sandbox/bash-lib/stubs.sh" <<'STUBS'
log() { echo "$*"; }
confirm() { return 0; }
pause() { [[ $1 != 10 ]]; }
ufpm() { return 0; }
cl-new() { shift; printf '%s\0' "$@"; }
STUBS
for stub in which unshare git; do
	printf '#!/bin/sh\nexit 1\n' >"$sandbox/bin/$stub"
done
chmod 700 "$sandbox/bin/"*
ln -s "$(type -P sh)" "$sandbox/bin/nano"
run_main() { EDITOR="$tmp/invalid/editor" PATH="$sandbox/bin:$runner_path" bash "$sandbox/main.sh" >"$tmp/out" 2>&1; }
echo "echo editor=\$EDITOR" >"$sandbox/scripts/editor.sh"
echo 'exit 130' >"$sandbox/scripts/interrupt.sh"
echo 'if false; then echo unexpected; fi' >"$sandbox/scripts/skip.sh"
echo 'echo continued' >"$sandbox/scripts/z.sh"
run_main
grep -Fxq 'editor=nano' "$tmp/out" || fail 'invalid absolute editor accepted'
grep -q 'Sending SIGINT' "$tmp/out" || fail 'interrupt handler'
grep -q '^continued$' "$tmp/out" || fail 'did not continue after interrupt'
echo 'exit 7' >"$sandbox/scripts/a.sh"
echo 'return 9' >"$sandbox/scripts/b.sh"
echo 'false' >"$sandbox/scripts/c.sh"
status=0
run_main || status=$?
[[ $status == 7 ]] || fail 'first failure code'
for pair in a:7 b:9 c:1; do
	grep -Fq "script 'scripts/${pair%:*}.sh' failed with exit code ${pair#*:}." "$tmp/out" || fail "missing status $pair"
done
grep -Eq '^Scripts failed:[[:space:]]+3$' "$tmp/out" || fail 'failure count'
grep -q '^continued$' "$tmp/out" || fail 'did not continue after failure'
echo 'PASS failure summary, command and return statuses, interrupts and continuation'
