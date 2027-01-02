#!/usr/bin/env bash





#
# Review Local Certificate Trust
#
report="${log_dir}/certificates.txt"
if ! python3 -I -c 'import sqlite3, ssl, sys; sys.exit(sys.version_info < (3, 9))' &>/dev/null; then
	log w 'Certificate review requires Python 3.9 or later with SQLite and SSL support.'
	exit 1
fi
if ! printf '%s\n' "${passwd_arr[@]}" | python3 -I scripts/software/certificates.py / >"${report}"; then
	log w "Certificate review incomplete. See ${report@Q} for details."
	exit 1
fi
if grep -q '^Review' "${report}"; then
	log w "Review local certificate trust in ${report@Q}"
fi
