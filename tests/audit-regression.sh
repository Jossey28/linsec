#!/usr/bin/env bash
# Temporary fixtures only. No root access, live profiles or package changes.
# shellcheck disable=SC1091,SC2329
set -eo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
log() { :; }
log_dir="$tmp/log"
mkdir "$log_dir" "$tmp/bin"

# The package inventory must not add items to the removal menu.
for cmd in find realpath sort awk; do
	ln -s "$(type -P "$cmd")" "$tmp/bin/$cmd"
done
(
	PATH="$tmp/bin"
	pkg_backend=apt-get
	cl-new() { echo menu >>"$tmp/actions"; }
	apt-get() { echo remove >>"$tmp/actions"; }
	ufpm() { return 1; }
	dpkg-query() {
		echo query >>"$tmp/queries"
		printf 'installed\t%s\t1.0\n' manaplus aisleriot chntpw cupp cupp3 hunt hunter
		printf 'config-files\tcupp\t0.9\n'
	}
	source scripts/software/package-audit.sh
)
[[ $(<"$tmp/queries") == query && ! -e $tmp/actions ]] || fail 'package query or removal'
[[ $(<"$log_dir/package-inventory.txt") == "$(printf '%s\t1.0\n' manaplus aisleriot chntpw cupp cupp3 hunt)" ]] ||
	fail 'exact installed package names'
echo 'PASS single package inventory and no automatic removals'

# Extract only the search function. Never source the permission-changing steps.
sed -n '/^filesystem_scan() {$/,/^}$/p' scripts/filesystem.sh >"$tmp/scan.sh"
source "$tmp/scan.sh"
root_dir="$tmp/fs"
home="$root_dir/home/alice"
mkdir -p "$home/.ssh" "$root_dir"/{root,etc,tmp}
touch "$home"/{.rhosts,.ssh/rc,café,-dash,normal,Track.OGG} "$root_dir/etc/test" "$root_dir/root/clip.mp4"
weird="$home/"$'odd\nname.ogg'
weird_config="$root_dir/etc/"$'line\nbreak'
touch "$weird_config" "$weird" "$root_dir/tmp/pruned.ogg" "$root_dir/etc/system.ogg"
chmod 666 "$weird" "$root_dir/tmp/pruned.ogg"
chmod 6755 "$home/-dash"
ln -s missing "$home/broken"
printf 'stale\0' >"$log_dir/prohibited-media.txt"
(
	declare -A id_bounds=([SYS_UID_MAX]=0 [SYS_GID_MAX]=0)
	# Use the real prune wrapper with its absolute paths rooted in the fixture.
	sed "s|-path /|-path $root_dir/|g" bash-lib/find.sh >"$tmp/find.sh"
	source "$tmp/find.sh"
	filesystem_scan "$root_dir"
)
has_entry() {
	local entry
	while IFS= read -r -d '' entry; do
		[[ $entry == "$2" ]] && return 0
	done <"$log_dir/$1.txt"
	fail "$1 missing $2"
}
has_entry world-writables "$weird"
has_entry suid-binaries "$home/-dash"
has_entry sgid-binaries "$home/-dash"
has_entry broken-symlinks "$home/broken"
has_entry non-ascii-paths "$home/café"
has_entry non-alphanumeric-leads "$home/-dash"
if ((UID > 0)); then
	has_entry etc-user-owned "$root_dir/etc/test"
	has_entry etc-user-owned "$weird_config"
fi
has_entry bad-user-configs "$home/.ssh/rc"
has_entry bad-user-configs "$home/.rhosts"
if grep -Fzq 'pruned.ogg' "$log_dir/world-writables.txt"; then fail 'pruned directory'; fi
mapfile -d '' -t media <"$log_dir/prohibited-media.txt"
[[ ${#media[@]} == 3 ]] || fail 'stale or unrelated media'
for file in "$weird" "$home/Track.OGG" "$root_dir/root/clip.mp4"; do
	has_entry prohibited-media "$file"
	[[ -f $file ]] || fail 'media removed'
done
echo 'PASS combined filesystem reports, pruning and media with unusual names'

# Public trust records only. Exercise both generations of NSS attribute IDs.
python3 -I - "$root_dir" <<'PY'
import hashlib
import sqlite3
import sys
from pathlib import Path

root = Path(sys.argv[1])
home = root / "home/alice"
for path, flag, key, kind, trust, digest in (
    (home / ".pki/nssdb", "ace536358", "ace5363b4", 0xce534353, 0xce534352, hashlib.sha1),
    (home / ".local/share/pki/nssdb", "a62c", "a635", 11, 1, hashlib.sha256),
):
    path.mkdir(parents=True)
    with sqlite3.connect(path / "cert9.db") as db:
        db.execute(f"CREATE TABLE nssPublic (a0, a3, a11, {flag}, {key})")
        blocked, client = (3, 4) if kind == 11 else (0xce53435a, 0xce53435b)
        for der, value in ((b"trusted", trust), (b"blocked", blocked), (b"client", client)):
            db.execute("INSERT INTO nssPublic VALUES (x'00000001', ?, ?, NULL, NULL)", (der, der))
            db.execute("INSERT INTO nssPublic VALUES (?, NULL, NULL, ?, ?)",
                       (kind.to_bytes(4, "big"), value.to_bytes(4, "big"), digest(der).digest()))
    db.close()

path = home / ".config/google-chrome/Profile 1"
path.mkdir(parents=True)
with sqlite3.connect(path / "ServerCertificate") as db:
    db.execute("CREATE TABLE certificates (der_cert BLOB, trust_settings BLOB)")
    for trust in (1, 2, 3):
        db.execute("INSERT INTO certificates VALUES (?, ?)", (bytes([trust]), bytes([10, 2, 8, trust])))
db.close()
policy = root / "etc/chromium/policies/managed"
policy.mkdir(parents=True)
(policy / "test.json").write_text('{"CACertificatesWithConstraints":[{"certificate":"AQID"}]}')
PY
passwd_arr=('alice:x:1000:1000::/home/alice:/bin/bash')
sed "s|certificates.py / |certificates.py \"$root_dir\" |" scripts/software/certificates.sh >"$tmp/certificates.sh"
grep -Fq "$root_dir" "$tmp/certificates.sh" || fail 'certificate test root'
if ( PATH="$tmp/bin"; source "$tmp/certificates.sh" ); then fail 'missing Python reported as success'; fi
cp -a "$root_dir" "$tmp/before"
( source "$tmp/certificates.sh" )
report="$log_dir/certificates.txt"
[[ $(grep -c '^Review' "$report") == 4 && $(grep -c "'trusted'" "$report") == 2 ]] || fail 'NSS trust filter'
grep -q 'Chromium server trust.*SHA256=084fed08' "$report" || fail 'Chromium trust filter'
grep -q 'CACertificatesWithConstraints.*SHA256=039058c6' "$report" || fail 'managed policy'
diff -qr --no-dereference "$tmp/before" "$root_dir" || fail 'certificate scan changed files'
printf 'pending' >"$home/.config/google-chrome/Profile 1/ServerCertificate-wal"
if ( source "$tmp/certificates.sh" ); then fail 'missed pending journal'; fi
grep -q '^Incomplete.*pending journal' "$report" || fail 'missing coverage warning'
echo 'PASS read-only Chrome, NSS and managed certificate review'

# No Chrome profile, shared NSS database or managed policy in this tree.
other="$tmp/other"
profile="$other/home/alice"
for directory in '.mozilla/firefox/example.default-release' 'snap/example/common/.mozilla/example/test' \
	'.var/app/org.example.App/.mozilla/example/test' '.example/custom-profile'; do
	mkdir -p "$profile/$directory"
	cp "$home/.pki/nssdb/cert9.db" "$profile/$directory/"
done
touch "$profile/.example/profiles.ini"
mkdir -p "$profile/.config/OtherVendor/Browser/Default" "$other/usr/local/share/ca-certificates"
cp "$home/.config/google-chrome/Profile 1/ServerCertificate" "$profile/.config/OtherVendor/Browser/Default/"
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'AQID' '-----END CERTIFICATE-----' >"$other/usr/local/share/ca-certificates/local.crt"
printf '%s\n' "${passwd_arr[@]}" | python3 -I scripts/software/certificates.py "$other" >"$report"
[[ $(grep -c '^Review' "$report") == 6 ]] || fail 'browser-independent trust discovery'
grep -q 'Local anchor.*SHA256=039058c6' "$report" || fail 'local trust anchor'
grep -q 'OtherVendor.*Chromium server trust' "$report" || fail 'vendor profile'
for directory in firefox snap .var/app .example; do
	grep -Fq "/$directory/" "$report" || fail "missing profile $directory"
done
echo 'PASS Firefox, Snap, Flatpak, other profile names and system anchors without Chrome'

mkdir -p "$profile/.config/Bad" "$profile/.config/Link"
printf 'invalid database' >"$profile/.config/Bad/cert9.db"
ln -s "$profile/.example/custom-profile/cert9.db" "$profile/.config/Link/cert9.db"
ln -s ServerCertificate "$profile/.config/Link/ServerCertificate"
touch "$profile/.config/Bad/cert8.db"
if printf '%s\n' "${passwd_arr[@]}" | python3 -I scripts/software/certificates.py "$other" >"$report"; then
	fail 'incomplete coverage reported as successful'
fi
[[ $(grep -c '^Review' "$report") == 6 && $(grep -c '^Incomplete' "$report") == 4 ]] ||
	fail 'invalid or linked store obscured valid findings'
echo 'PASS invalid, legacy and symlinked databases reported separately'
