// SPDX-License-Identifier: MIT
//! qvm1: an exact integer machine for tier-3 traces (CIF QVM v1).
//!
//! Implements the sealed specification in `../spec/QVM-SPEC.md` (sections 1 to 8 normative).
//! Keccak-256 is local to this file; no dependencies; no unsafe; no floating point.
//!
//! Each function is commented with the specification section it implements.

pub type Word = [u8; 32];
pub type Hash = [u8; 32];

pub const MAX_STATE_BYTES: usize = 3237;
pub const STATUS_INIT: u8 = 0x00;
pub const STATUS_RUNNING: u8 = 0x01;
pub const STATUS_HALTED: u8 = 0x02;
pub const STATUS_FAULT: u8 = 0x03;

const ADDRESS_LIMIT: u32 = 1 << 24; // section 3: 2^24 words
const REGION_LIMIT: u32 = 1 << 23; // section 3: model image < 2^23
const RATE: usize = 136; // Ethereum Keccak-256: 136-byte rate

// ---------------------------------------------------------------------------
// Section 1: keccak256 (Ethereum's Keccak, pad byte 0x01), leaf, node.
// ---------------------------------------------------------------------------

const KECCAK_RC: [u64; 24] = [
    0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000,
    0x000000000000808b, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
    0x000000000000008a, 0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
    0x000000008000808b, 0x800000000000008b, 0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
    0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
];

const KECCAK_ROT: [[u32; 5]; 5] = [
    [0, 36, 3, 41, 18],
    [1, 44, 10, 45, 2],
    [62, 6, 43, 15, 61],
    [28, 55, 25, 21, 56],
    [27, 20, 39, 8, 14],
];

fn rot_left_u64(x: u64, n: u32) -> u64 {
    x.rotate_left(n)
}

fn keccak_f(state: &mut [u64; 25]) {
    for round in 0..24 {
        // theta
        let mut c = [0u64; 5];
        for x in 0..5 {
            for y in 0..5 {
                c[x] ^= state[x + 5 * y];
            }
        }
        let mut d = [0u64; 5];
        for x in 0..5 {
            d[x] = c[(x + 4) % 5] ^ rot_left_u64(c[(x + 1) % 5], 1);
        }
        for x in 0..5 {
            for y in 0..5 {
                state[x + 5 * y] ^= d[x];
            }
        }
        // rho
        let mut b = [0u64; 25];
        for x in 0..5 {
            for y in 0..5 {
                b[x + 5 * y] = state[x + 5 * y].rotate_left(KECCAK_ROT[x][y]);
            }
        }
        // pi
        let mut p = [0u64; 25];
        for x in 0..5 {
            for y in 0..5 {
                p[y + 5 * ((2 * x + 3 * y) % 5)] = b[x + 5 * y];
            }
        }
        // chi
        for x in 0..5 {
            for y in 0..5 {
                state[x + 5 * y] = p[x + 5 * y]
                    ^ ((!p[((x + 1) % 5) + 5 * y]) & p[((x + 2) % 5) + 5 * y]);
            }
        }
        // iota
        state[0] ^= KECCAK_RC[round];
    }
}

/// Section 1 and 3: keccak256 with Ethereum padding (first pad byte 0x01, last 0x80), rate 136.
pub fn keccak256(data: &[u8]) -> Hash {
    let mut data = data.to_vec();
    // pad10*1 in bytes: 0x01, zeros, 0x80. When the message ends one byte short of the rate the two pad bits share
    // the last byte, which is then 0x81; appending them separately would spill a whole extra block.
    if data.len() % RATE == RATE - 1 {
        data.push(0x81);
    } else {
        data.push(0x01);
        while data.len() % RATE != (RATE - 1) {
            data.push(0x00);
        }
        data.push(0x80);
    }

    let mut state = [0u64; 25];
    for block in data.chunks(RATE) {
        for i in 0..17 {
            let start = i * 8;
            if start + 8 <= block.len() {
                let lane = u64::from_le_bytes([
                    block[start],
                    block[start + 1],
                    block[start + 2],
                    block[start + 3],
                    block[start + 4],
                    block[start + 5],
                    block[start + 6],
                    block[start + 7],
                ]);
                state[i] ^= lane;
            }
        }
        keccak_f(&mut state);
    }
    let mut out = [0u8; 32];
    for i in 0..4 {
        out[i * 8..(i + 1) * 8].copy_from_slice(&state[i].to_le_bytes());
    }
    out
}

/// Section 3: leaf(w) = keccak256(0x00 || w).
pub fn leaf(w: &Word) -> Hash {
    let mut data = Vec::with_capacity(33);
    data.push(0x00);
    data.extend_from_slice(w);
    keccak256(&data)
}

/// Section 3: node(l, r) = keccak256(0x01 || l || r).
pub fn node(l: &Hash, r: &Hash) -> Hash {
    let mut data = Vec::with_capacity(65);
    data.push(0x01);
    data.extend_from_slice(l);
    data.extend_from_slice(r);
    keccak256(&data)
}

/// Section 3: Z[0] = leaf(0^32), Z[h+1] = node(Z[h], Z[h]); [Z[0], ..., Z[24]].
pub fn zero_hashes() -> [Hash; 25] {
    let mut z = [0u8; 32];
    let mut out = [z; 25];
    out[0] = leaf(&[0u8; 32]);
    for h in 1..25 {
        out[h] = node(&out[h - 1], &out[h - 1]);
    }
    out
}

/// Section 3: rootOf(A, w, s); the 24 sibling hashes, bit 0 = least significant address bit.
pub fn root_of(addr: u32, w: &Word, path: &[Hash; 24]) -> Hash {
    let mut h = leaf(w);
    for i in 0..24 {
        let bit = (addr >> i) & 1;
        if bit == 0 {
            h = node(&h, &path[i]);
        } else {
            h = node(&path[i], &h);
        }
    }
    h
}

/// Section 1: wrap32(x) = ((x + 2^31) mod 2^32) - 2^31.
fn wrap32(x: i128) -> i32 {
    let m = (x + (1i128 << 31)) % (1i128 << 32);
    let mod_val = if m < 0 { m + (1i128 << 32) } else { m };
    (mod_val - (1i128 << 31)) as i32
}

// ---------------------------------------------------------------------------
// Section 4.3: SRDHM, RDBPOT, MBQM.
// ---------------------------------------------------------------------------

/// Section 4.3: SRDHM(x, y).
pub fn srdhm(x: i32, y: i32) -> i32 {
    if x == -2147483648 && y == -2147483648 {
        return 2147483647;
    }
    let p = (x as i64) * (y as i64);
    let n = if p >= 0 { 1i64 << 30 } else { 1 - (1i64 << 30) };
    let r = (p + n) / (1i64 << 31); // tdiv: Rust truncates toward zero
    r as i32
}

/// Section 4.3: RDBPOT(x, e), 0 <= e <= 31.
pub fn rdbpot(x: i32, e: u32) -> i32 {
    let qe = 1i64 << e;
    let m = qe - 1;
    let mut r = (x as i64) % qe;
    if r < 0 {
        r += qe;
    }
    let t = m / 2 + if x < 0 { 1 } else { 0 }; // floordiv(m, 2) + (x < 0 ? 1 : 0)
    let asr = (x as i64).div_euclid(qe); // floordiv(x, 2^e)
    let res = asr + if r > t { 1 } else { 0 };
    res as i32
}

/// Section 4.3: MBQM(x, M, sh), -31 <= sh <= 30.
pub fn mbqm(x: i32, m: i32, sh: i32) -> i32 {
    let l = sh.max(0) as u32;
    let r = (-(sh as i64)).max(0) as u32;
    let wrapped = wrap32((x as i128) << l);
    let sr = srdhm(wrapped, m);
    rdbpot(sr, r)
}

/// Section 4.4: DOT's sum over k in [0, 32), exact.
pub fn dot_sum(a: &Word, b: &Word, xoff: i32, woff: i32) -> i64 {
    let mut s: i64 = 0;
    for k in 0..32 {
        let av = (a[k] as i8) as i64 + xoff as i64;
        let bv = (b[k] as i8) as i64 + woff as i64;
        s += av * bv;
    }
    s
}

/// Section 4.4: lane_add = wrap32(c_lane + S).
pub fn lane_add(c_lane: i32, s: i64) -> i32 {
    wrap32((c_lane as i64) as i128 + (s as i128))
}

// ---------------------------------------------------------------------------
// Section 4.1/4.2/4.4: decode and execute.
// ---------------------------------------------------------------------------

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Op {
    Halt { l: u8 },
    Copy,
    Dot { lane: u8, xoff: i16, woff: i16 },
    Requant { blk: u8, m: i32, sh: i8, zp: i16, lo: i8, hi: i8 },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Instr {
    pub a: u32,
    pub b: u32,
    pub c: u32,
    pub op: Op,
}

/// Section 4.1 and 4.2: decode; returns None exactly when section 4.2's decode fails.
pub fn decode(word: &Word) -> Option<Instr> {
    let op = word[0];
    let a = u32::from_be_bytes([word[1], word[2], word[3], word[4]]);
    let b = u32::from_be_bytes([word[5], word[6], word[7], word[8]]);
    let c = u32::from_be_bytes([word[9], word[10], word[11], word[12]]);
    let imm = &word[13..32];

    let addr_ok = |v: u32| v < ADDRESS_LIMIT;

    match op {
        0x01 => {
            // HALT: uses a. b and c must be exactly zero.
            if !addr_ok(a) || b != 0 || c != 0 {
                return None;
            }
            let l = imm[0];
            if !(1..=32).contains(&l) {
                return None;
            }
            if imm[1..19].iter().any(|&x| x != 0) {
                return None;
            }
            Some(Instr { a, b, c, op: Op::Halt { l } })
        }
        0x02 => {
            // COPY: uses a, c. b must be exactly zero.
            if !addr_ok(a) || !addr_ok(c) || b != 0 {
                return None;
            }
            if imm.iter().any(|&x| x != 0) {
                return None;
            }
            Some(Instr { a, b, c, op: Op::Copy })
        }
        0x03 => {
            // DOT: uses a, b, c.
            if !addr_ok(a) || !addr_ok(b) || !addr_ok(c) {
                return None;
            }
            let lane = imm[0];
            if lane > 7 {
                return None;
            }
            let xoff = i16::from_be_bytes([imm[1], imm[2]]);
            let woff = i16::from_be_bytes([imm[3], imm[4]]);
            if imm[5..19].iter().any(|&x| x != 0) {
                return None;
            }
            Some(Instr { a, b, c, op: Op::Dot { lane, xoff, woff } })
        }
        0x04 => {
            // REQUANT: uses a, c. b must be exactly zero.
            if !addr_ok(a) || !addr_ok(c) || b != 0 {
                return None;
            }
            let blk = imm[0];
            if blk > 3 {
                return None;
            }
            let m = i32::from_be_bytes([imm[1], imm[2], imm[3], imm[4]]);
            let sh = imm[5] as i8;
            if sh < -31 || sh > 30 {
                return None;
            }
            let zp = i16::from_be_bytes([imm[6], imm[7]]);
            let lo = imm[8] as i8;
            let hi = imm[9] as i8;
            if lo > hi {
                return None;
            }
            if imm[10..19].iter().any(|&x| x != 0) {
                return None;
            }
            Some(Instr { a, b, c, op: Op::Requant { blk, m, sh, zp, lo, hi } })
        }
        _ => None,
    }
}

/// Section 4.4: C' of the instruction (HALT returns *c; the spec defines no write for HALT).
pub fn execute(ins: &Instr, a: &Word, b: &Word, c: &Word) -> Word {
    let mut out = *c;
    match ins.op {
        Op::Halt { .. } => return *c,
        Op::Copy => out = *a,
        Op::Dot { lane, xoff, woff } => {
            let s = dot_sum(a, b, xoff as i32, woff as i32);
            let base = 4 * (lane as usize);
            let old = i32::from_be_bytes([c[base], c[base + 1], c[base + 2], c[base + 3]]);
            let new = lane_add(old, s);
            out[base..base + 4].copy_from_slice(&new.to_be_bytes());
        }
        Op::Requant { blk, m, sh, zp, lo, hi } => {
            for j in 0..8usize {
                let base = 4 * j;
                let old = i32::from_be_bytes([a[base], a[base + 1], a[base + 2], a[base + 3]]);
                let q = mbqm(old, m, sh as i32) as i64 + (zp as i64);
                let q = q.clamp(lo as i64, hi as i64);
                out[8 * (blk as usize) + j] = (q as i8) as u8;
            }
        }
    }
    out
}

// ---------------------------------------------------------------------------
// Section 3: sparse-memory helpers.
// ---------------------------------------------------------------------------

/// The Merkle-side sparse store: only non-zero words. `base..base+2^height` with height 0..=24.
fn subtree_hash(
    zs: &[Hash; 25],
    store: &std::collections::BTreeMap<u32, Word>,
    base: u32,
    height: u32,
) -> Hash {
    if height == 0 {
        return match store.get(&base) {
            Some(w) => leaf(w),
            None => zs[0],
        };
    }
    let size = 1u32 << height;
    if store.range(base..base + size).next().is_none() {
        return zs[height as usize];
    }
    let half = 1u32 << (height - 1);
    let left = subtree_hash(zs, store, base, height - 1);
    let right = subtree_hash(zs, store, base + half, height - 1);
    node(&left, &right)
}

/// Section 3: path for address A (s[0] first, 24 sibling hashes).
fn path_of(
    zs: &[Hash; 25],
    store: &std::collections::BTreeMap<u32, Word>,
    addr: u32,
) -> [Hash; 24] {
    let mut path = [[0u8; 32]; 24];
    for i in 0..24 {
        let size = 1u32 << i;
        let base = addr & !(size - 1);
        let sibling = base ^ size;
        path[i] = subtree_hash(zs, store, sibling, i as u32);
    }
    path
}

fn word_at(store: &std::collections::BTreeMap<u32, Word>, addr: u32) -> Word {
    *store.get(&addr).unwrap_or(&[0u8; 32])
}

// ---------------------------------------------------------------------------
// Sections 5 to 7: states.
// ---------------------------------------------------------------------------

/// Section 7: spec_id() = keccak256("cif18/spec/qvm/v1").
pub fn spec_id() -> Hash {
    keccak256(b"cif18/spec/qvm/v1")
}

/// Section 7: the initial state (37 bytes). requestId and paramsDigest are not used.
pub fn initial_state(
    request_id: &Hash,
    query_commitment: &Hash,
    params_digest: &Hash,
    model_root: &Hash,
) -> Vec<u8> {
    let _ = (request_id, params_digest);
    let root = node(model_root, query_commitment);
    let mut out = Vec::with_capacity(37);
    out.push(STATUS_INIT);
    out.extend_from_slice(&0u32.to_be_bytes());
    out.extend_from_slice(&root);
    out
}

/// Section 3 + 4.2: the address window check used by decode and the state checks.
fn slot_word(x: &[u8], start: usize) -> Word {
    let mut word = [0u8; 32];
    word.copy_from_slice(&x[start..start + 32]);
    word
}

/// Section 3: parse a 800-byte slot at `start`; returns (word, path).
fn slot_parts(x: &[u8], start: usize) -> (Word, [Hash; 24]) {
    let word = slot_word(x, start);
    let mut path = [[0u8; 32]; 24];
    for i in 0..24 {
        path[i].copy_from_slice(&x[start + 32 + i * 32..start + 32 + (i + 1) * 32]);
    }
    (word, path)
}

/// Section 5: well_formed (never panics).
pub fn well_formed(x: &[u8]) -> bool {
    if x.len() < 37 {
        return false;
    }
    let status = x[0];
    if status != STATUS_INIT && status != STATUS_RUNNING && status != STATUS_HALTED && status != STATUS_FAULT {
        return false;
    }
    let pc = u32::from_be_bytes([x[1], x[2], x[3], x[4]]);
    if pc >= ADDRESS_LIMIT {
        return false;
    }
    let mut root = [0u8; 32];
    root.copy_from_slice(&x[5..37]);
    match status {
        STATUS_INIT => x.len() == 37 && pc == 0,
        STATUS_FAULT => {
            if x.len() != 837 {
                return false;
            }
            let (word, path) = slot_parts(x, 37);
            let root_check = root_of(pc, &word, &path);
            if root_check != root {
                return false;
            }
            decode(&word).is_none()
        }
        STATUS_RUNNING | STATUS_HALTED => {
            if x.len() != MAX_STATE_BYTES {
                return false;
            }
            let (word_pc, path_pc) = slot_parts(x, 37);
            if root_of(pc, &word_pc, &path_pc) != root {
                return false;
            }
            let ins = match decode(&word_pc) {
                Some(i) => i,
                None => return false,
            };
            if status == STATUS_RUNNING && matches!(ins.op, Op::Halt { .. }) {
                return false;
            }
            if status == STATUS_HALTED && !matches!(ins.op, Op::Halt { .. }) {
                return false;
            }
            let (word_a, path_a) = slot_parts(x, 837);
            if root_of(ins.a, &word_a, &path_a) != root {
                return false;
            }
            let (word_b, path_b) = slot_parts(x, 1637);
            if root_of(ins.b, &word_b, &path_b) != root {
                return false;
            }
            let (word_c, path_c) = slot_parts(x, 2437);
            if root_of(ins.c, &word_c, &path_c) != root {
                return false;
            }
            true
        }
        _ => false,
    }
}

/// Section 3: write(A, w', s) — root of the memory after replacing word at A: rootOf(A, w', s).
fn transition_pc_root(x: &[u8]) -> (u32, Hash) {
    let pc = u32::from_be_bytes([x[1], x[2], x[3], x[4]]);
    if x[0] == STATUS_INIT {
        // T(INIT) = classify(0, R): pc 0, root unchanged.
        let mut root = [0u8; 32];
        root.copy_from_slice(&x[5..37]);
        return (0, root);
    }
    // RUNNING: compute C' and the successor root.
    let (word_pc, _path_pc) = slot_parts(x, 37);
    let ins = decode(&word_pc).unwrap(); // well-formed guarantees this decodes
    let a_word = slot_parts(x, 837).0;
    let b_word = slot_parts(x, 1637).0;
    let c_word = slot_parts(x, 2437).0;
    let c_prime = execute(&ins, &a_word, &b_word, &c_word);
    let (_w, path_c) = slot_parts(x, 2437);
    let root = root_of(ins.c, &c_prime, &path_c);
    let pc_new = (pc + 1) & 0x00FF_FFFF;
    (pc_new, root)
}

/// Section 7: verifyStep (never panics).
pub fn verify_step(index: u64, x: &[u8], y: &[u8]) -> bool {
    let _ = index;
    if !well_formed(x) || !well_formed(y) {
        return false;
    }
    if x[0] == STATUS_HALTED || x[0] == STATUS_FAULT {
        return y == x;
    }
    let (pc_next, root_next) = transition_pc_root(x);
    if y[0] == STATUS_INIT {
        return false;
    }
    let y_pc = u32::from_be_bytes([y[1], y[2], y[3], y[4]]);
    let mut y_root = [0u8; 32];
    y_root.copy_from_slice(&y[5..37]);
    y_pc == pc_next && y_root == root_next
}

/// Section 7: outputCommitmentOf. D_OUTPUT is the documented assumption; see report.
fn halted_commitment(request_id: &Hash, a_word: &Word, l: u8) -> Hash {
    let out = &a_word[0..l as usize];
    let h = keccak256(out);
    let mut msg = Vec::with_capacity(96);
    msg.extend_from_slice(&D_OUTPUT());
    msg.extend_from_slice(request_id);
    msg.extend_from_slice(&h);
    keccak256(&msg)
}

fn D_OUTPUT() -> Hash {
    // Adopted reading of the unspecified constant D_OUTPUT (see WORKER-REPORT-B.md):
    // the reference output-commitment domain separator, the same string the lead's
    // keccak known-answer test hashes.
    keccak256(b"cif15/output")
}

/// Section 7: outputCommitmentOf (never panics, no revert).
pub fn output_commitment_of(request_id: &Hash, f: &[u8]) -> Hash {
    if !well_formed(f) {
        return [0u8; 32];
    }
    if f[0] != STATUS_HALTED {
        return [0u8; 32];
    }
    let word_pc = slot_word(f, 37);
    let ins = match decode(&word_pc) {
        Some(i) => i,
        None => return [0u8; 32],
    };
    let l = match ins.op {
        Op::Halt { l } => l,
        _ => return [0u8; 32],
    };
    let (a_word, _path) = slot_parts(f, 837);
    halted_commitment(request_id, &a_word, l)
}

// ---------------------------------------------------------------------------
// Section 3 regions and section 5/6: Machine.
// ---------------------------------------------------------------------------

/// Section 3: model region root — height-23 root of the model image (addresses < 2^23).
pub fn model_root(model: &[(u32, Word)]) -> Hash {
    let zs = zero_hashes();
    let mut store = std::collections::BTreeMap::new();
    let mut seen: Vec<u32> = Vec::new();
    for &(addr, w) in model {
        assert!(addr < REGION_LIMIT, "model address out of range: {}", addr);
        assert!(!seen.contains(&addr), "duplicate model address: {}", addr);
        seen.push(addr);
        if w != [0u8; 32] {
            store.insert(addr, w);
        }
    }
    subtree_hash(&zs, &store, 0, 23)
}

/// Section 3: queryCommitment — height-23 root of the request region (input words from 2^23).
pub fn query_commitment(input: &[Word]) -> Hash {
    assert!(input.len() <= REGION_LIMIT as usize, "input has more than 2^23 words");
    let zs = zero_hashes();
    let mut store = std::collections::BTreeMap::new();
    for (i, w) in input.iter().enumerate() {
        if *w != [0u8; 32] {
            store.insert(REGION_LIMIT + i as u32, *w);
        }
    }
    subtree_hash(&zs, &store, REGION_LIMIT, 23)
}

/// Section 5/6: the Merkle machine. Keeps a sparse store; rebuilds states on demand.
pub struct Machine {
    status: u8,
    pc: u32,
    store: std::collections::BTreeMap<u32, Word>,
    zs: [Hash; 25],
}

impl Machine {
    /// Builds the initial state x_0 (INIT, root = node(modelRoot, queryCommitment)).
    pub fn new(model: &[(u32, Word)], input: &[Word]) -> Machine {
        let zs = zero_hashes();
        let mut store = std::collections::BTreeMap::new();
        let mut seen: Vec<u32> = Vec::new();
        for &(addr, w) in model {
            assert!(addr < REGION_LIMIT, "model address out of range: {}", addr);
            assert!(!seen.contains(&addr), "duplicate model address: {}", addr);
            seen.push(addr);
            if w != [0u8; 32] {
                store.insert(addr, w);
            }
        }
        assert!(input.len() <= REGION_LIMIT as usize, "input has more than 2^23 words");
        for (i, w) in input.iter().enumerate() {
            if *w != [0u8; 32] {
                store.insert(REGION_LIMIT + i as u32, *w);
            }
        }
        Machine { status: STATUS_INIT, pc: 0, store, zs }
    }

    fn root(&self) -> Hash {
        subtree_hash(&self.zs, &self.store, 0, 24)
    }

    fn status_at(&self, addr: u32) -> u8 {
        match decode(&word_at(&self.store, addr)) {
            None => STATUS_FAULT,
            Some(ins) => match ins.op {
                Op::Halt { .. } => STATUS_HALTED,
                _ => STATUS_RUNNING,
            },
        }
    }

    /// Section 5.1/5.2: the current state's exact bytes.
    pub fn state(&self) -> Vec<u8> {
        let root = self.root();
        let mut out = Vec::with_capacity(MAX_STATE_BYTES);
        out.push(self.status);
        out.extend_from_slice(&self.pc.to_be_bytes());
        out.extend_from_slice(&root);
        if self.status == STATUS_INIT {
            return out;
        }
        if self.status == STATUS_FAULT {
            let word = word_at(&self.store, self.pc);
            let path = path_of(&self.zs, &self.store, self.pc);
            out.extend_from_slice(&word);
            for h in &path {
                out.extend_from_slice(h);
            }
            return out;
        }
        // RUNNING or HALTED: slots in pc, a, b, c order.
        let ins = decode(&word_at(&self.store, self.pc)).unwrap();
        for addr in [self.pc, ins.a, ins.b, ins.c] {
            let word = word_at(&self.store, addr);
            let path = path_of(&self.zs, &self.store, addr);
            out.extend_from_slice(&word);
            for h in &path {
                out.extend_from_slice(h);
            }
        }
        out
    }

    /// Section 6: replace the current state x by T(x).
    pub fn step(&mut self) {
        if self.status == STATUS_HALTED || self.status == STATUS_FAULT {
            return;
        }
        if self.status == STATUS_INIT {
            // T(INIT) = classify(0, R): the status at pc 0, pc unchanged.
            self.status = self.status_at(0);
            return;
        }
        // RUNNING
        let ins = decode(&word_at(&self.store, self.pc)).unwrap();
        let a_word = word_at(&self.store, ins.a);
        let b_word = word_at(&self.store, ins.b);
        let c_word = word_at(&self.store, ins.c);
        let c_prime = execute(&ins, &a_word, &b_word, &c_word);
        if c_prime == [0u8; 32] {
            self.store.remove(&ins.c);
        } else {
            self.store.insert(ins.c, c_prime);
        }
        let pc_new = (self.pc + 1) & 0x00FF_FFFF;
        self.status = self.status_at(pc_new);
        self.pc = pc_new;
    }
}

/// Section 6: the flat run path — same machine semantics, no Merkle paths or roots per step.
#[derive(Debug)]
pub struct RunResult {
    pub steps: u64,
    pub status: u8,
    pub output: Vec<u8>,
    pub output_commitment: Hash,
    pub model_root: Hash,
    pub query_commitment: Hash,
}

/// Section 6: run until HALTED or FAULT; None if neither occurs within max_steps transitions.
pub fn run(model: &[(u32, Word)], input: &[Word], request_id: &Hash, max_steps: u64) -> Option<RunResult> {
    let mr = model_root(model);
    let qc = query_commitment(input);

    let mut store = std::collections::BTreeMap::new();
    let mut seen: Vec<u32> = Vec::new();
    for &(addr, w) in model {
        assert!(addr < REGION_LIMIT, "model address out of range: {}", addr);
        assert!(!seen.contains(&addr), "duplicate model address: {}", addr);
        seen.push(addr);
        if w != [0u8; 32] {
            store.insert(addr, w);
        }
    }
    for (i, w) in input.iter().enumerate() {
        if *w != [0u8; 32] {
            store.insert(REGION_LIMIT + i as u32, *w);
        }
    }

    let mut status = STATUS_INIT;
    let mut pc = 0u32;
    let mut steps: u64 = 0;
    loop {
        if status == STATUS_HALTED || status == STATUS_FAULT {
            break;
        }
        if steps >= max_steps {
            return None;
        }
        steps += 1;
        if status == STATUS_INIT {
            status = status_at_flat(&store, 0);
            pc = 0;
        } else {
            // RUNNING
            let ins = decode(&word_at(&store, pc)).unwrap();
            let a_word = word_at(&store, ins.a);
            let b_word = word_at(&store, ins.b);
            let c_word = word_at(&store, ins.c);
            let c_prime = execute(&ins, &a_word, &b_word, &c_word);
            if c_prime == [0u8; 32] {
                store.remove(&ins.c);
            } else {
                store.insert(ins.c, c_prime);
            }
            let pc_new = (pc + 1) & 0x00FF_FFFF;
            status = status_at_flat(&store, pc_new);
            pc = pc_new;
        }
    }

    let mut output = Vec::new();
    let mut output_commitment = [0u8; 32];
    if status == STATUS_HALTED {
        let ins = decode(&word_at(&store, pc)).unwrap();
        if let Op::Halt { l } = ins.op {
            let a_word = word_at(&store, ins.a);
            output = a_word[0..l as usize].to_vec();
            output_commitment = halted_commitment(request_id, &a_word, l);
        }
    }

    Some(RunResult {
        steps,
        status,
        output,
        output_commitment,
        model_root: mr,
        query_commitment: qc,
    })
}

fn status_at_flat(store: &std::collections::BTreeMap<u32, Word>, addr: u32) -> u8 {
    match decode(&word_at(store, addr)) {
        None => STATUS_FAULT,
        Some(ins) => match ins.op {
            Op::Halt { .. } => STATUS_HALTED,
            _ => STATUS_RUNNING,
        },
    }
}
