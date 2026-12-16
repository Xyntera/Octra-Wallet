//! Read-only `pvac_ser` parser/validator (PVAC glue plan
//! item 3): parse and shape-check PVAC pubkeys and ciphers from
//! untrusted chain bytes before they reach the C++ core, with
//! honest typed errors — in particular a wrong serialization
//! version for the active profile is rejected up front instead
//! of reaching a stack that silently mis-decodes it (the
//! 2026-12-05 incident: extended core + legacy v2 cipher =
//! garbage balance, `ok: true`).
//!
//! No FHE math: the C++ core still does all crypto. This mirrors
//! the validation in the vendored `pvac_serialize.hpp` readers
//! (extended tree, versions v1–v5; legacy tree knows v1–v2) plus
//! the `pvac_compress` range-coder unpack for compressed
//! pubkeys, so anything accepted here is structurally what the
//! C++ deserializers accept — and anything else fails typed,
//! never silently.
//!
//! Round-trip: parsed ciphers/pubkeys re-serialize
//! byte-identically (compressed pubkeys round-trip through the
//! unpacked raw form; re-compression stays C++-side).

use curve25519_dalek::ristretto::CompressedRistretto;

pub const MAGIC: &[u8; 4] = b"PVAC";
pub const TAG_CIPHER: u8 = 0;
pub const TAG_PUBKEY: u8 = 1;
const COMPRESSED_TAG: u8 = 0xEC;
const MAX_BITVEC_BITS: u64 = 1 << 20;
const MAX_CIPHER_SLOTS: u64 = 1 << 16;
const MAX_PUBLIC_CIPHER_SLOTS: u64 = 8;
const MAX_PUBLIC_CIPHER_CELLS: u64 = 1 << 12;
const MAX_COUNT: u64 = 1 << 24;
const MASK63: u64 = (1 << 63) - 1;

/// Which vendored stack a blob will be handed to. Legacy reads
/// pvac_ser v1–v2; extended reads v3–v5 (it also *parses*
/// v1/v2, which is exactly the mis-decode hazard the profile
/// gate exists to block).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PvacProfile {
    Legacy,
    Extended,
}

impl PvacProfile {
    pub fn accepts_cipher_version(self, version: u8) -> bool {
        match self {
            PvacProfile::Legacy => version == 1 || version == 2,
            PvacProfile::Extended => (3..=5).contains(&version),
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            PvacProfile::Legacy => "legacy",
            PvacProfile::Extended => "extended",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PvacSerError {
    BadMagic,
    /// Version byte outside v1–v5.
    BadVersion(u8),
    /// Valid version, wrong profile: the Dec 5 mis-decode shape.
    WrongProfileVersion { version: u8, profile: PvacProfile },
    WrongTag { expected: u8, got: u8 },
    Truncated,
    TrailingBytes,
    NonCanonicalFieldElement,
    InvalidRistrettoPoint,
    CountExceedsData,
    CountTooLarge,
    BitvecTooLarge,
    BitvecWordCountMismatch,
    CipherSlotLimit,
    CipherCellLimit,
    /// Structural rule from cipher/pubkey_structure_error.
    Structure(&'static str),
    CompressedBadHeader,
    CompressedTooLarge,
    CompressedExpansionRatio,
    CompressedSizeMismatch,
}

impl std::fmt::Display for PvacSerError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            PvacSerError::BadMagic => write!(f, "pvac_ser: bad magic"),
            PvacSerError::BadVersion(v) => {
                write!(f, "pvac_ser: bad version {v}")
            }
            PvacSerError::WrongProfileVersion { version, profile } => {
                write!(
                    f,
                    "pvac_ser: cipher version v{version} does not \
                     belong to the {} profile (refusing to hand it \
                     to a stack that would mis-decode it)",
                    profile.name()
                )
            }
            PvacSerError::WrongTag { expected, got } => write!(
                f,
                "pvac_ser: wrong type tag (expected {expected}, got {got})"
            ),
            PvacSerError::Truncated => write!(f, "pvac_ser: truncated"),
            PvacSerError::TrailingBytes => {
                write!(f, "pvac_ser: trailing bytes")
            }
            PvacSerError::NonCanonicalFieldElement => {
                write!(f, "pvac_ser: noncanonical field element")
            }
            PvacSerError::InvalidRistrettoPoint => {
                write!(f, "pvac_ser: invalid Ristretto point encoding")
            }
            PvacSerError::CountExceedsData => {
                write!(f, "pvac_ser: count exceeds remaining data")
            }
            PvacSerError::CountTooLarge => {
                write!(f, "pvac_ser: count exceeds maximum")
            }
            PvacSerError::BitvecTooLarge => {
                write!(f, "pvac_ser: bitvec too large")
            }
            PvacSerError::BitvecWordCountMismatch => {
                write!(f, "pvac_ser: bitvec word count mismatch")
            }
            PvacSerError::CipherSlotLimit => {
                write!(f, "pvac_ser: cipher slot limit")
            }
            PvacSerError::CipherCellLimit => {
                write!(f, "pvac_ser: cipher cell limit")
            }
            PvacSerError::Structure(msg) => write!(f, "pvac_ser: {msg}"),
            PvacSerError::CompressedBadHeader => {
                write!(f, "pvac_compress: bad header")
            }
            PvacSerError::CompressedTooLarge => {
                write!(f, "pvac_compress: size exceeds 32MB limit")
            }
            PvacSerError::CompressedExpansionRatio => {
                write!(f, "pvac_compress: expansion ratio rejected")
            }
            PvacSerError::CompressedSizeMismatch => {
                write!(f, "pvac_compress: size mismatch")
            }
        }
    }
}

impl std::error::Error for PvacSerError {}

type Result<T> = std::result::Result<T, PvacSerError>;

struct Reader<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn new(data: &'a [u8]) -> Self {
        Reader { data, pos: 0 }
    }
    fn remaining(&self) -> usize {
        self.data.len() - self.pos
    }
    fn take(&mut self, n: usize) -> Result<&'a [u8]> {
        if n > self.remaining() {
            return Err(PvacSerError::Truncated);
        }
        let out = &self.data[self.pos..self.pos + n];
        self.pos += n;
        Ok(out)
    }
    fn u8(&mut self) -> Result<u8> {
        Ok(self.take(1)?[0])
    }
    fn u16(&mut self) -> Result<u16> {
        let b = self.take(2)?;
        Ok(u16::from_le_bytes([b[0], b[1]]))
    }
    fn u32(&mut self) -> Result<u32> {
        let b = self.take(4)?;
        Ok(u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
    }
    fn i32(&mut self) -> Result<i32> {
        Ok(self.u32()? as i32)
    }
    fn u64(&mut self) -> Result<u64> {
        let b = self.take(8)?;
        Ok(u64::from_le_bytes(b.try_into().expect("8 bytes")))
    }
    fn f64_bits(&mut self) -> Result<u64> {
        self.u64()
    }
    fn check_count(&self, count: u64, elem_bytes: u64) -> Result<()> {
        if elem_bytes > 0 && count > (self.remaining() as u64) / elem_bytes
        {
            return Err(PvacSerError::CountExceedsData);
        }
        if count > MAX_COUNT {
            return Err(PvacSerError::CountTooLarge);
        }
        Ok(())
    }
    fn header(&mut self, expected_tag: u8) -> Result<u8> {
        if self.take(4)? != MAGIC {
            return Err(PvacSerError::BadMagic);
        }
        let version = self.u8()?;
        if !(1..=5).contains(&version) {
            return Err(PvacSerError::BadVersion(version));
        }
        let tag = self.u8()?;
        if tag != expected_tag {
            return Err(PvacSerError::WrongTag {
                expected: expected_tag,
                got: tag,
            });
        }
        Ok(version)
    }
    /// Field element mod 2^127-1 as (lo, hi), canonical only.
    fn fp(&mut self) -> Result<(u64, u64)> {
        let lo = self.u64()?;
        let hi = self.u64()?;
        if hi & !MASK63 != 0 || (lo == u64::MAX && hi == MASK63) {
            return Err(PvacSerError::NonCanonicalFieldElement);
        }
        Ok((lo, hi))
    }
    fn rist_point(&mut self) -> Result<[u8; 32]> {
        let bytes: [u8; 32] =
            self.take(32)?.try_into().expect("32 bytes");
        if CompressedRistretto(bytes).decompress().is_none() {
            return Err(PvacSerError::InvalidRistrettoPoint);
        }
        Ok(bytes)
    }
    fn raw32(&mut self) -> Result<[u8; 32]> {
        Ok(self.take(32)?.try_into().expect("32 bytes"))
    }
    fn bitvec(&mut self) -> Result<BitVec> {
        let nbits = self.u64()?;
        let nw = self.u64()?;
        if nbits > MAX_BITVEC_BITS {
            return Err(PvacSerError::BitvecTooLarge);
        }
        self.check_count(nw, 8)?;
        if nw != (nbits + 63) / 64 {
            return Err(PvacSerError::BitvecWordCountMismatch);
        }
        let mut words = Vec::with_capacity(nw as usize);
        for _ in 0..nw {
            words.push(self.u64()?);
        }
        Ok(BitVec { nbits, words })
    }
    fn finish(&self) -> Result<()> {
        if self.remaining() != 0 {
            return Err(PvacSerError::TrailingBytes);
        }
        Ok(())
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BitVec {
    pub nbits: u64,
    pub words: Vec<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LayerRule {
    Base { ztag: u64, nonce_lo: u64, nonce_hi: u64 },
    Prod { pa: u32, pb: u32 },
    /// Rule byte other than 0/1: parsed like the C++ reader
    /// (treated as PROD layout) and rejected by structure
    /// validation, never silently accepted.
    Invalid(u8),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CipherLayer {
    pub rule: LayerRule,
    /// Present in v1–v3 layouts, absent in v4+.
    pub r_com: Option<[u8; 32]>,
    /// v3 layout only.
    pub r_pc: Vec<[u8; 32]>,
    /// v2/v3 layouts only.
    pub pc: Vec<[u8; 32]>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CipherEdge {
    pub layer_id: u32,
    pub idx: u16,
    pub ch: u8,
    pub w: Vec<(u64, u64)>,
    pub s: BitVec,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Cipher {
    pub version: u8,
    pub slots: u64,
    pub layers: Vec<CipherLayer>,
    pub c0: Vec<(u64, u64)>,
    pub edges: Vec<CipherEdge>,
}

fn read_layer(
    r: &mut Reader,
    version: u8,
) -> Result<CipherLayer> {
    let rule_byte = r.u8()?;
    let rule = if rule_byte == 0 {
        LayerRule::Base {
            ztag: r.u64()?,
            nonce_lo: r.u64()?,
            nonce_hi: r.u64()?,
        }
    } else {
        let pa = r.u32()?;
        let pb = r.u32()?;
        if rule_byte == 1 {
            LayerRule::Prod { pa, pb }
        } else {
            LayerRule::Invalid(rule_byte)
        }
    };
    let r_com = if version < 4 {
        Some(r.raw32()?)
    } else {
        None
    };
    let mut r_pc = Vec::new();
    if version == 3 {
        let n = r.u64()?;
        r.check_count(n, 32)?;
        for _ in 0..n {
            r_pc.push(r.rist_point()?);
        }
    }
    let mut pc = Vec::new();
    if (2..4).contains(&version) {
        let n = r.u64()?;
        r.check_count(n, 32)?;
        for _ in 0..n {
            pc.push(r.rist_point()?);
        }
    }
    Ok(CipherLayer {
        rule,
        r_com,
        r_pc,
        pc,
    })
}

/// Parse + validate a pvac_ser cipher (any version v1–v5).
/// Structural rules mirror `cipher_structure_error` in the
/// extended tree (the stricter of the two readers).
pub fn parse_cipher(data: &[u8]) -> Result<Cipher> {
    let mut r = Reader::new(data);
    let version = r.header(TAG_CIPHER)?;
    let slots = r.u64()?;
    if slots == 0
        || slots > MAX_CIPHER_SLOTS
        || (version >= 4 && slots > MAX_PUBLIC_CIPHER_SLOTS)
    {
        return Err(PvacSerError::CipherSlotLimit);
    }
    let n_layers = r.u64()?;
    r.check_count(n_layers, 8)?;
    if version >= 4 && n_layers > MAX_PUBLIC_CIPHER_CELLS / slots {
        return Err(PvacSerError::CipherCellLimit);
    }
    let mut layers = Vec::new();
    for _ in 0..n_layers {
        layers.push(read_layer(&mut r, version)?);
    }
    let nc = r.u64()?;
    r.check_count(nc, 16)?;
    if nc != 0 && nc != slots {
        return Err(PvacSerError::Structure("c0/slots size mismatch"));
    }
    let mut c0 = Vec::new();
    for _ in 0..nc {
        c0.push(r.fp()?);
    }
    let n_edges = r.u64()?;
    r.check_count(n_edges, 8)?;
    let mut edges = Vec::new();
    for _ in 0..n_edges {
        let layer_id = r.u32()?;
        let idx = r.u16()?;
        let ch = r.u8()?;
        let nw = r.u64()?;
        r.check_count(nw, 16)?;
        if nw != slots {
            return Err(PvacSerError::Structure(
                "edge weight/slots size mismatch",
            ));
        }
        let mut w = Vec::new();
        for _ in 0..nw {
            w.push(r.fp()?);
        }
        let s = r.bitvec()?;
        edges.push(CipherEdge {
            layer_id,
            idx,
            ch,
            w,
            s,
        });
    }
    r.finish()?;
    let cipher = Cipher {
        version,
        slots,
        layers,
        c0,
        edges,
    };
    validate_cipher_structure(&cipher)?;
    Ok(cipher)
}

fn validate_cipher_structure(cipher: &Cipher) -> Result<()> {
    // slots/c0 already checked during parse (reader order).
    for (layer_id, layer) in cipher.layers.iter().enumerate() {
        match &layer.rule {
            LayerRule::Invalid(_) => {
                return Err(PvacSerError::Structure("invalid layer rule"))
            }
            LayerRule::Prod { pa, pb } => {
                if *pa as usize >= layer_id || *pb as usize >= layer_id {
                    return Err(PvacSerError::Structure(
                        "invalid product parent",
                    ));
                }
                if !layer.pc.is_empty() {
                    return Err(PvacSerError::Structure(
                        "product layer must not contain PC",
                    ));
                }
                if !layer.r_pc.is_empty() {
                    return Err(PvacSerError::Structure(
                        "product layer must not contain R_PC",
                    ));
                }
            }
            LayerRule::Base { .. } => {}
        }
        if !layer.pc.is_empty() && layer.pc.len() as u64 != cipher.slots {
            return Err(PvacSerError::Structure(
                "layer PC/slots size mismatch",
            ));
        }
        if !layer.r_pc.is_empty()
            && layer.r_pc.len() as u64 != cipher.slots
        {
            return Err(PvacSerError::Structure(
                "layer R_PC/slots size mismatch",
            ));
        }
    }
    for edge in &cipher.edges {
        if edge.layer_id as usize >= cipher.layers.len() {
            return Err(PvacSerError::Structure(
                "edge layer out of range",
            ));
        }
        if edge.ch > 1 {
            return Err(PvacSerError::Structure("invalid edge sign"));
        }
        // w.len() == slots already checked during parse.
    }
    Ok(())
}

/// The pre-validation gate: parse a cipher and refuse versions
/// that do not belong to `profile`, so a legacy cipher can
/// never reach the extended stack (silent mis-decode) or vice
/// versa (bad version deep inside C++).
pub fn validate_cipher_for_profile(
    data: &[u8],
    profile: PvacProfile,
) -> Result<Cipher> {
    // Version check first, from the header alone, so the error
    // names the real problem even if the body is also malformed
    // for this profile's layout.
    if data.len() >= 6 && &data[..4] == MAGIC {
        let version = data[4];
        if (1..=5).contains(&version)
            && !profile.accepts_cipher_version(version)
        {
            return Err(PvacSerError::WrongProfileVersion {
                version,
                profile,
            });
        }
    }
    parse_cipher(data)
}

/// Re-serialize a parsed cipher in its original version layout.
/// Byte-identical to the input for anything `parse_cipher`
/// accepted (round-trip pinned against the v1–v5 corpus).
pub fn serialize_cipher(cipher: &Cipher) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(MAGIC);
    out.push(cipher.version);
    out.push(TAG_CIPHER);
    out.extend_from_slice(&cipher.slots.to_le_bytes());
    out.extend_from_slice(&(cipher.layers.len() as u64).to_le_bytes());
    for layer in &cipher.layers {
        match &layer.rule {
            LayerRule::Base {
                ztag,
                nonce_lo,
                nonce_hi,
            } => {
                out.push(0);
                out.extend_from_slice(&ztag.to_le_bytes());
                out.extend_from_slice(&nonce_lo.to_le_bytes());
                out.extend_from_slice(&nonce_hi.to_le_bytes());
            }
            LayerRule::Prod { pa, pb } => {
                out.push(1);
                out.extend_from_slice(&pa.to_le_bytes());
                out.extend_from_slice(&pb.to_le_bytes());
            }
            LayerRule::Invalid(b) => out.push(*b),
        }
        if cipher.version < 4 {
            out.extend_from_slice(
                &layer.r_com.unwrap_or([0u8; 32]),
            );
        }
        if cipher.version == 3 {
            out.extend_from_slice(
                &(layer.r_pc.len() as u64).to_le_bytes(),
            );
            for point in &layer.r_pc {
                out.extend_from_slice(point);
            }
        }
        if (2..4).contains(&cipher.version) {
            out.extend_from_slice(
                &(layer.pc.len() as u64).to_le_bytes(),
            );
            for point in &layer.pc {
                out.extend_from_slice(point);
            }
        }
    }
    out.extend_from_slice(&(cipher.c0.len() as u64).to_le_bytes());
    for (lo, hi) in &cipher.c0 {
        out.extend_from_slice(&lo.to_le_bytes());
        out.extend_from_slice(&hi.to_le_bytes());
    }
    out.extend_from_slice(&(cipher.edges.len() as u64).to_le_bytes());
    for edge in &cipher.edges {
        out.extend_from_slice(&edge.layer_id.to_le_bytes());
        out.extend_from_slice(&edge.idx.to_le_bytes());
        out.push(edge.ch);
        out.extend_from_slice(&(edge.w.len() as u64).to_le_bytes());
        for (lo, hi) in &edge.w {
            out.extend_from_slice(&lo.to_le_bytes());
            out.extend_from_slice(&hi.to_le_bytes());
        }
        out.extend_from_slice(&edge.s.nbits.to_le_bytes());
        out.extend_from_slice(
            &(edge.s.words.len() as u64).to_le_bytes(),
        );
        for word in &edge.s.words {
            out.extend_from_slice(&word.to_le_bytes());
        }
    }
    out
}

// ── pubkey ───────────────────────────────────────────────────────

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PubkeyParams {
    pub b: i32,
    pub m_bits: i32,
    pub n_bits: i32,
    pub h_col_wt: i32,
    pub x_col_wt: i32,
    pub err_wt: i32,
    pub noise_entropy_bits: u64, // f64 bits, preserved verbatim
    pub tuple2_fraction: u64,
    pub depth_slope_bits: u64,
    pub edge_budget: u64,
    pub lpn_n: i32,
    pub lpn_t: i32,
    pub lpn_tau_num: i32,
    pub lpn_tau_den: i32,
    pub recrypt_lo: u64,
    pub recrypt_hi: u64,
    pub recrypt_rounds: i32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pubkey {
    pub version: u8,
    /// True when the input was pvac_compress-packed.
    pub compressed: bool,
    pub params: PubkeyParams,
    pub canon_tag: u64,
    pub h: Vec<BitVec>,
    pub perm: Vec<i32>,
    pub inv: Vec<i32>,
    pub h_digest: [u8; 32],
    pub omega_b: (u64, u64),
    pub powg_b: Vec<(u64, u64)>,
    /// v3+ only.
    pub circuit_prf_key_commit: Option<[u8; 32]>,
    /// v5 only (1 = MiMC x3 v6, 2 = MiMC x5 v7).
    pub circuit_prf_profile: Option<u8>,
}

fn read_params(r: &mut Reader) -> Result<PubkeyParams> {
    Ok(PubkeyParams {
        b: r.i32()?,
        m_bits: r.i32()?,
        n_bits: r.i32()?,
        h_col_wt: r.i32()?,
        x_col_wt: r.i32()?,
        err_wt: r.i32()?,
        noise_entropy_bits: r.f64_bits()?,
        tuple2_fraction: r.f64_bits()?,
        depth_slope_bits: r.f64_bits()?,
        edge_budget: r.u64()?,
        lpn_n: r.i32()?,
        lpn_t: r.i32()?,
        lpn_tau_num: r.i32()?,
        lpn_tau_den: r.i32()?,
        recrypt_lo: r.f64_bits()?,
        recrypt_hi: r.f64_bits()?,
        recrypt_rounds: r.i32()?,
    })
}

/// Parse + validate a pvac_ser pubkey, raw or compress-packed.
/// Structural rules mirror `pubkey_structure_error` /
/// `is_valid_pubkey_shape` (dimensions, UBK permutation pair,
/// H column widths, circuit-PRF profile).
pub fn parse_pubkey(data: &[u8]) -> Result<Pubkey> {
    if data.first() == Some(&COMPRESSED_TAG) {
        let raw = compress_unpack(data)?;
        let mut pk = parse_pubkey_raw(&raw)?;
        pk.compressed = true;
        return Ok(pk);
    }
    parse_pubkey_raw(data)
}

fn parse_pubkey_raw(data: &[u8]) -> Result<Pubkey> {
    let mut r = Reader::new(data);
    let version = r.header(TAG_PUBKEY)?;
    let params = read_params(&mut r)?;
    let canon_tag = r.u64()?;
    if params.b <= 0 || params.m_bits <= 0 || params.n_bits <= 0 {
        return Err(PvacSerError::Structure(
            "invalid public key dimensions",
        ));
    }
    let n_h = r.u64()?;
    if n_h != params.n_bits as u64 {
        return Err(PvacSerError::Structure(
            "public key dimensions differ",
        ));
    }
    r.check_count(n_h, 8)?;
    let mut h = Vec::new();
    for _ in 0..n_h {
        let column = r.bitvec()?;
        if column.nbits != params.m_bits as u64 {
            return Err(PvacSerError::Structure(
                "H bitvec length mismatch",
            ));
        }
        h.push(column);
    }
    let read_perm = |r: &mut Reader| -> Result<Vec<i32>> {
        let n = r.u64()?;
        if n != params.m_bits as u64 {
            return Err(PvacSerError::Structure("UBK size mismatch"));
        }
        r.check_count(n, 4)?;
        let mut out = Vec::new();
        for _ in 0..n {
            out.push(r.i32()?);
        }
        Ok(out)
    };
    let perm = read_perm(&mut r)?;
    let inv = read_perm(&mut r)?;
    let h_digest = r.raw32()?;
    let omega_b = r.fp()?;
    let n_g = r.u64()?;
    if n_g != params.b as u64 {
        return Err(PvacSerError::Structure("powg_B size mismatch"));
    }
    r.check_count(n_g, 16)?;
    let mut powg_b = Vec::new();
    for _ in 0..n_g {
        powg_b.push(r.fp()?);
    }
    let circuit_prf_key_commit = if version >= 3 {
        Some(r.rist_point()?)
    } else {
        None
    };
    let circuit_prf_profile = if version >= 5 {
        Some(r.u8()?)
    } else {
        None
    };
    r.finish()?;
    // UBK permutation pair validity (is_valid_pubkey_shape).
    let m = params.m_bits as usize;
    let mut seen_perm = vec![false; m];
    let mut seen_inv = vec![false; m];
    for i in 0..m {
        let (p, q) = (perm[i], inv[i]);
        if p < 0 || q < 0 || p as usize >= m || q as usize >= m {
            return Err(PvacSerError::Structure(
                "invalid UBK permutation",
            ));
        }
        if seen_perm[p as usize] || seen_inv[q as usize] {
            return Err(PvacSerError::Structure(
                "invalid UBK permutation",
            ));
        }
        seen_perm[p as usize] = true;
        seen_inv[q as usize] = true;
    }
    for i in 0..m {
        if inv[perm[i] as usize] != i as i32 {
            return Err(PvacSerError::Structure(
                "invalid UBK permutation",
            ));
        }
    }
    if let Some(profile) = circuit_prf_profile {
        if profile != 1 && profile != 2 {
            return Err(PvacSerError::Structure(
                "invalid circuit PRF profile",
            ));
        }
    }
    Ok(Pubkey {
        version,
        compressed: false,
        params,
        canon_tag,
        h,
        perm,
        inv,
        h_digest,
        omega_b,
        powg_b,
        circuit_prf_key_commit,
        circuit_prf_profile,
    })
}

/// Re-serialize a parsed pubkey in raw (unpacked) form,
/// byte-identical to the raw input / unpacked bytes.
pub fn serialize_pubkey_raw(pk: &Pubkey) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(MAGIC);
    out.push(pk.version);
    out.push(TAG_PUBKEY);
    let p = &pk.params;
    for v in [p.b, p.m_bits, p.n_bits, p.h_col_wt, p.x_col_wt, p.err_wt] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    for v in [
        p.noise_entropy_bits,
        p.tuple2_fraction,
        p.depth_slope_bits,
    ] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    out.extend_from_slice(&p.edge_budget.to_le_bytes());
    for v in [p.lpn_n, p.lpn_t, p.lpn_tau_num, p.lpn_tau_den] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    for v in [p.recrypt_lo, p.recrypt_hi] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    out.extend_from_slice(&p.recrypt_rounds.to_le_bytes());
    out.extend_from_slice(&pk.canon_tag.to_le_bytes());
    out.extend_from_slice(&(pk.h.len() as u64).to_le_bytes());
    for column in &pk.h {
        out.extend_from_slice(&column.nbits.to_le_bytes());
        out.extend_from_slice(&(column.words.len() as u64).to_le_bytes());
        for word in &column.words {
            out.extend_from_slice(&word.to_le_bytes());
        }
    }
    out.extend_from_slice(&(pk.perm.len() as u64).to_le_bytes());
    for v in &pk.perm {
        out.extend_from_slice(&v.to_le_bytes());
    }
    out.extend_from_slice(&(pk.inv.len() as u64).to_le_bytes());
    for v in &pk.inv {
        out.extend_from_slice(&v.to_le_bytes());
    }
    out.extend_from_slice(&pk.h_digest);
    out.extend_from_slice(&pk.omega_b.0.to_le_bytes());
    out.extend_from_slice(&pk.omega_b.1.to_le_bytes());
    out.extend_from_slice(&(pk.powg_b.len() as u64).to_le_bytes());
    for (lo, hi) in &pk.powg_b {
        out.extend_from_slice(&lo.to_le_bytes());
        out.extend_from_slice(&hi.to_le_bytes());
    }
    if pk.version >= 3 {
        out.extend_from_slice(
            &pk.circuit_prf_key_commit.unwrap_or([0u8; 32]),
        );
    }
    if pk.version >= 5 {
        out.push(pk.circuit_prf_profile.unwrap_or(1));
    }
    out
}

// ── pvac_compress unpack (range decoder port) ────────────────────
//
// Faithful port of the decoder in pvac/core/pvac_compress.hpp
// (adaptive order-1 model + binary range coder). Arithmetic is
// wrapping u32 exactly as in C++.

struct AdaptiveState {
    prev: usize,
    ctx: Vec<u32>,
}

impl AdaptiveState {
    fn new(n_states: usize) -> Self {
        let mut ctx = vec![0u32; n_states];
        for (i, slot) in ctx.iter_mut().enumerate() {
            let w = (i & 1) * 2
                + (i & 2)
                + ((i >> 2) & 1)
                + ((i >> 3) & 1)
                + ((i >> 4) & 1)
                + ((i >> 5) & 1)
                + ((i >> 6) & 1)
                + ((i >> 7) & 1)
                + 3;
            *slot = ((w as u32) << 28) | 6;
        }
        AdaptiveState { prev: 0, ctx }
    }
    fn predict(&mut self, s: usize) -> u32 {
        self.prev = s;
        self.ctx[s] >> 16
    }
    fn update(&mut self, bit: u32, limit: u32) {
        let cnt = self.ctx[self.prev] & 255;
        let p = self.ctx[self.prev] >> 14;
        if cnt < limit {
            self.ctx[self.prev] += 1;
            let rate = 32768 / (cnt + cnt + 3);
            self.ctx[self.prev] = self.ctx[self.prev].wrapping_add(
                (((bit << 18).wrapping_sub(p)).wrapping_mul(rate))
                    & 0xffffff00,
            );
        }
    }
}

struct Predictor {
    prev: usize,
    matrix: AdaptiveState,
    order: [usize; 256],
}

impl Predictor {
    fn new() -> Self {
        Predictor {
            prev: 0,
            matrix: AdaptiveState::new(0x10000),
            order: [0x66; 256],
        }
    }
    fn predict(&mut self) -> u32 {
        self.matrix.predict((self.prev << 8) | self.order[self.prev])
    }
    fn update(&mut self, bit: u32) {
        self.matrix.update(bit, 90);
        let s = &mut self.order[self.prev];
        *s = (*s + *s + bit as usize) & 255;
        self.prev = self.prev + self.prev + bit as usize;
        if self.prev >= 256 {
            self.prev = 0;
        }
    }
}

struct RangeDecoder<'a> {
    pred: Predictor,
    src: &'a [u8],
    pos: usize,
    lo: u32,
    hi: u32,
    code: u32,
}

impl<'a> RangeDecoder<'a> {
    fn new(src: &'a [u8]) -> Self {
        let mut dec = RangeDecoder {
            pred: Predictor::new(),
            src,
            pos: 0,
            lo: 0,
            hi: 0xffffffff,
            code: 0,
        };
        for _ in 0..4 {
            dec.code = (dec.code << 8) + dec.next_byte() as u32;
        }
        dec
    }
    fn next_byte(&mut self) -> u8 {
        let b = self.src.get(self.pos).copied().unwrap_or(0);
        self.pos += 1;
        b
    }
    fn decode_bit(&mut self) -> u32 {
        let p = self.pred.predict();
        let mid = self.lo
            + ((self.hi - self.lo) >> 16) * p
            + (((self.hi - self.lo) & 0xffff) * p >> 16);
        let bit = if self.code <= mid {
            self.hi = mid;
            1
        } else {
            self.lo = mid + 1;
            0
        };
        self.pred.update(bit);
        while (self.lo ^ self.hi) & 0xff000000 == 0 {
            self.lo <<= 8;
            self.hi = (self.hi << 8) + 255;
            self.code = (self.code << 8) + self.next_byte() as u32;
        }
        bit
    }
    fn decode_byte_or_eof(&mut self) -> Option<u8> {
        if self.decode_bit() == 0 {
            return None;
        }
        let mut b = 1usize;
        while b < 256 {
            b += b + self.decode_bit() as usize;
        }
        Some((b - 256) as u8)
    }
}

/// Unpack a pvac_compress blob (`0xEC || orig_len_be32 ||
/// range-coded payload`), with the C++ size/ratio guards.
pub fn compress_unpack(data: &[u8]) -> Result<Vec<u8>> {
    if data.len() < 5 || data[0] != COMPRESSED_TAG {
        return Err(PvacSerError::CompressedBadHeader);
    }
    let orig_sz = u32::from_be_bytes([data[1], data[2], data[3], data[4]])
        as usize;
    if orig_sz > 32 * 1024 * 1024 {
        return Err(PvacSerError::CompressedTooLarge);
    }
    let payload_len = data.len() - 5;
    if orig_sz > 0
        && (payload_len == 0 || payload_len < (orig_sz + 63) / 64)
    {
        return Err(PvacSerError::CompressedExpansionRatio);
    }
    let mut dec = RangeDecoder::new(&data[5..]);
    let mut out = Vec::with_capacity(orig_sz);
    while let Some(b) = dec.decode_byte_or_eof() {
        if out.len() >= orig_sz {
            return Err(PvacSerError::CompressedSizeMismatch);
        }
        out.push(b);
    }
    if out.len() != orig_sz {
        return Err(PvacSerError::CompressedSizeMismatch);
    }
    Ok(out)
}
