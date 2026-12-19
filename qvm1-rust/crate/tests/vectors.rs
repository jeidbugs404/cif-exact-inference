// SPDX-License-Identifier: MIT
// owner: chainlink lane (lead-written harness for r71 D2; the implementation under src/ is the worker's).
// Runs every exported QVM v1 vector against the qvm1 API of ../../API.md. Inputs: ../inputs/*.txt, written by
// export_qvm1_vectors.py from the published vectors. Every file's line count is asserted, so a skipped line fails.
use qvm1::*;
use std::collections::BTreeMap;

const ZERO: [u8; 32] = [0u8; 32];

fn input_lines(name: &str) -> Vec<String> {
    let p = format!("{}/../inputs/{}", env!("CARGO_MANIFEST_DIR"), name);
    let s = std::fs::read_to_string(&p).unwrap_or_else(|e| panic!("read {}: {}", p, e));
    s.lines().map(|l| l.to_string()).collect()
}

fn unhex(s: &str) -> Vec<u8> {
    assert!(s.len() % 2 == 0, "odd-length hex {}", s);
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).expect("hex")).collect()
}

fn h32(s: &str) -> [u8; 32] {
    let v = unhex(s);
    assert_eq!(v.len(), 32, "not 32 bytes: {}", s);
    let mut a = [0u8; 32];
    a.copy_from_slice(&v);
    a
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

#[test]
fn keccak_known_answers() {
    let cases: Vec<(Vec<u8>, &str)> = vec![
        (b"".to_vec(), "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"),
        (b"abc".to_vec(), "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45"),
        (vec![0xa3u8; 200], "3a57666b048777f2c953dc4456f45a2588e1cb6f2da760122d530ac2ce607d4a"),
        (vec![b'a'; 135], "34367dc248bbd832f4e3e69dfaac2f92638bd0bbd18f2912ba4ef454919cf446"),
        (vec![b'a'; 136], "a6c4d403279fe3e0af03729caada8374b5ca54d8065329a3ebcaeb4b60aa386e"),
        (vec![b'a'; 137], "d869f639c7046b4929fc92a4d988a8b22c55fbadb802c0c66ebcd484f1915f39"),
        (vec![b'a'; 272], "cf7fcd4f705ee749930d19ca84561a9bf62516bd90a471545fa2f49fdc7e63c8"),
        (b"cif15/output".to_vec(), "dc8ddd975ff31c62ca68b6d28cb0aa19a778d9b5492f6a58fb728e96176b2365"),
    ];
    for (data, want) in &cases {
        assert_eq!(hex(&keccak256(data)), *want, "keccak256 of {} bytes", data.len());
    }
    assert_eq!(hex(&spec_id()), "538f87c1059b06f4d482e54c5c986cb2301e336bb92042013a7209a6ff8fb831");
    println!("COUNT keccak {}", cases.len() + 1);
}

#[test]
fn zero_hashes_match() {
    let z = zero_hashes();
    let lines = input_lines("z.txt");
    assert_eq!(lines.len(), 25);
    for l in &lines {
        let t: Vec<&str> = l.split(' ').collect();
        let i: usize = t[0].parse().unwrap();
        assert_eq!(hex(&z[i]), t[1], "Z[{}]", i);
    }
    assert_eq!(z[0], leaf(&ZERO));
    for i in 0..24 {
        assert_eq!(z[i + 1], node(&z[i], &z[i]), "Z[{}]", i + 1);
    }
    assert_eq!(model_root(&[]), z[23]);
    assert_eq!(query_commitment(&[]), z[23]);
    println!("COUNT z {}", lines.len());
}

#[test]
fn arithmetic_rows() {
    let lines = input_lines("arith.txt");
    let mut per_fn: BTreeMap<String, usize> = BTreeMap::new();
    for l in &lines {
        let t: Vec<&str> = l.split(' ').collect();
        match t[0] {
            "SRDHM" => {
                assert_eq!(t.len(), 4, "{}", l);
                let (x, y, r): (i32, i32, i64) = (t[1].parse().unwrap(), t[2].parse().unwrap(), t[3].parse().unwrap());
                assert_eq!(srdhm(x, y) as i64, r, "{}", l);
            }
            "RDBPOT" => {
                assert_eq!(t.len(), 4, "{}", l);
                let (x, e, r): (i32, u32, i64) = (t[1].parse().unwrap(), t[2].parse().unwrap(), t[3].parse().unwrap());
                assert_eq!(rdbpot(x, e) as i64, r, "{}", l);
            }
            "MBQM" => {
                assert_eq!(t.len(), 5, "{}", l);
                let (x, m, sh, r): (i32, i32, i32, i64) =
                    (t[1].parse().unwrap(), t[2].parse().unwrap(), t[3].parse().unwrap(), t[4].parse().unwrap());
                assert_eq!(mbqm(x, m, sh) as i64, r, "{}", l);
            }
            "DOT" => {
                assert_eq!(t.len(), 6, "{}", l);
                let (xoff, woff): (i32, i32) = (t[1].parse().unwrap(), t[2].parse().unwrap());
                let s: i64 = t[5].parse().unwrap();
                assert_eq!(dot_sum(&h32(t[3]), &h32(t[4]), xoff, woff), s, "{}", l);
            }
            "DOT_LANE" => {
                assert_eq!(t.len(), 4, "{}", l);
                let (c, s, r): (i32, i64, i64) = (t[1].parse().unwrap(), t[2].parse().unwrap(), t[3].parse().unwrap());
                assert_eq!(lane_add(c, s) as i64, r, "{}", l);
            }
            "REQUANT" => {
                assert_eq!(t.len(), 5, "{}", l);
                let ins = decode(&h32(t[1])).unwrap_or_else(|| panic!("REQUANT word does not decode: {}", l));
                assert!(matches!(ins.op, Op::Requant { .. }), "{}", l);
                assert_eq!(hex(&execute(&ins, &h32(t[2]), &ZERO, &h32(t[3]))), t[4], "{}", l);
            }
            other => panic!("unknown arith row {}", other),
        }
        *per_fn.entry(t[0].to_string()).or_insert(0) += 1;
    }
    let want: BTreeMap<String, usize> = [("DOT", 3), ("DOT_LANE", 1), ("MBQM", 214), ("RDBPOT", 138), ("REQUANT", 3), ("SRDHM", 10)]
        .iter()
        .map(|(k, v)| (k.to_string(), *v))
        .collect();
    assert_eq!(per_fn, want);
    assert_eq!(lines.len(), 369);
    println!("COUNT arith {} {:?}", lines.len(), per_fn);
}

#[test]
fn decode_rows() {
    let lines = input_lines("decode.txt");
    let (mut valid, mut invalid) = (0usize, 0usize);
    for l in &lines {
        let t: Vec<&str> = l.split(' ').collect();
        let w = h32(t[0]);
        if t[1] == "0" {
            assert_eq!(t.len(), 2, "{}", l);
            assert!(decode(&w).is_none(), "must fail: {}", l);
            invalid += 1;
            continue;
        }
        assert_eq!(t[1], "1", "{}", l);
        let mut f: BTreeMap<&str, i64> = BTreeMap::new();
        for kv in &t[2..] {
            let (k, v) = kv.split_once('=').unwrap();
            f.insert(k, v.parse().unwrap());
        }
        let ins = decode(&w).unwrap_or_else(|| panic!("must decode: {}", l));
        let mut checked = 0usize;
        let mut chk = |k: &str, got: i64| {
            assert_eq!(Some(&got), f.get(k), "field {} of {}", k, l);
            checked += 1;
        };
        chk("a", ins.a as i64);
        chk("b", ins.b as i64);
        chk("c", ins.c as i64);
        match ins.op {
            Op::Halt { l: n } => {
                chk("op", 1);
                chk("L", n as i64);
            }
            Op::Copy => chk("op", 2),
            Op::Dot { lane, xoff, woff } => {
                chk("op", 3);
                chk("lane", lane as i64);
                chk("xoff", xoff as i64);
                chk("woff", woff as i64);
            }
            Op::Requant { blk, m, sh, zp, lo, hi } => {
                chk("op", 4);
                chk("blk", blk as i64);
                chk("M", m as i64);
                chk("sh", sh as i64);
                chk("zp", zp as i64);
                chk("lo", lo as i64);
                chk("hi", hi as i64);
            }
        }
        assert_eq!(checked, f.len(), "unchecked fields in {}", l);
        valid += 1;
    }
    assert_eq!((valid, invalid), (8, 25));
    println!("COUNT decode {} valid {} invalid {}", lines.len(), valid, invalid);
}

#[test]
fn step_pairs() {
    let lines = input_lines("steps.txt");
    let (mut yes, mut no) = (0usize, 0usize);
    for l in &lines {
        let t: Vec<&str> = l.split(' ').collect();
        assert_eq!(t.len(), 4, "malformed line");
        let (x, y) = (unhex(t[0]), unhex(t[1]));
        let want = t[2] == "1";
        assert_eq!(verify_step(0, &x, &y), want, "verify_step(0, x, y) for {}", t[3]);
        assert_eq!(verify_step(u64::MAX, &x, &y), want, "index must be ignored: {}", t[3]);
        if want {
            assert!(well_formed(&x) && well_formed(&y), "accepted pair not well-formed: {}", t[3]);
            yes += 1;
        } else {
            no += 1;
        }
    }
    assert_eq!((yes, no), (257, 42));
    println!("COUNT steps {} accept {} reject {}", lines.len(), yes, no);
}

struct RunVec {
    request_id: [u8; 32],
    model_root: [u8; 32],
    query_commitment: [u8; 32],
    steps: u64,
    first_final: u64,
    status: u8,
    output: Vec<u8>,
    output_commitment: [u8; 32],
    model: Vec<(u32, [u8; 32])>,
    input: Vec<[u8; 32]>,
    states: Vec<Vec<u8>>,
}

fn load_run(name: &str) -> (RunVec, usize) {
    let lines = input_lines(&format!("run-{}.txt", name));
    let mut v = RunVec {
        request_id: ZERO,
        model_root: ZERO,
        query_commitment: ZERO,
        steps: 0,
        first_final: 0,
        status: 0xff,
        output: Vec::new(),
        output_commitment: ZERO,
        model: Vec::new(),
        input: Vec::new(),
        states: Vec::new(),
    };
    for l in &lines {
        let t: Vec<&str> = l.split(' ').collect();
        match t[0] {
            "request_id" => v.request_id = h32(t[1]),
            "model_root" => v.model_root = h32(t[1]),
            "query_commitment" => v.query_commitment = h32(t[1]),
            "steps" => v.steps = t[1].parse().unwrap(),
            "first_final" => v.first_final = t[1].parse().unwrap(),
            "status" => {
                v.status = match t[1] {
                    "HALTED" => STATUS_HALTED,
                    "FAULT" => STATUS_FAULT,
                    s => panic!("status {}", s),
                }
            }
            "output" => v.output = unhex(t[1]),
            "output_commitment" => v.output_commitment = h32(t[1]),
            "model" => v.model.push((t[1].parse().unwrap(), h32(t[2]))),
            "input" => {
                assert_eq!(t[1].parse::<usize>().unwrap(), v.input.len());
                v.input.push(h32(t[2]))
            }
            "state" => {
                assert_eq!(t[1].parse::<usize>().unwrap(), v.states.len());
                v.states.push(unhex(t[2]))
            }
            k => panic!("unknown key {}", k),
        }
    }
    assert_eq!(v.states.len() as u64, v.steps + 1, "{}", name);
    (v, lines.len())
}

fn check_run(name: &str, want_lines: usize, want_model: usize, want_input: usize) {
    let (v, n) = load_run(name);
    assert_eq!((n, v.model.len(), v.input.len()), (want_lines, want_model, want_input), "{} counts", name);
    assert_eq!(model_root(&v.model), v.model_root, "{} model_root", name);
    assert_eq!(query_commitment(&v.input), v.query_commitment, "{} query_commitment", name);
    let x0 = initial_state(&v.request_id, &v.query_commitment, &[0x5a; 32], &v.model_root);
    assert_eq!(x0, v.states[0], "{} initial_state", name);
    assert_eq!(initial_state(&[0x11; 32], &v.query_commitment, &[0x22; 32], &v.model_root), x0, "{} ignores ids", name);

    // The Merkle machine reproduces every published state byte for byte, final repeats included.
    let mut m = Machine::new(&v.model, &v.input);
    assert_eq!(m.state(), v.states[0], "{} Machine state 0", name);
    for i in 1..v.states.len() {
        m.step();
        assert_eq!(hex(&m.state()), hex(&v.states[i]), "{} Machine state {}", name, i);
    }
    for i in 0..v.states.len() - 1 {
        assert!(verify_step(i as u64, &v.states[i], &v.states[i + 1]), "{} verify_step {}", name, i);
    }

    // The flat guest path agrees with the trace.
    let last = &v.states[v.states.len() - 1];
    let r = run(&v.model, &v.input, &v.request_id, 1 << 20).unwrap_or_else(|| panic!("{} run returned None", name));
    assert_eq!(r.steps, v.first_final, "{} run steps", name);
    assert_eq!(r.status, v.status, "{} run status", name);
    assert_eq!(r.model_root, v.model_root, "{} run model_root", name);
    assert_eq!(r.query_commitment, v.query_commitment, "{} run query_commitment", name);
    assert_eq!(last[0], v.status, "{} final status byte", name);
    if v.status == STATUS_HALTED {
        assert_eq!(hex(&r.output), hex(&v.output), "{} run output", name);
        assert_eq!(r.output_commitment, v.output_commitment, "{} run output_commitment", name);
        assert_eq!(output_commitment_of(&v.request_id, last), v.output_commitment, "{} outputCommitmentOf", name);
        let mut other = v.request_id;
        other[31] ^= 1;
        let r2 = run(&v.model, &v.input, &other, 1 << 20).unwrap();
        assert_ne!(r2.output_commitment, v.output_commitment, "{} commitment must bind requestId", name);
        assert_eq!(r2.output, r.output, "{} output must not depend on requestId", name);
    } else {
        assert!(r.output.is_empty(), "{} FAULT output", name);
        assert_eq!(r.output_commitment, ZERO, "{} FAULT commitment", name);
        assert_eq!(output_commitment_of(&v.request_id, last), ZERO, "{} FAULT outputCommitmentOf", name);
    }
    assert!(run(&v.model, &v.input, &v.request_id, v.first_final - 1).is_none(), "{} max_steps bound", name);
    assert!(run(&v.model, &v.input, &v.request_id, v.first_final).is_some(), "{} max_steps exact", name);
    // Every non-final state commits to nothing.
    for (i, s) in v.states.iter().enumerate().take(v.first_final as usize) {
        assert_eq!(output_commitment_of(&v.request_id, s), ZERO, "{} non-final state {} commits", name, i);
    }
    // A changed model word changes model_root.
    let mut bent = v.model.clone();
    let k = bent.len() - 1;
    bent[k].1[31] ^= 0x01;
    assert_ne!(model_root(&bent), v.model_root, "{} model_root must bind every word", name);
    println!("COUNT run {} lines {} states {} first_final {}", name, n, v.states.len(), v.first_final);
}

#[test]
fn run_digit() {
    check_run("digit", 271, 171, 2);
}

#[test]
fn run_mlp() {
    check_run("mlp", 117, 68, 2);
}

#[test]
fn run_fault() {
    check_run("fault", 13, 3, 0);
}

#[test]
fn empty_image_faults_at_step_one() {
    let r = run(&[], &[], &[7u8; 32], 10).expect("run");
    assert_eq!((r.steps, r.status), (1, STATUS_FAULT));
    let mut m = Machine::new(&[], &[]);
    m.step();
    let s = m.state();
    assert_eq!((s.len(), s[0]), (837, STATUS_FAULT));
    assert!(well_formed(&s));
    println!("COUNT empty 1");
}

#[test]
fn junk_never_accepted_never_panics() {
    let mut seed: u64 = 0x9e3779b97f4a7c15;
    let mut next = || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        seed
    };
    let lens = [0usize, 1, 5, 36, 37, 38, 836, 837, 838, 3236, 3237, 3238, 5000];
    let mut n = 0usize;
    for &lx in &lens {
        for &ly in &lens {
            for status in 0u8..5 {
                let mut x: Vec<u8> = (0..lx).map(|_| next() as u8).collect();
                let y: Vec<u8> = (0..ly).map(|_| next() as u8).collect();
                if !x.is_empty() {
                    x[0] = status;
                }
                assert!(!verify_step(0, &x, &y), "junk accepted: {} {} {}", lx, ly, status);
                let _ = well_formed(&x);
                assert_eq!(output_commitment_of(&ZERO, &x), ZERO, "junk commits");
                n += 1;
            }
        }
    }
    println!("COUNT junk {}", n);
}
