# qvm1: the Rust API that the r71 D2 implementation must provide (fixed by the lead, 2026-12-05)

The crate is `qvm1` (library only). `Cargo.toml` and `tests/vectors.rs` belong to the lead; the implementation lives
under `src/` and nowhere else. The test file compiles against exactly the items below, so their names, argument types,
argument order and return types are fixed. Private helpers and extra modules under `src/` are free.

Rules for `src/`:
- Rust 2021, compiles with rustc 1.83.0 stable. No dependencies, no `build.rs`, no proc macros, no `unsafe`, no floating
  point, no `std::fs`, `std::net`, `std::process`, `std::env`, `std::time`, threads, `include!`/`include_bytes!` or
  `env!` in `src/`. Use `Vec`, arrays and `std::collections::BTreeMap` only (no `HashMap`: it seeds itself from the
  operating system, and the library must later run inside a zkVM guest).
- Integer arithmetic must never overflow silently: use `i64`/`i128` where the specification computes exactly, and the
  `wrapping_*`/explicit reductions only where the specification defines a wrap (`wrap32`). The tests run in the debug
  profile, where overflow panics.
- `verify_step`, `well_formed` and `output_commitment_of` must return a value and never panic, on any byte string.

```rust
pub type Word = [u8; 32];
pub type Hash = [u8; 32];

pub const MAX_STATE_BYTES: usize = 3237;
pub const STATUS_INIT: u8 = 0x00;
pub const STATUS_RUNNING: u8 = 0x01;
pub const STATUS_HALTED: u8 = 0x02;
pub const STATUS_FAULT: u8 = 0x03;

// Section 1 and 3.
pub fn keccak256(data: &[u8]) -> Hash;                         // Ethereum Keccak-256 (pad byte 0x01), not SHA3-256
pub fn leaf(w: &Word) -> Hash;                                  // keccak256(0x00 || w)
pub fn node(l: &Hash, r: &Hash) -> Hash;                        // keccak256(0x01 || l || r)
pub fn zero_hashes() -> [Hash; 25];                             // Z[0] ..= Z[24]
pub fn root_of(addr: u32, w: &Word, path: &[Hash; 24]) -> Hash; // section 3's rootOf; addr < 2^24

// Section 4.3, plus section 4.4's DOT split into its sum and its lane update.
pub fn srdhm(x: i32, y: i32) -> i32;
pub fn rdbpot(x: i32, e: u32) -> i32;                           // 0 <= e <= 31
pub fn mbqm(x: i32, m: i32, sh: i32) -> i32;                    // -31 <= sh <= 30
pub fn dot_sum(a: &Word, b: &Word, xoff: i32, woff: i32) -> i64;// S, exact; xoff, woff are s16 values
pub fn lane_add(c_lane: i32, s: i64) -> i32;                    // wrap32(c_lane + S)

// Section 4.1, 4.2 and 4.4.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Op {
    Halt { l: u8 },
    Copy,
    Dot { lane: u8, xoff: i16, woff: i16 },
    Requant { blk: u8, m: i32, sh: i8, zp: i16, lo: i8, hi: i8 },
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Instr { pub a: u32, pub b: u32, pub c: u32, pub op: Op }
pub fn decode(word: &Word) -> Option<Instr>;                    // None exactly when section 4.2's decode fails
pub fn execute(ins: &Instr, a: &Word, b: &Word, c: &Word) -> Word; // C' of section 4.4; for HALT returns *c

// Sections 5 to 7.
pub fn well_formed(x: &[u8]) -> bool;
pub fn initial_state(request_id: &Hash, query_commitment: &Hash, params_digest: &Hash, model_root: &Hash) -> Vec<u8>;
pub fn verify_step(index: u64, x: &[u8], y: &[u8]) -> bool;
pub fn output_commitment_of(request_id: &Hash, f: &[u8]) -> Hash;
pub fn spec_id() -> Hash;

// Section 3's regions. `model` lists (address, word) pairs; every address is below 2^23 and appears once, and a
// listed word may be all zero. Word i of `input` sits at address 2^23 + i. Both functions panic if an address is
// 2^23 or more, an address repeats, or input has more than 2^23 words.
pub fn model_root(model: &[(u32, Word)]) -> Hash;               // height-23 root of the model image
pub fn query_commitment(input: &[Word]) -> Hash;                // height-23 root of the request region

// A trace (section 6) over a sparse memory holding the model image and the input; every other word is zero.
pub struct Machine { /* private */ }
impl Machine {
    pub fn new(model: &[(u32, Word)], input: &[Word]) -> Machine; // state() is then the initial state x_0
    pub fn state(&self) -> Vec<u8>;                                // the current state's exact bytes (section 5.1)
    pub fn step(&mut self);                                        // replaces the current state x by T(x)
}

// The guest path: the same machine without Merkle paths. It computes model_root and query_commitment once,
// then executes on a flat sparse memory (BTreeMap<u32, Word>), and hashes nothing per step.
pub struct RunResult {
    pub steps: u64,              // index of the first state whose status is HALTED or FAULT (x_0 is INIT, so >= 1)
    pub status: u8,              // STATUS_HALTED or STATUS_FAULT
    pub output: Vec<u8>,         // HALTED: the first L bytes of A (section 4.4); FAULT: empty
    pub output_commitment: Hash, // HALTED: section 7's outputCommitmentOf of that state; FAULT: 32 zero bytes
    pub model_root: Hash,
    pub query_commitment: Hash,
}
pub fn run(model: &[(u32, Word)], input: &[Word], request_id: &Hash, max_steps: u64) -> Option<RunResult>;
// None when no HALTED or FAULT state occurs within the first max_steps transitions.
```

`run` may call the same `decode` and `execute` as `Machine`, but it must not build Merkle paths or roots per step. The
tests compare `run`'s step count, status, output and commitments with the trace that `Machine` produces and with
published traces.
