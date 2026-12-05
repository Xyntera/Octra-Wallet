# PVAC Key Upgrade — What the Official CLI Actually Does

Research notes from a full read of octra-labs/webcli `a9a6ce6` (2026-12-05),
plus live probes of the mainnet node. Companion to the v1.3.x registration
failure: the synced PVAC core derives an *extended* key profile that the
node's RPC registration rejects (`pvac_ser: bad version`), while every key
already on mainnet is the legacy v1 profile.

## How webcli handles key state

- Local key: `serialize_pubkey_b64()` of the extended-profile key.
- Remote key: `octra_pvacPubkey`. Three states — **current** (equal),
  **compatible** (remote is the legacy key this local key extends:
  `pvac_pubkey_is_key_bound_extension`, same params/H/omega, extension adds
  the circuit-PRF commitment), **foreign** (different key — hard error,
  "use key switch to reset").
- Encrypt refuses unless the key is *current*: HTTP 409 "pvac key is not
  registered; run encryption key upgrade first". Upstream never encrypts
  against a merely-compatible legacy key.

## The upgrade: a `key_switch` transaction (not the RPC)

`POST /api/key_switch` → `pvac_start_plan` → `submit_pvac_upgrade_tx`:

1. Status (`pvac_upgrade_status_json`) classifies the account into a mode:
   `current`, `empty_key_switch` (no encrypted balance cipher — includes
   fresh wallets and legacy-key/empty-balance wallets), `cipher_proof`,
   `key_bound_migration`, `legacy_public_migration`,
   `legacy_commitment_migration`, `legacy_zero_reset`, `blocked`.
   Only the balance-carrying modes build migration proofs
   (`build_pvac_migration_payload`, `cipher_migration`); the
   `empty_key_switch` mode submits with an **empty migration object**.
2. Fee: `octra_recommendedFee["key_switch"]` (live on mainnet:
   recommended ≈ 1.006 OCT, stealth class), subject to a client-side
   safety cap (`pvac_upgrade_policy`).
3. Tx (`fill_pvac_key_switch_tx`): `from = to_ = self`, amount `0`,
   `op_type = "key_switch"`, message
   `encryption key switch | new_key:<sha256(pubkey)[..8] hex>`,
   `encrypted_data` = JSON `{ "new_pubkey": <extended b64>, "aes_kat":
   <hex>, ...migration }`. If `proof_policy & 2`, it also embeds
   `owner_cipher` / `owner_proof`: an encryption of a random seed under
   the new key plus a cipher proof whose blinding is
   `SHA256("octra:pvac:key_owner" ‖ 0x00 ‖ address)`.
4. Signed as a normal transaction and submitted via `octra_submit`;
   the client persists the pending upgrade (hash + nonce) so a retry
   reuses the same nonce instead of double-submitting.

## The catch: the live node is behind the client

- Proof policy and migration routing come from
  `octra_pvacMigrationStatus` (fallback: `octra_runtimeVersion`).
  **Both return "method not found" on https://octra.network/rpc today**
  (verified 2026-12-05) — the same endpoint webcli is configured to use.
  So the official client's own upgrade flow currently dies at
  `read_proof_policy` ("network proof arithmetic is unavailable").
- Consistent with observed network state: 463 stealth outputs ever,
  the most recent on 2026-10-19, none since.
- Whether the node accepts a `key_switch` *transaction* today cannot be
  verified without a funded account signing one; the RPC-side upgrade
  support is demonstrably absent.

## Implications for Octra Wallet

- **Legacy-profile route (Option A)** depends only on endpoints that are
  live and verified: `octra_registerPvacPubkey` accepts the legacy-format
  key (probe returned `status: ok`, format "compressed"), and all
  on-chain state (registered keys, stealth outputs, ciphers) is legacy
  `hfhe_v1`. The synced core already contains the legacy machinery
  (`legacy_v1_matrix`, `pvac_dec_value_legacy_i64`,
  `pvac_pubkey_is_legacy_v1_profile`).
- **Key-switch route (Option B)** is a faithful port of the above —
  simple for empty balances (one self-tx), heavy for balance-carrying
  accounts (five migration modes) — but it is **blocked on node support
  that is not deployed yet**. Revisit when `octra_pvacMigrationStatus`
  goes live; that method appearing is also the natural tripwire signal.
- Note: `octra_registerPvacPubkey` did not verify the probe's signature
  before storing a key (observed 2026-12-05). Worth reporting upstream.
