#!/usr/bin/env python3
"""The Android signing key, made the same every time from one secret.

The repository is public, so the key can't live in it, and GitHub can't save
a file into its own secrets. Instead the build derives the key from
ANDROID_SIGNING_SEED (one GitHub secret, 64 hex characters): the same seed
always gives the same RSA key and the same certificate, so every build is
signed alike and a new version installs over the old one. Android links
(App Links) check that certificate's SHA-256, printed by --fingerprint.

    python3 tool/signing_key.py --out android/app/release.p12   # writes the keystore
    python3 tool/signing_key.py --fingerprint                     # prints the SHA-256

The seed is read from the environment only, never from an argument (it
would show in the process list). The keystore's password is derived from the
seed too, and handed to Gradle through ANDROID_KEYSTORE_PASSWORD.
"""

import argparse
import datetime
import hashlib
import hmac
import os
import sys

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

ALIAS = "almalab"
BITS = 4096
E = 65537
SMALL_PRIMES = [p for p in range(3, 2000) if all(p % d for d in range(2, int(p**0.5) + 1))]


class Drbg:
    """A deterministic stream of bytes from the seed (HMAC-SHA256 in counter mode)."""

    def __init__(self, seed: bytes, label: bytes):
        self.key = hmac.new(seed, b"almalab-android-signing:" + label, hashlib.sha256).digest()
        self.counter = 0

    def bytes(self, n: int) -> bytes:
        out = b""
        while len(out) < n:
            out += hmac.new(self.key, self.counter.to_bytes(8, "big"), hashlib.sha256).digest()
            self.counter += 1
        return out[:n]

    def below(self, limit: int) -> int:
        size = (limit.bit_length() + 7) // 8 + 8
        return int.from_bytes(self.bytes(size), "big") % limit


def probably_prime(n: int, drbg: Drbg, rounds: int = 64) -> bool:
    if n < 2:
        return False
    for p in SMALL_PRIMES:
        if n % p == 0:
            return n == p
    d, s = n - 1, 0
    while d % 2 == 0:
        d //= 2
        s += 1
    for _ in range(rounds):
        a = 2 + drbg.below(n - 3)
        x = pow(a, d, n)
        if x in (1, n - 1):
            continue
        for _ in range(s - 1):
            x = pow(x, 2, n)
            if x == n - 1:
                break
        else:
            return False
    return True


def prime(drbg: Drbg, bits: int) -> int:
    while True:
        candidate = int.from_bytes(drbg.bytes(bits // 8), "big")
        candidate |= (1 << (bits - 1)) | (1 << (bits - 2)) | 1
        if (candidate - 1) % E == 0:
            continue
        if probably_prime(candidate, drbg):
            return candidate


def derive(seed_hex: str):
    seed = bytes.fromhex(seed_hex)
    if len(seed) < 32:
        raise SystemExit("ANDROID_SIGNING_SEED must be at least 64 hex characters")
    p = prime(Drbg(seed, b"p"), BITS // 2)
    q = prime(Drbg(seed, b"q"), BITS // 2)
    if p == q:
        raise SystemExit("seed gave equal primes")
    if p < q:
        p, q = q, p
    n = p * q
    phi = (p - 1) * (q - 1)
    d = pow(E, -1, phi)
    numbers = rsa.RSAPrivateNumbers(
        p=p, q=q, d=d, dmp1=d % (p - 1), dmq1=d % (q - 1), iqmp=pow(q, -1, p), public_numbers=rsa.RSAPublicNumbers(E, n)
    )
    key = numbers.private_key()
    # Everything in the certificate is fixed, and RSA PKCS#1 v1.5 signatures
    # are deterministic: the same seed gives the same certificate, byte for byte.
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Al-Malab"), x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Al-Malab")])
    cert = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(key.public_key())
        .serial_number(int.from_bytes(hashlib.sha256(b"serial" + seed).digest()[:8], "big") | 1)
        .not_valid_before(datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc))
        .not_valid_after(datetime.datetime(2076, 1, 1, tzinfo=datetime.timezone.utc))
        .sign(key, hashes.SHA256())
    )
    password = hmac.new(seed, b"keystore-password", hashlib.sha256).hexdigest()
    return key, cert, password


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", help="write the PKCS#12 keystore here")
    parser.add_argument("--fingerprint", action="store_true", help="print the certificate's SHA-256 (public)")
    parser.add_argument("--github-env", help="append ANDROID_KEYSTORE_PASSWORD to this file (GitHub's $GITHUB_ENV)")
    args = parser.parse_args()
    seed = os.environ.get("ANDROID_SIGNING_SEED", "").strip()
    if not seed:
        raise SystemExit("ANDROID_SIGNING_SEED is not set")
    key, cert, password = derive(seed)
    if args.out:
        data = pkcs12.serialize_key_and_certificates(
            ALIAS.encode(), key, cert, None, serialization.BestAvailableEncryption(password.encode())
        )
        with open(args.out, "wb") as f:
            f.write(data)
        os.chmod(args.out, 0o600)
    if args.github_env:
        # Hidden in the job's log from here on, like a secret.
        print(f"::add-mask::{password}")
        with open(args.github_env, "a") as f:
            f.write(f"ANDROID_KEYSTORE_PASSWORD={password}\n")
    if args.fingerprint:
        digest = cert.fingerprint(hashes.SHA256()).hex().upper()
        print(":".join(digest[i : i + 2] for i in range(0, len(digest), 2)))
    if not (args.out or args.fingerprint or args.github_env):
        parser.print_help(sys.stderr)


if __name__ == "__main__":
    main()
