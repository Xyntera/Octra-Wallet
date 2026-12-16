#!/usr/bin/env python3
"""PVAC byte-compat vector harness — the automated Dec 5 tripwire.

Pins the deterministic surface of both vendored PVAC stacks
(legacy-v1 = native/vendor/webcli-legacy, extended-v2 =
native/vendor/webcli @ a9a6ce6) to fixed-seed vectors generated
from the C++ core itself:

  * keygen pubkey SHA-256 + length per profile (the known anchors:
    legacy 95f9e13083de12050b231f27…, extended
    87ab83b3a63846db47f70d7a… for the 0..31 test seed)
  * aes_kat
  * seeded encrypt (enc_value_seeded) cipher SHA-256 per profile
  * Pedersen amount commitment from encrypt_balance
  * derive_view_keypair (stealth view keys)
  * a pvac_ser v1–v5 cipher corpus (vectors/corpus/cipher_v*.bin)
    with per-version decrypt expectations, including the pinned
    Dec 5 hazard: the extended stack silently mis-decodes legacy
    v1/v2 ciphers (ok:true, garbage field_hi) instead of erroring.
    If an upstream sync ever fixes that, this harness fails loudly
    and the pin must be updated deliberately.
  * malformed ciphers (bad magic / bad version / truncated) must
    error, never decode.

Any upstream sync that changes keygen, serialization, or seeded
encryption formats fails here before it can ship.

Usage:
  pvac_vectors.py [liboctra_core.so]            # check (default)
  pvac_vectors.py --generate [liboctra_core.so] # regenerate vectors

Corpus provenance: cipher_v2.bin is the legacy stack's native
seeded encryption of 90046250 µOCT; cipher_v3.bin is the extended
stack's. cipher_v1.bin is derived from v2 by stripping each
layer's PC section (the v1 layer layout has no PC) and setting
version=1; cipher_v4.bin / cipher_v5.bin are derived from v3 by
stripping each layer's R_com/R_PC/PC sections (the v4+ public
layer layout) and setting version=4 / 5. Every derived blob was
decrypt-verified against its profile's stack at generation time
(90046250 round-trips), matching pvac_serialize.hpp read_layer
version rules in both trees. Regeneration rewrites vectors.json
and the corpus; review the diff before committing it — a changed
vector means a changed wire format.
"""
import base64
import ctypes
import hashlib
import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
VECTORS_PATH = os.path.join(HERE, "vectors", "vectors.json")
CORPUS_DIR = os.path.join(HERE, "vectors", "corpus")

SEED = bytes(range(32))            # wallet private-key seed
ENC_SEED = bytes(range(32, 64))    # seeded-encrypt seed
BLINDING = bytes([7] * 32)
AMOUNT = "90046250"                # 90.04625 OCT, the Dec 5 amount
SMALL_AMOUNT = "777"


def load_lib(path):
    lib = ctypes.CDLL(os.path.abspath(path))
    lib.octra_core_free_string.argtypes = [ctypes.c_void_p]
    stacks = {}
    for profile, symbol in (
        ("legacy", "octra_core_execute_privacy_operation"),
        ("extended", "octra_core_ext_execute_privacy_operation"),
    ):
        fn = getattr(lib, symbol)
        fn.argtypes = [ctypes.c_char_p]
        fn.restype = ctypes.c_void_p
        stacks[profile] = fn
    return lib, stacks


def call(lib, fn, payload):
    ptr = fn(json.dumps(payload).encode())
    try:
        return json.loads(ctypes.string_at(ptr).decode())
    finally:
        lib.octra_core_free_string(ptr)


def b64(raw):
    return base64.b64encode(raw).decode()


def cipher_raw(encoded):
    assert encoded.startswith("hfhe_v1|"), encoded[:32]
    return base64.b64decode(encoded.split("|", 1)[1])


def sha256_hex(raw):
    return hashlib.sha256(raw).hexdigest()


# ── cipher corpus derivation ─────────────────────────────────────

def _layer_spans(raw):
    """(version, [(layer_start, layer_head_end)], rest_offset).

    Layer head = rule byte + seed/parents. What follows the head
    depends on the serialization version (see pvac_serialize.hpp
    read_layer in both vendored trees):
      v1: R_com
      v2: R_com, PC count + points
      v3: R_com, R_PC count + points, PC count + points
      v4+: nothing (public layer layout)
    """
    assert raw[:4] == b"PVAC", "bad magic"
    version, tag = raw[4], raw[5]
    assert tag == 0, "not a cipher"
    pos = 6
    _slots, pos = struct.unpack_from("<Q", raw, pos)[0], pos + 8
    n_layers, pos = struct.unpack_from("<Q", raw, pos)[0], pos + 8
    spans = []
    for _ in range(n_layers):
        start = pos
        rule = raw[pos]
        pos += 1 + (24 if rule == 0 else 8)  # BASE seed / PROD parents
        head_end = pos
        if version < 4:
            pos += 32  # R_com
        if version == 3:
            n_rpc, pos = struct.unpack_from("<Q", raw, pos)[0], pos + 8
            pos += 32 * n_rpc
        if 2 <= version < 4:
            n_pc, pos = struct.unpack_from("<Q", raw, pos)[0], pos + 8
            pos += 32 * n_pc
        spans.append((start, head_end))
    return version, spans, pos


def derive_cipher(raw, target_version):
    """Re-layout a native cipher blob as another pvac_ser version.

    Only the layer sections change; slots/c0/edges are copied
    verbatim. v1 keeps R_com and drops PC; v4/v5 drop
    R_com/R_PC/PC entirely.
    """
    _version, spans, rest = _layer_spans(raw)
    out = bytearray(raw[:4])
    out.append(target_version)
    out.append(0)  # TAG_CIPHER
    out += raw[6:22]  # slots + layer count
    for start, head_end in spans:
        out += raw[start:head_end]
        if target_version == 1:
            out += raw[head_end:head_end + 32]  # keep R_com
    out += raw[rest:]
    return bytes(out)


# ── vector collection ────────────────────────────────────────────

def collect(lib, stacks):
    vectors = {
        "seed_hex": SEED.hex(),
        "enc_seed_hex": ENC_SEED.hex(),
        "blinding_hex": BLINDING.hex(),
        "amount_raw": AMOUNT,
        "small_amount_raw": SMALL_AMOUNT,
        "profiles": {},
        "corpus": {},
    }
    native_ciphers = {}
    for profile, fn in stacks.items():
        reg = call(lib, fn, {"op": "register_pubkey",
                             "private_key_b64": b64(SEED)})
        assert reg["ok"], reg
        pubkey = base64.b64decode(reg["pubkey_b64"])

        enc = call(lib, fn, {"op": "fhe_encrypt",
                             "private_key_b64": b64(SEED),
                             "amount_raw": AMOUNT,
                             "seed_b64": b64(ENC_SEED)})
        assert enc["ok"], enc
        raw = cipher_raw(enc["cipher"])
        native_ciphers[profile] = raw

        bal = call(lib, fn, {"op": "encrypt_balance",
                             "private_key_b64": b64(SEED),
                             "amount_raw": SMALL_AMOUNT,
                             "seed_b64": b64(ENC_SEED),
                             "blinding_b64": b64(BLINDING)})
        assert bal["ok"], bal
        bal_cipher = cipher_raw(bal["encrypted_data"]["cipher"])

        view = call(lib, fn, {"op": "derive_view_keypair",
                              "private_key_b64": b64(SEED)})
        assert view["ok"], view

        vectors["profiles"][profile] = {
            "pubkey_sha256": sha256_hex(pubkey),
            "pubkey_len": len(pubkey),
            "aes_kat_hex": reg["aes_kat_hex"],
            "cipher_sha256": sha256_hex(raw),
            "cipher_len": len(raw),
            "cipher_version": raw[4],
            "encrypt_balance_cipher_sha256": sha256_hex(bal_cipher),
            "amount_commitment_b64":
                bal["encrypted_data"]["amount_commitment"],
            "view_private_key_b64": view["view_private_key_b64"],
            "view_public_key_b64": view["view_public_key_b64"],
        }

    corpus = {
        1: derive_cipher(native_ciphers["legacy"], 1),
        2: native_ciphers["legacy"],
        3: native_ciphers["extended"],
        4: derive_cipher(native_ciphers["extended"], 4),
        5: derive_cipher(native_ciphers["extended"], 5),
    }
    for version, raw in corpus.items():
        vectors["corpus"][f"cipher_v{version}"] = {
            "file": f"corpus/cipher_v{version}.bin",
            "sha256": sha256_hex(raw),
            "len": len(raw),
            "version": version,
        }
    return vectors, corpus


def decrypt(lib, fn, raw):
    return call(lib, fn, {
        "op": "fhe_decrypt",
        "private_key_b64": b64(SEED),
        "cipher": "hfhe_v1|" + b64(raw),
    })


# Expected corpus behaviour, pinned from the Dec 5 incident:
# legacy stack reads v1/v2, rejects v3+ with bad version; extended
# stack reads v3/v4/v5 and *silently mis-decodes* v1/v2 (ok:true
# with a nonzero field_hi garbage value). The mis-decode pins are
# deliberate tripwires, not desired behaviour.
CORPUS_EXPECT = {
    # version: {profile: "amount" | "error" | "misdecode"}
    1: {"legacy": "amount", "extended": "misdecode"},
    2: {"legacy": "amount", "extended": "misdecode"},
    3: {"legacy": "error", "extended": "amount"},
    4: {"legacy": "error", "extended": "amount"},
    5: {"legacy": "error", "extended": "amount"},
}


def check_corpus(lib, stacks, corpus):
    failures = []
    for version, raw in sorted(corpus.items()):
        for profile, fn in stacks.items():
            expect = CORPUS_EXPECT[version][profile]
            result = decrypt(lib, fn, raw)
            label = f"corpus v{version} under {profile}"
            if expect == "amount":
                if not result.get("ok") or \
                        result.get("amount_raw") != AMOUNT or \
                        result.get("field_hi") != "0":
                    failures.append(f"{label}: expected {AMOUNT}, "
                                    f"got {result}")
            elif expect == "error":
                if result.get("ok"):
                    failures.append(f"{label}: expected error, "
                                    f"got {result}")
            else:  # misdecode pin
                if not result.get("ok") or \
                        result.get("field_hi") in (None, "0"):
                    failures.append(
                        f"{label}: Dec 5 mis-decode pin changed "
                        f"(expected ok:true with field_hi != 0), "
                        f"got {result} — if upstream fixed the "
                        f"silent mis-decode, update CORPUS_EXPECT "
                        f"deliberately")
    # Malformed inputs must error on both stacks, never decode.
    good = corpus[2]
    malformed = {
        "bad magic": b"XXXX" + good[4:],
        "bad version": good[:4] + bytes([0x7F]) + good[5:],
        "truncated": good[:len(good) // 2],
        "empty": b"",
    }
    for name, raw in malformed.items():
        for profile, fn in stacks.items():
            result = decrypt(lib, fn, raw)
            if result.get("ok"):
                failures.append(
                    f"malformed {name} under {profile}: "
                    f"expected error, got {result}")
    return failures


def main():
    args = [a for a in sys.argv[1:] if a != "--generate"]
    generate = "--generate" in sys.argv
    lib_path = args[0] if args else \
        "native/cpp/target/local/liboctra_core.so"
    lib, stacks = load_lib(lib_path)

    vectors, corpus = collect(lib, stacks)

    if generate:
        os.makedirs(CORPUS_DIR, exist_ok=True)
        for version, raw in corpus.items():
            with open(os.path.join(
                    CORPUS_DIR, f"cipher_v{version}.bin"), "wb") as f:
                f.write(raw)
        with open(VECTORS_PATH, "w") as f:
            json.dump(vectors, f, indent=2, sort_keys=True)
            f.write("\n")
        print(f"wrote {VECTORS_PATH} and {len(corpus)} corpus blobs")
        failures = check_corpus(lib, stacks, corpus)
    else:
        with open(VECTORS_PATH) as f:
            pinned = json.load(f)
        failures = []
        if vectors != pinned:
            for profile in pinned["profiles"]:
                for key, want in pinned["profiles"][profile].items():
                    got = vectors["profiles"][profile].get(key)
                    if got != want:
                        failures.append(
                            f"{profile}.{key}: pinned {want}, "
                            f"got {got}")
            for name, want in pinned["corpus"].items():
                got = vectors["corpus"].get(name)
                if got != want:
                    failures.append(f"{name}: pinned {want}, got {got}")
            if not failures:
                failures.append("vectors differ from pinned file "
                                "(seed/amount metadata?)")
        # Corpus blobs on disk must match the pinned hashes and
        # behave as pinned under both stacks.
        disk_corpus = {}
        for version in range(1, 6):
            path = os.path.join(CORPUS_DIR, f"cipher_v{version}.bin")
            with open(path, "rb") as f:
                raw = f.read()
            disk_corpus[version] = raw
            want = pinned["corpus"][f"cipher_v{version}"]["sha256"]
            if sha256_hex(raw) != want:
                failures.append(
                    f"corpus cipher_v{version}.bin hash mismatch: "
                    f"pinned {want}, got {sha256_hex(raw)}")
        failures += check_corpus(lib, stacks, disk_corpus)

    if failures:
        print("PVAC VECTOR CHECK FAILED:")
        for failure in failures:
            print(f"  - {failure}")
        return 1
    print("pvac vectors ok: keygen/encrypt/commit/aes_kat/view "
          "pinned for both profiles; corpus v1-v5 behaviour pinned")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
