#!/usr/bin/env python3
"""Report local TLS trust candidates without loading NSS modules or key stores."""

import base64
import hashlib
import json
import os
import sqlite3
import ssl
import sys
from contextlib import closing
from pathlib import Path


def nss(db):
    # NSS stores the public certificate and its server trust in separate rows.
    # Older NSS uses SHA-1 as the join key. Always report SHA-256 to the user.
    columns = {row[1] for row in db.execute("PRAGMA table_info(nssPublic)")}
    modern = {"a62c", "a635"} <= columns
    legacy = {"ace536358", "ace5363b4"} <= columns
    if not (modern or legacy):
        raise ValueError("unknown NSS schema")
    trusted = set()
    if modern:
        trusted.update(row[0] for row in db.execute(
            "SELECT a635 FROM nssPublic WHERE a0 = x'0000000B' "
            "AND a62c IN (x'00000001', x'00000002')"
        ))
    if legacy:
        trusted.update(row[0] for row in db.execute(
            "SELECT ace5363b4 FROM nssPublic WHERE a0 = x'CE534353' "
            "AND ace536358 IN (x'CE534351', x'CE534352')"
        ))

    for name, der in db.execute("SELECT a3, a11 FROM nssPublic WHERE a0 = x'00000001'"):
        if (hashlib.sha256(der).digest() in trusted or
                (legacy and hashlib.sha1(der, usedforsecurity=False).digest() in trusted)):
            yield (name or b"").decode(errors="replace"), der


def chromium(db):
    # Chromium server_certificate_database.proto, CertificateMetadata.trust.
    # The nested trust_type is followed by optional DNS/IP constraints.
    unknown = False
    for der, metadata in db.execute("SELECT der_cert, trust_settings FROM certificates"):
        if metadata.startswith(b"\x0a\x02\x08\x03"):
            yield "Chromium server trust", der
        elif not metadata.startswith((b"\x0a\x02\x08\x01", b"\x0a\x02\x08\x02")):
            unknown = True
    if unknown:
        raise ValueError("unknown Chromium trust metadata")


def certificates(path):
    if path.name == "cert8.db":
        raise ValueError("legacy NSS database")
    if path.suffix == ".json":
        policy = json.loads(path.read_text(encoding="utf-8"))
        for key in ("CACertificates", "CACertificatesWithConstraints"):
            for item in policy.get(key, []):
                value = item if key == "CACertificates" else item["certificate"]
                yield key, base64.b64decode(value, validate=True)
    elif path.suffix in (".crt", ".pem"):
        yield "Local anchor", ssl.PEM_cert_to_DER_cert(path.read_text(encoding="ascii"))
    else:
        # immutable prevents SQLite creating journal or shared-memory files.
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True)) as db:
            db.execute("PRAGMA trusted_schema=OFF")
            yield from nss(db) if path.name == "cert9.db" else chromium(db)
        for suffix in ("-wal", "-journal"):
            journal = path.with_name(path.name + suffix)
            if journal.exists() and journal.stat().st_size:
                raise ValueError("pending journal, close the browser and recheck")


def profile_stores(home):
    # Look for store formats, independent of the browser executable or profile
    # name. Limit descent to vendor/product/profile, avoiding browser caches.
    bases = [home, *home.glob("snap/*/common"), *home.glob(".var/app/*")]
    for base in bases:
        directories = [base / name for name in (
            ".pki", ".local/share/pki", ".config", ".mozilla",
        )]
        if base.parent.name == "app":
            directories.extend((base / "config", base / "data/pki"))
        directories.extend(p.parent for p in base.glob(".*/profiles.ini"))
        for directory in set(directories):
            if not directory.is_dir() or directory.is_symlink():
                continue
            for current, subdirs, files in os.walk(directory):
                folder = Path(current)
                if len(folder.relative_to(directory).parts) >= 3:
                    subdirs.clear()
                for name in ("cert9.db", "cert8.db", "ServerCertificate"):
                    if name in files:
                        yield folder / name


def sources(root, accounts):
    for pattern in ("etc/*/policies/managed/*.json", "etc/opt/*/policies/managed/*.json"):
        for path in root.glob(pattern):
            yield "system", path
    for path in (root / "usr/local/share/ca-certificates").rglob("*.crt"):
        yield "system", path
    for path in (root / "etc/pki/ca-trust/source/anchors").glob("*"):
        if path.suffix in (".crt", ".pem"):
            yield "system", path

    seen = set()
    for entry in accounts:
        fields = entry.split(":")
        if len(fields) != 7 or not fields[5].startswith("/") or fields[5] == "/":
            continue
        home = root / fields[5].lstrip("/")
        if home in seen:
            continue
        seen.add(home)
        for path in sorted(set(profile_stores(home))):
            yield fields[0], path


def main(root, accounts):
    checked = incomplete = 0
    for user, path in sources(root, accounts):
        try:
            if path.resolve() != path or not path.is_file():
                raise ValueError("symlink or non-regular file")
            for name, der in certificates(path):
                print("Review", ascii(user), ascii(str(path)), ascii(name),
                      "SHA256=" + hashlib.sha256(der).hexdigest(), sep="\t")
            checked += 1
        except (OSError, sqlite3.Error, ValueError, TypeError, KeyError, AttributeError, RuntimeError) as error:
            print("Incomplete", ascii(str(path)), ascii(str(error)), sep="\t")
            incomplete += 1
    print(f"Checked {checked} sources, {incomplete} incomplete.")
    return int(bool(incomplete))


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), sys.stdin))
