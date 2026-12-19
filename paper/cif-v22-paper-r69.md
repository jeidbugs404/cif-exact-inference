---
title: "Act Now, Void Later: Certified Inference Receipts with an Exact Dispute Game"
subtitle: "CIF v22, the receipt-bound dispute profile of the Chainlink Confidential Inference Fabric"
author: "Independent research draft · not affiliated with Chainlink Labs"
version: "22"
status: "Research release; the contracts this paper describes are not independently audited and are not for use with value. Version 22, 28 November 2026. Appendix B describes the release-tree manifest and supporting records; earlier editions served snapshot r22 (22 November 2026) and the first appeared on 13 November 2026. Every measured number in it comes from a receipt or a named source. Assembly fills receipt-derived fields. The numeric checker compares listed figures with their sources and scans selected Markdown sections and templates, including the assembled abstract, for significant values not covered in that file. In the conclusion it checks only listed figures; it does not scan the rest, including the bibliography."
date: "2026-11-28"
---

<!-- TEMPLATE r22 (lead, 2026-11-15; from r21's, by r22/paper-drafts/07-10-indep.draft.md). Rendered by
`r22/s7/s7_numbers_r22.py`; typed numbers are checked by `r22/paper/tools/check_numbers.py`. The C″ and A′ sentences of
the abstract are keys whose wording per outcome was fixed in s7_numbers.py before either registered run (C″ band 11-12
03:35Z, A′ band 11-12 14:35Z). Hand-written keys: release_day (words), release_iso and release_snapshot, all from the
r22 site plan on the render day, never guessed; the script refuses them until they are written. The line says "second
edition": r21b's corrected draft was held and never published, so its corrections first appear here (lead, 2026-11-16,
after the 17:46:22Z clock read). -->

> **Research release.** The contracts this paper describes are not independently audited and are not for use with value.

## Abstract

A smart contract that acts on a model's answer cannot check it, and proving each answer succinctly still costs far more
than computing it. As other optimistic systems do, we separate acting from finality. An oracle network certifies an
inference receipt at once, and the
contract may act on it. During a finality window anyone who holds the model and the input may void the receipt by
re-executing it and winning a bisection game against the attester's trace. A liability reserved at settlement then
repays the requester the hub recorded. If its loss on a false answer is within that repayment, acting at once costs it
nothing but gas, and its own checking if it plays the game itself, provided someone plays the game against the lie and
gets every move included in time. Exactness makes
each disputed step decidable: we specify transformer inference as an integer machine whose single steps the chain checks.
Watchers drawn by stake weight after settlement are paid only for claims they win. **[design]** In a one-shot model with
risk-neutral seats, this bounds the attester's lying rate in equilibrium, provided checking pays a seat and the chance
that the liar holds every seat while the requester does not check is small enough **[derived-and-script-checked]**. The bound's value is set by the
seats' costs and pay, not by that chance: drawn seats check only part of the time, so some lies still pass. A published prompt-injection
classifier, converted to integers, stays within the registered one-point margin of the source's accuracy
(96.6% against 96.5%),
though its false-positive rate rises from 1.35% to 3.08%, and our machine
reproduces the reference exactly on 1,038 inputs. The reference interpreter, however, runs
5,081 times slower than native at the 95th percentile. A native executor of the same integers matched the reference on all 1,038 inputs and issued a signed receipt at 2.76 times native latency at the 95th percentile, on one host at one load, within the preregistered bar of 10. Under tier 3D the trace is built only if someone challenges; whether that path meets the game's deadlines is not yet measured. Nor is the cost of the
final-state hash that a tier-3D receipt also commits.
In a registered end-to-end run on a local devnet, a watcher process given only published bytes and the chain challenged and voided every false receipt the contracts can judge, and no honest one. The release contracts' tests kill 785 of 790 mutants, 784 of them behaviourally:
   the one remainder dies only because the mutated hub no longer fits the 24,576-byte limit. Tests written from the
rule list alone, by models told not to read the contracts, kill 462 of the 884 mutants
run against them (456 once checks of errors and events the rules do not name are relaxed), and we
classify every survivor of that run by its cause.
Each of the three experiments was preregistered; the blind suites' run was not. No claim in this paper is machine-proved: every consequential sentence says whether it rests on a test, a measurement, a script-checked derivation, an inference, an assumption or a design.

## Introduction

**The problem.** A lending contract that asks a model whether a filing reports a covenant breach acts on an answer it
cannot check. Often it cannot wait either. The model may be confidential, its weights the owner's property and never
released outside attested enclaves. It is also too large for an oracle network's nodes to run within their workflow
limits. Two known ways to make the answer checkable fall short:
- **Hardware attestation** shows which weights and which software stack ran. It rests on the vendors' keys: one
  extracted enclave key lets an operator produce a validly attested wrong answer. Our earlier profile (v14) certifies
  attestation evidence against an anchor set the oracle network publishes, and inherits that limit. Proving the
  appraisal itself is costly: in v14's measurement, proving one check of an earlier certificate took about 7.5 hours
  (Section 2).
- **A succinct proof lets the consumer check the declared computation without trusting the prover's hardware.**
  In the authors' benchmark, FlashProve processes a 400B-parameter mixture-of-experts model in 4-bit weights
  over contexts of up to 1,024 tokens, on one H100 at about 110 tokens per second. That rate counts every token the
  prover processes after generation; in this benchmark each proof checks one next token. Proving takes about 70 to
  95 times the GPU time of FP8 vLLM **prefill** on eight H100s. The authors report about 19 MB per 1,024-token
  request and 17 seconds to verify on 24 CPU threads [RAC+26, RAC+26b]. These are not measurements of end-to-end
  reply latency or on-chain verification. Section 9.2 distinguishes proving a reply from generating it as well.

**This paper separates acting from finality.** The oracle network certifies a receipt at once. The receipt states what
was asked, which model and runtime answered, what came back and who vouched for it, and the contract may act on it
immediately. For a finality window after settlement, anyone who holds the model and the input may void the receipt by
re-executing it and winning a bisection game against the attester's trace. Stake reserved at settlement makes voiding
pay: the requester is repaid, and a watcher drawn by stake weight to look at the receipt is paid
when it wins its claim, if settlement lands before the receipt's horizon.
Any other challenger gets its bond back.

A game that voids receipts needs exactness. If two honest machines can disagree in the last bit, the referee cannot tell
a liar from a rounding difference. We therefore define the model's arithmetic as integers [KGYMK21] and specify a
machine, QVM, each of whose steps the chain checks. The receipt is then about the integer model, and we measure what that
costs on a real classifier.

**Contributions.**
1. **Exact integer trace specifications for transformer inference** (QVM v1 and v2, Section 3). A trained two-block
   transformer is compiled, checked three ways and disputed on chain at 101,619 steps (Section 4.4 gives the dispute's
   rounds and gas). Disputes are measured up to 2,099,813 steps.
2. **A bisection game whose duration bound is frozen into each receipt's horizon at settlement** (Section 4). On
   small instances, a model of the contract's rules plays every opponent strategy: for every step function up to
   three steps, and for seeded random ones up to 33. The contract itself replays 258 of those instances, up to nine
   steps, and matches their outcomes; the replay ran on v21's game, and on the replayed paths v22 moves only one check,
   which no outcome can observe (Section 4.2). The round bound and the interval invariant rest on the model.
3. **Liability bound to the receipt** (Section 5). One liability per receipt is booked at settlement. A dispute's terms
   are derived from the inference receipt the attester signed, and an invalid receipt repays the requester. We state,
   as a proposition, when acting at settlement costs the requester nothing but gas and its own checking, what waiting for
   finality buys when it does not, and what neither protects against (Section 5.6).
4. **Watchers drawn after settlement and paid only for claims they win** (Section 6). v21 draws watchers by stake
   weight after a receipt settles, from a delayed beacon, and pays a seat only for a claim it wins. In a one-shot model
   with risk-neutral seats, we bound the attester's lying rate in equilibrium, under a stated condition on the liar's
   chance of holding every seat and on the requester's own checking. v22 pools the seats' bounty. When the liar holds
   no seat, that raises the one-shot cost of bribing every honest seat about `k`-fold at the same capital. v22 also
   frees registry slots that v21 never recycled, and refuses a draw too late for the seats to commit, so a tier-3
   receipt whose watch is incomplete cannot become VALID. A private draw is designed, not built.
5. **Evidence on real model arithmetic** (Section 7). A published prompt-injection classifier, converted to integers,
   keeps its accuracy (96.6% against 96.5%), though its false-positive rate rises
   from 1.35% to 3.08%. Our machine reproduces it exactly on
   all 1,038 held-out and edge inputs. The reference interpreter, however, is
   5,081 times slower than native at the 95th percentile, so the preregistered cost gate fails.
   A native executor of the same integers (C″) passed its three preregistered gates, for exactness, latency and memory, and an end-to-end run of the watcher network (A′) passed its five (Sections 7.5 and 7.6).
6. **A verification method** (Sections 7 and 8). Section 7.2 reports two mutation series: the full suite's kills and the blind suites' kills
   with the same relaxation applied, an upper bound on the kills that rest on the rules alone, since a test can still assert something the rules do not fix. We classify every
   survivor of that run, and the gaps the writers found in the rules are classified in Section 10: the record names five that v22 does not close, of the 24 the ledger counts open. A claims ledger of
   159 rows, 24 of them open gaps, points each claim at the
   code, test or document that bears it, and a checker confirms that every pointer resolves; the suite and mutation
   receipts, not the checker, show that the tests pass and catch faults. Each of the three experiments was
   preregistered, with dated addenda for every later change; the blind suites' run was not.

**What is not claimed.** Nothing here ran on real enclaves, real GPUs, a live oracle network or a public chain. Every
measurement is a local EVM or a lab host, and whether a GPU's or NPU's integer kernels match the machine's steps bit
for bit is untested; one CPU engine family was compared and matches, and another does not (Section 3.5). Tier 4, a zero-knowledge proof that the appraisal accepted the evidence, remains a design. The
receipt certifies the integer model, not the float model it approximates. A dispute needs the model image and the input
to be public to whoever challenges, so a tier-3 model cannot be confidential: a confidential model keeps tiers 1 and 2
(Section 10 names a zero-knowledge direction). The requester's safety and the watcher bound are propositions we derived
and checked by script, not machine-proved. The first assumes that every move of the game is included in time; the
second is an equilibrium, not a measured rate. A challenge still runs the reference interpreter: in C′ that took
180 s and 12.8 GiB per input, and whether a trace built only on challenge
meets the game's deadlines is unmeasured. Below tier 3, metering is signed, not proven: a receipt with a correct output
that over-reports its units cannot be disputed. v22 bounds a tier-3 receipt's units by its trace (Section 10).
Bisection over an integer model's trace is not ours alone: a concurrent
system, whose documentation describes a mainnet alpha but also says its program is not deployed yet, is designed to
dispute a 4-billion-parameter integer language model this way (Section 9.2). Our disputed models are far smaller.

**Organization.** Sections 1 and 2 give the setting and the receipts; Sections 3–6 the machine, the game, the money and
the watchers; Sections 7 and 8 the evidence and the ledger; Sections 9–11 the related work, the open items and the
conclusion. Appendix A indexes the normative rules and Appendix B the artifact bundle.

<!-- DRAFT 2026-11-11T19:17Z (lead). Sources: `tree-r18/SPEC.md` 19fc8179… §1–§3, §8 (tier table), §9; v21 D14/D15a deltas (5ec0fbb7…); v14 `sections/02-setting.md`. -->

## 1. Setting

### 1.1 What a contract asks for

A smart contract (the *consumer*) asks one question of a named model, which at tiers 1 and 2 can stay confidential. It
wants an answer together with a record it can check on chain:
- **which weights ran**: a `modelRoot`, a row of an anchor set the deployment pins;
- **which measured software stack ran them**: a `runtimeClass`, also a row of that set;
- **what was asked, under which sampling parameters**: three commitments the consumer chose before the answer existed;
- **what came back**;
- **who vouched for it**;
- **how long contradicting evidence can still void it**: the finality window.

The consumer pays for what was executed and is refunded the rest. A request nobody answers is refundable after its
deadline.

What it does **not** get is a succinct proof that the model computed the answer. At tiers 1 and 2 the weights stay
confidential because they never leave attested enclaves, and "which weights" is established by hardware attestation
plus a quorum that checked it. Tier 3 adds a game that anyone can play against the receipt for a while after it
settles, so at tier 3 the model image and the input must be public (Sections 2.3 and 3.5).

### 1.2 Parties

| Party | Role | Trusted for |
|---|---|---|
| Consumer (requester) | asks, escrows, acts on the result | nothing |
| Model owner | commits to the weights; at tiers 1 and 2 releases keys only to admitted enclaves; at tier 3 publishes the model image | the commitment being of the intended weights |
| Operator / attester | runs the enclave and answers; at tier 3, stakes behind its trace | availability only; its claims are checked |
| Oracle network (Chainlink CRE) | appraises the evidence deterministically and signs the receipt | at most `f` of `n` faulty |
| Anchor-set publishers | publish and rotate the tables of models, runtime classes, workflows and vendor roots | as the oracle network, plus an honest genesis |
| Hardware vendors | roots of the attestation chains | not broken |
| Challengers and watchers (tier 3) | re-execute receipts and dispute false ones; watchers are drawn and paid (Section 6) | nothing |

**The oracle network never runs the model.** A decentralized oracle network cannot run a large model per node within
its workflow limits. Operators run the model in GPU enclaves and publish an evidence bundle. The network does the cheap,
deterministic, replicable part: it checks the evidence, compares its measurements to the anchor-set tables, and signs a
short receipt.

### 1.3 Adversary and assumptions

The adversary may control any number of operators and consumers, up to `f` of `n` oracle members, and any stake it can
buy. It sees the mempool and may front-run. It may bribe drawn watchers. The guarantees rest on the specification's
five assumptions, and tier 3 adds a sixth, inclusion:

1. **Hardware and vendors.** The attestation roots are honest and unbroken. A single broken enclave key lets an operator
   produce a validly attested wrong answer. That is why tiers 2 and 3 exist.
2. **The oracle quorum.** At most `f` of `n` members are faulty. Safety of "the evidence was valid" needs one honest
   signer among `f + 1`. Uniqueness of a receipt needs every two quorums of `t` signers to share an honest one,
   `t > (n + f) / 2`: `2f + 1` when `n = 3f + 1`, more for a larger roster. The Chainlink forwarder checks `f + 1`. So we
   detect conflicting receipts instead of preventing them: a conflicting pair voids or taints the request, except that
   since v21 a settled tier-3 request is tainted only when some address signed both, and otherwise its game decides
   (Section 5.5).
3. **Anchor-set governance.** In Mode D, where anyone relays the signed report and the hub checks its signatures
   (Section 2.2), the deployer's genesis is honest. In Mode F, where Chainlink's forwarder checks them, Chainlink's DON
   configuration and the workflow owner are. A consumer can stop a bad model leaf only by pinning `modelRoot` and the
   anchor digest in its own logic.
4. **The model owner.** `modelRoot` commits to the intended weights. Nothing here says the weights are *good*.
5. **Determinism (tier 2).** Matching outputs need a deterministic decoding policy in the admitted runtime class.
6. **Inclusion (tier 3).** A move submitted in time is included in time, beyond each side's finite overtime
   reserve (Section 4.3). It carries safety of money, not only liveness: without it an honest attester can lose its
   stake (Section 5.4) and a requester its recovery (Section 5.6). Section 5.4 argues that no timeout rule can drop this
   assumption without new evidence.

**What is cryptographic.** Requests, receipts, anchor sets and leaves are bound by digests. Every field the consumer
committed to is compared on chain. A quorum signature cannot be forged, truncated, padded or re-read, and a report
cannot be replayed to another chain or deployment. Two conflicting signed receipts or anchor sets are exposed by anyone
who holds them. Money is conserved: at tiers 1 and 2 the hub's balance is open escrow plus unclaimed credits, and at
tier 3 the charge the hub would have paid out is held, and paid only to the treasury, the attester or the requester.

**What is economic.** A signer that provably signed two conflicting receipts loses its free stake. A tier-3 attester
whose receipt loses a game in time loses its liability `L` (Section 5). Drawn watchers are paid to check (Section 6).
This bounds how often lying pays. It does not make a loss impossible: a false receipt nobody wins a claim against in
time costs its attester nothing.

**Everything measured in this paper ran against simulated fixtures on a local EVM, or on a lab host.** No real enclave,
no real GPU attestation, no live oracle network and no public chain took part.

<!-- DRAFT 2026-11-11T19:17Z (lead). Sources: `tree-r18/SPEC.md` 19fc8179… §1–§3, §8 (tier table), §9; v21 D14/D15a deltas (5ec0fbb7…); v14 `sections/02-setting.md`. -->

## 2. Receipts, the anchor set, and four tiers

### 2.1 The anchor set

Every value a verifier compares against comes from an **anchor set**: versioned, quorum-signed, published on chain and
consumed by sequence number. It holds the model roots, runtime classes, workflow ids, vendor roots and signer rosters.
The one irreducible literal is a genesis trust root: a roster digest, a registry address and a chain id. A roster
rotation is signed by the previous roster. When the deployment sets a bond floor above zero, a rotation may also name
only staked members: each must hold at least the floor as slashable stake, the accepted set's window may not end more
than thirty days after its acceptance, and the set locks each member's stake until it expires. A lock keeps the floor
*slashable*: unbonding cannot drop a locked member below the floor while its set governs receipts, and only the stake
above the floor can leave (r45; the genesis set is the trust root, published before any deposit exists, and is exempt).
A deployment with a nonzero floor must name the registry a slasher, or its first rotation reverts.

The principle, carried over from the v14 paper, is that **attestation is evidence, not authority**. A quote, a
signature or a hash shows only that some key or some bytes exist. It becomes authority when compared with an anchor the
prover does not control.

### 2.2 The receipt

A request carries the consumer's commitments to the query and the sampling parameters, an escrow, a tier and a finality
window. A receipt answers one request. It carries:
- the same three commitments the request fixed;
- the output or a commitment to a sealed output;
- the units used, which set the charge;
- the model and runtime class it was produced under;
- an `evidenceRoot` over the attestation evidence;
- the attester bitmap.

How the quorum's `f + 1` signatures reach the hub depends on the mode. In Mode D the receipt is relayed directly and the
hub recovers at least `f + 1` distinct signers of the anchor set's roster itself. In Mode F Chainlink's pinned forwarder
checks the DON's signatures and does not pass them on, and the hub checks that the caller is that forwarder and that the
report's owner is the pinned workflow owner.

The hub checks every committed field against the request, the producing workflow and the receipt's model and runtime
class against the anchor set's tables, and the attester bitmap against the roster and the tier's count. In Mode D the
hub also compares the bitmap with the signatures it recovered: a receipt may name only members that signed it, at
every tier, and a tier-2 receipt needs `t > (n + f) / 2` signers (Section 10). In Mode F no signatures reach the hub, so the
bitmap remains the quorum's statement (one honest signer among `f + 1`, Section 1.3). Only then does the hub call the
consumer back and pay the operator. At tier 3 it holds the charge until the receipt ends (Section 5). The
verification legs, from silicon to settlement, each have their own refusal reason. They are the v14 paper's L0 to L8,
and are not repeated here.

### 2.3 Four tiers

| Tier | What stands behind the answer | Status |
|---|---|---|
| T1 | one attested executor, appraised and signed by the quorum | built, tested |
| T2 | `e` attested executors with matching outputs, at least `max(e, ⌊(n + f)/2⌋ + 1)` attesters in the receipt in Mode D (`max(e, f + 1)` in Mode F) | built, tested |
| T3 | T1 plus a stake-backed commitment to an exact integer trace that anyone can dispute during the finality window (Sections 3–6); the model must be public at this tier | game bound to receipts and tested on a local EVM; traces from software interpreters of small models, none from real hardware |
| T3D | a variant of T3, not a fifth tier: the trace root is built only when a claim opens (Section 3.3) | v22: built; tests pass; all 20 rows of its mutation subset killed |
| T4 | T1 plus a zero-knowledge proof of the machine's output: the requester's output is the first final state of the machine named by the trace specification, run on the committed query under the committed model | built; tested — control flow, verifier, and one genuine RISC Zero seal settled on a local EVM |

v13's committee certificate, which the specification lists as T0, is superseded and not rebuilt.

**The cost of confidentiality.** Each executor that decrypts a query is another enclave to trust. Integrity by
replication (T2) therefore multiplies the leakage surface. T3 trades the other way: one executor, and anyone may
re-execute. That is why T3 needs the model image and the input to be public (Section 3.5).

**What T4 would and would not buy.** It removes the quorum assumption from "the output is that machine's output on
that query" — but only for the specified integer machine, not for the appraisal. It would not remove the hardware
assumption: a proof that a quote verified is not a proof that the silicon is honest. The nearest proof v14 priced, a
check of a v13 certificate, took 102,961,099 zkVM cycles: about 7.5 hours of proving, and 442,858 gas to verify on
chain. A proof of a TEE-attestation appraisal itself was never measured, and T4's shipped proof is not one.

### 2.4 What tier 3 adds, in one paragraph

A tier-3 receipt still answers at once, and the consumer still acts at once. It also binds the operator's stake to a
claim that is checkable after the fact: "this output is the final state of this exact integer computation on this
committed model and input". If the claim is false, anyone can find the step where it breaks.
Sections 3–6 cover the rest:
- **Section 3:** the machine that makes the claim exact;
- **Section 4:** the game that finds the step in a logarithmic number of rounds;
- **Section 5:** the rules that make the outcome move money to the party that was wronged;
- **Section 6:** the mechanism that pays someone to look.

**T4, a proof of the machine's output (design, r71).** The tier the design aims at replaces the quorum's sentence with a
proof: the requester's output is the first final state of a machine named by a trace specification, run on the committed
query under the image that `modelRoot` commits to. The proof's journal binds the chain, the settlement contract, the
request, the specification, the model and query commitments, the committed parameter digest, the output digest and the
step count; the guest's own identity is bound by the receipt's claim and by an immutable verifier pin, because a program
cannot hash its own image id into its journal. Settlement moves to a small contract of its own, since the hub refuses any
tier but the first three. What the proof buys is narrow and should be said exactly: it removes the quorum from the claim
that the output is that machine's output on that query. It does not remove the hardware assumption for private weights —
a public proof of a private model needs the prover inside an enclave — and it is no stronger than the proof system and the
guest that produced it. This edition records an independent Rust core of the machine, one prove-and-wrap run, and a matching-parameter
re-prove whose seal settles against a real vendored verifier on a local EVM (Section 7.11); no verifier is deployed
on any public chain and no tier-four request exists there.

<!-- DRAFT 2026-11-11T19:15Z (lead). Sources: `v20-design/merge/tree-r18/SPEC.md` 19fc8179… §8.3–§8.4 (QVM v1 rev. 5, QVM v2
rev. 7); `research-v21/C-PRIME-EVIDENCE-SECTION.md` 3c0a732d… (C′.5–C′.7; edited 2026-11-11T19:16Z); `c2/RESULTS-C2.md` 692c0895… (§3.3's C″ outcome, 2026-11-12). Gas figures are in Section 7, from receipts. -->

## 3. Exact integer traces

A dispute can only end in an on-chain check of one step if a step has exactly one correct successor. Floating-point
inference does not have that property across hardware: reduction order, fused operations and library versions move the
low bits. We do not try to make floating point reproducible. We specify an **integer machine** whose instructions are
the operations of quantized inference, with every rounding rule written down, and have the receipt commit to that
machine's trace. Exactness then holds between a trace and the specification by construction. Agreement with the
original float model is a separate, measured property of each model.

### 3.1 QVM v1: quantized fully connected networks (v18)

**Memory.** 2^24 words of 32 bytes under a depth-24 positional Merkle tree. The model image is the left half and the
request region the right half, so the initial state's root is `node(modelRoot, queryCommitment)`. The receipt's
`modelRoot` from the anchor set (Section 2) is literally the left subtree of the machine's first state.

**Instructions.** Four:
- `DOT` adds the exact sum of 32 signed int8 products, with signed 16-bit offsets, to an int32 lane, keeping the low
  32 bits.
- `REQUANT` applies TensorFlow Lite's double-rounding `MultiplyByQuantizedMultiplier`, then a zero point and a clamp,
  from 8 int32 lanes to one of the word's four 8-byte blocks.
- `COPY`.
- `HALT`, which names the output bytes.

Any other opcode faults, and a fault is final. The arithmetic is taken from gemmlowp and TensorFlow Lite, with sources
pinned by commit and hash.

**States.** A running state is a 37-byte header (status, program counter, memory root), then the instruction word and
the operand words it names, each with its 24-sibling Merkle path: 3,237 bytes, or 837 for a fault. Given the header,
those bytes are unique unless keccak256 has a collision, so each state has one encoding, and the on-chain verifier
needs nothing but the two states of a transition. The program counter and root alone do not fix the status: the
initial state shares `(pc 0, root)` with its successor, so the verifier also refuses an initial state as a successor.

**Injectivity of the four encodings.** Four encodings carry the protocol's claims: a trace leaf,
`keccak256(abi.encode(D_LEAF_TRACE, traceRoot, steps, specId, finalStateHash))`; a receipt,
`keccak256(abi.encode(D_RECEIPT, receipt))`; an output claim; and, since v22, a prefix claim, which carries
`D_T3_PREFIX` and its own challenger in place of the output claim's last word (Section 5). `CifTypes` states the
property that makes the lemma short: every digest is keccak256 over `abi.encode` of a domain tag and static words
only, so each preimage is a fixed-length concatenation of 32-byte words, and two encodings collide only if their
words differ while keccak256 agrees on them. The tags are four distinct 32-byte constants; a test recomputes each from
its literal string (`"cif17/leaf/trace"`, `"cif15/receipt-v2"`, `"cif17/t3-claim"`, `"cif17/t3-prefix"`), checks all six
pairs distinct, and pins a fixed leaf vector computed off-chain, so a tag edited to a different literal fails a test
rather than only a reading of the code (`checks/encoding/test/EncodingVectors.t.sol`, four tests, all passing) **[tested]**.
The lemma's remaining premise is keccak256's collision resistance on these inputs, assumed and not proved here
**[assumed]**. It is worth stating because the failure it excludes is silent: a payload hashed without its tag is
still 32 bytes, and a verifier that recomputes the untagged form accepts an object from another domain. Section 10
records that this class of bug is not hypothetical in this project.

**One accepted encoding per state.** For a fixed QVM version and a complete header `(status, pc, root)`, two
distinct canonically decoded encodings of one state would yield an efficiently computable collision in keccak256.
The decoder leaves nothing else free. An accepted encoding is the 37-byte header alone for INIT, 837 bytes for a
fault and 3,237 bytes otherwise. It carries the instruction at `pc` and the three words that instruction names, each bound to `root` by a
24-sibling path, and a second accepted path for one word under one root is a keccak collision rather than an
alternative. Status must agree with the opcode: HALTED with HALT, FAULT with a word that does not decode, RUNNING
with neither. What remains is the header's status field, and it is load bearing exactly once: INIT shares
`(pc 0, root)` with its successor and differs only in status, which is why `verifyStep` refuses an INIT successor.
A test builds a genuine RUNNING state and feeds five second-encoding families — one byte appended, one removed, one
path bit flipped, status rewritten, `pc` outside memory — and the pristine state passes while all five are refused
(`checks/encoding/test/StateEncoding.t.sol`, three tests, all passing) **[tested]**. The remaining premise, that
keccak256's collision resistance holds on these fixed-length inputs, is **[assumed]**.

**What runs on it.** A 64-32-10 int8 classifier trained on the UCI optical digits. It classifies 95.33% of the 1,797
test digits correctly, against 95.10% for its float parent. It compiles to 89 instructions, so a run is 89 steps.

### 3.2 QVM v2: a transformer's operations (v19)

v1 cannot run attention or normalization. v2 adds thirteen opcodes, seventeen in all:
- I-BERT's integer GELU, softmax and LayerNorm [KGYMK21], built from short steps
  over four signed 64-bit lanes;
- lane-wise add, multiply, shifts and clamp, row reductions, and a broadcast;
- an integer square root and a reciprocal, whose results are defined by an inequality rather than by an algorithm;
- TensorFlow Lite's int8 residual add.

Every v1 instruction word is a v2 word with the same effect. Their traces differ, because a v2 state carries five slots.

v2 adds a final status, `TRAP`. An instruction that decodes but whose arithmetic is undefined on its operands (an
overflow, a negative square root, the reciprocal of a non-positive number) ends the run instead of wrapping silently.
Like a fault, a trap is final, and a claim opens on a different final state (Section 4): a run that traps is judged by
its trap state, and a counter-trace that traps can open a claim.
A running state grows to 4,037 bytes: the header and five 800-byte slots, which hold the instruction word and the four
operand words it names, each with its Merkle path.

**What runs on it.**
- A one-block transformer of width 32 over 8 tokens: 7,135 steps per inference.
- A trained two-block transformer of width 64 over 16 tokens: 101,619 steps per inference.
- Random-weight models of width 128 over 32 tokens, at 902,885 and 2,099,813 steps, used to measure dispute cost at
  length.

For the trained models, the integer and float forms agree on their test sets, which is a property of these models,
not of the method.

The first workload with an external criterion of truth is C′ (Section 7).
- **The model.** A published 4.4 M-parameter BERT-tiny classifier that scores text for prompt injection, with its own
  decision threshold. Its integer form was compiled to QVM v2: 3,040,522 steps per input.
- **Exactness.** Run by the reference machine, it reproduces the frozen integer reference exactly on all 1,038 held-out
  and edge inputs: 0 mismatches, 0 traps.
- **A cost of accuracy.** The integer model's false-positive rate rises from 1.35% to 3.08%.

### 3.3 The cost of a trace, and the deferred tier

C′'s cost gate failed, as predicted before it was measured (ratios are of unrounded 95th percentiles):
- **Executing without a trace** is 5,081 times native int8 at the 95th percentile (14.48 s over the first 50 inputs of the
  held-out set, against 2.85 ms over all 1,000).
- **Committing the trace root at settlement** is 63,160 times native (a 95th percentile of 180 s over the
  preregistration's 5 inputs), with 12.8 GiB at peak.

An interpreter that executes three million separately checkable steps cannot approach a native kernel. A receipt that
commits its trace at settlement therefore costs minutes and gigabytes per input on this path.

The design consequence is **tier 3D** (v22, built and mutation-tested):
- At settlement, the receipt commits to the input and the exact integer output, computed natively. Its trace leaf
  commits `steps` (the compiled program's exact count), `specId` and the final-state hash as at tier 3, so `T*` is
  fixed at settlement (Section 5.3).
- The leaf's trace root is zero at settlement, which the contract accepts only under the deferred profile's `specId`.
  The attester builds the root and binds it with its first answer to a claim.
- From then on, every answer of every claim on that receipt is made against the bound root.

The claim stays at output level: a wrong trace with a right output is out of scope. On the v22 tree, in one booked
band, the tier's tests and the whole suite passed, and the tests killed all 20 rows of its mutation subset (the 18
tier-3D rows and two existing rows whose lines its code moved). Appendix B carries the outputs and the receipt.

The C″ experiment (Section 7, preregistered) asked the next question: can an exact native executor for the same
registered function issue such receipts within a preregistered bar of 10 times native latency? For this model, on this
host and in this band, it computed and signed the output within the bar. Its outputs matched the reference on all 1,038
inputs, and the 95th percentile of its timed call, which contains the native model's call plus a pipe round trip,
stayed within the bar (Section 7 gives the ratio). It did not compute the final-state hash that the trace leaf also
commits (Section 7.5). The claim is therefore "cheap when unchallenged, with the challenged path's local cost
measured" (the 180 s and 12.8 GiB above). It is not "cheap", and not yet a bounded dispute: whether binding the root
late and replaying it meet the deferred game's deadlines and gas is C″'s second phase, not run, and so is the cost of
the final-state hash at settlement.

### 3.4 How the specification is held to account

A specification is only as good as the agreement of independent readings of it. For each machine:
- **Independent implementations.** The specification's author wrote a Python reference. A different author wrote the
  Solidity verifier from the text alone, without seeing the reference or its vectors. For v2, a native Rust engine is a
  second implementation of the specification.
- **The reference's vectors are replayed against the verifier.** For v2 that is 177 decoding cases, 397 execution
  cases (158 of which trap), 10 initial states, 71 true and 56 false transitions, and 5 outputs.
- **Whole models are run three ways.** The 101,619-step model was run by its author's integer reference, and its
  compiled program by the specification's Python reference and by the native engine. All three agree on all 2,000 test
  inputs.
- **The verifier and the reference are mutated** (Section 7). Two read-only review rounds by two model families read
  v2: the first read revision 5 of the specification, the second the Solidity verifier.

### 3.5 Limits

- **The models are small.** One block of width 768 is projected at 221,952 `DOT` steps and 11,277 other steps per
  token **[design]**.
- **Traces come from interpreters and a second software implementation, not from accelerator kernels.** Whether a
  GPU's or NPU's integer kernels match the steps bit for bit is untested. One CPU engine family was compared on `DOT`
  and matches: ONNX Runtime's int8 `MatMulInteger` reproduces the reference int32 sum in all nine probe cases,
  including both wrap crossings, while OpenVINO lowers the same node to a float matmul and deviates once the running
  sum passes fp32's mantissa, saturating at the int32 boundary instead of wrapping. The probe covers `DOT` only, at
  offsets inside the zero-point envelope, on one AVX2-class host; its scripts and record are in the artifact bundle
  (`engine-probe/ENGINE-PROBE-RESULT.md`). C″ tests a native CPU executor, not an accelerator.
- **The model image and the input must be public for a dispute,** so a tier-3 model cannot be confidential.
- **A trace has at most 2^32 − 1 steps.** A longer computation needs coarser steps or a two-level game. A two-level
  commitment, measured off chain on the 101,619-step trace, cuts what a challenger must publish and lands within one
  round of the flat game; it is not on chain.

### 3.6 Trace commitments for long traces

The evidence in a receipt anchors memory, not sequence: `evidenceRoot` names the state root the game opens at each round
(§5.4), and a receipt for a ten-million-step trace names the same kind of root whether those steps ran or were skipped
between openings. A watcher that wants the path must hold the trace — 3,237 bytes a state, 32.4 GB at ten million steps
— or re-derive it.

A **trace commitment** is an append-only Merkle tree over `keccak256(state_i)`, one 32-byte row a step, committed by its
length and root; a **checkpoint** every `C` steps carries the state and the memory it depends on, and is itself a row, so
it cannot be substituted. An opening at `i` is the last checkpoint at or before `i`, at most `C` replayed steps, and row
`i`. The receipt's trace is the stream its root names, the per-round memory proofs are unchanged, and the producer keeps
the stream and its checkpoints for the challenge window plus one year.

Measured on one CPU host (PQ-0413 instrument), ten million states of a DOT program at `C = 1,000,000`: produce took
4,622.99 s (1,809.76 s load), 281.3 µs a state, with 320,000,000 B stream + 288,876,697 B of checkpoints, peak 3,977,480
KiB; the cold check took 3,794.56 s (1,471.89 s load), 232.3 µs a row over 10,000,000 rows, 0 mismatches, 320,000,000 B
read, peak 3,796,392 KiB; one opening at 9,999,997 took 1,778.53 s (rebuild 1,541.78 s, replay 236.75 s), 236.8 µs a
replayed step, 999,997 replayed from checkpoint 9,000,000, 288,876,761 B read, peak 5,069,140 KiB.

An opening is one memory rebuild plus at most `C` steps, and neither is cheaper than production. A state-only checkpoint
does not resume a changing trace: on the DOT accumulator, resuming at 199,997 from the checkpoint's snapshot gives
`checkpoint_row_matches: true` and `row_matches: true`, while `--state-only` gives `checkpoint_row_matches: true` and
`row_matches: false` (120 of 120 states against the released reference).

The delta on chain is zero: `traceRoot` already commits one leaf per state (`CifTypes.sol:115`), so a stream root changes
what a leaf commits to, not the leaf count, the depth or the length of `bytes32[] tracePath` (`ReceiptDispute.sol:95`).
It is not a validity proof (PQ-0409 is separate) and it does not make checking sublinear: a watcher that checks every row
does linear work at 232.3 µs a row.

<!-- DRAFT 2026-11-11T19:15Z (lead). Sources: `tree-r18/SPEC.md` 19fc8179… §8.1; `research-v21/SPEC-V21-DRAFT.md` 5ec0fbb7… D16
(timeouts and horizon); `O11-OVERTIME-CLOCK-D16-DRAFT.md` §3 (the duration bound). -->

## 4. The bisection game

A claim says "the execution behind this output is wrong". The game reduces it to one step in `ceil(log2(steps))` rounds
and asks the trace specification about that step alone [CRR13; TR17;
KGCWF18; Section 9.1].

### 4.1 Moves

1. **Open.** The challenger names the respondent, the disputed output, the length `steps` and its own Merkle root over
   the *states* of the execution, and posts a bond. It proves its own state 0 and its state `steps` against that root,
   and its final state must differ from the disputed output. In Section 5 the input, the output, the length and the
   bond are derived from the receipt, not chosen.
2. **Answer.** The respondent answers with its root, proves that its state 0 is the claim's input and its state
   `steps` the disputed output, and matches the bond.
3. **Bisection.** From the answer on, the game holds one invariant: *both roots contain the same state at `lo` and
   different states at `hi`*. The respondent reveals its proven state at the midpoint, then the challenger its own.
   Equal states move `lo` up, and different ones move `hi` down. Every revealed state is proven against its side's own
   root, at an index the contract supplies. The leaf is `keccak256(uint32 index || state)`, so a proof cannot be moved
   to another position. Every state the decision will need is published in an event, so anyone can finish the game from
   the logs.
4. **Decision.** Once one transition is left, anyone may call `decide` with the shared state at `lo` and each side's
   state at `hi`; each is checked against the hash the contract stored when it was proven. The verifier is asked about
   both transitions. Exactly one valid transition wins both bonds. With two or zero, `decide` reverts and moves nothing,
   and a converged game that nobody decides in time returns each side its own bond and names no winner. The caller
   cannot choose the winner.

### 4.2 Why the honest side wins

Take a side whose tree is the true execution, and which moves and settles in time. Every state it reveals is a true
state, so by the invariant the shared state at `lo` is true and its own state at `hi` is the true successor. The other
side's state at `hi` differs. A verifier that accepts exactly the true successor, compared byte for byte, therefore
accepts the honest transition and refuses the other.

This holds whatever the other side reveals, including from a tree that holds several states per index. Sorted-pair
Merkle trees do not bind position, which is why the index is inside the leaf. The tests fuzz exactly that adversary in
both roles, with trace lengths 1 to 64. In half the runs, the corrupted states keep the true value and differ only in
trailing bytes.

The argument has four side conditions:
- the claim's terms (input, output, length) match the honest trace, since a respondent can answer only such a claim
  (Section 5 derives them from the receipt);
- the honest trace's states fit the specification's size cap;
- the token pays every recipient;
- the verifier is exact.

The last is the trust root. The game never decides whether a runtime or a model is honest, only which of two traces
breaks the specification first.

**Checked exhaustively on small instances (v22).** The fuzz tests sample the adversary; we also enumerated it. A model of about 380 lines
of Python transcribes the contract's moves, guards, deadlines, overtime and payouts line by line. In it a dishonest
side's tree holds every state at every index, so each of its reveals may show any state, and it may move at any second
its move is accepted, or never. A real tree holds one state per index, which only removes choices; this is argued, not
run. Over a three-symbol state alphabet the model plays every opponent strategy against every true trace, for every
step function up to length 3 and for twelve seeded random ones per length up to 33, with the honest side in either role
and every move made at once. In all 3,455,514 complete games the honest side never ends with less than it staked, the
contract pays out exactly what it took in, and the game ends within `ceil(log2(steps))` rounds. Whenever the claim's
terms match the honest trace, the honest side also wins, no converged game ends undecided, and the interval invariant
holds after every move. Time matters only when a move comes after its ordinary deadline or a converged game waits for
its decision, so a timed run lets the dishonest side move at every second the contract accepts and the honest side at
once or at its last ordinary second (lengths 1 to 8, every step function up to length 2 and three seeded random ones
per length beyond, three settings of the windows and reserves, 16,059,942 games); it adds that every deadline lies
within `maxDuration(steps)` (Section 4.3).

Each of eleven one-rule mutants is caught: an inexact verifier, swapped forfeit roles, a stale state kept at `lo` or at
`hi`, an opening whose last state equals the disputed output, a reveal accepted on a converged interval, a reveal
refused on an interval of two, an agreed midpoint skipped, a midpoint that advances one step at a time, lateness charged
to no reserve, and grace taken from the initial reserves. Three more are equivalent, and argued so: the midpoint rounded
up, ties given to the respondent, and grace as the sum rather than the larger of the reserves left (which is why the
bound counts both reserves).

To remove the risk of a wrong transcription, a Foundry test replays 258 instances (lengths 1 to 9, and 1 to 4 with
time) against the contract itself, with real Merkle proofs, branching on EVM state snapshots. Its 217,866 games match
the model instance by instance: the number of complete games, the histogram of end causes and the honest side's wins.
The run's own record is the bundle's `game-model/REPLAY-RESULTS.md`.
The replay ran on v21's game. v22 adds the prefix claim, a second way to open a claim. On the replayed paths it moves
one check in `answer`, which no outcome can observe, and the claim record that `claimOf` returns now carries the
prefix, so a caller that decodes it needs the new layout; the bundle's `game-model/V22-GAME-DIFF.md` gives the diff
and that argument.
At every move the replay also checks the deadline bound, and at every end the honest side's balance and win, that no
converged game ends undecided, and that the contract keeps nothing. It does not recheck the interval invariant or the
round bound, which rest on the model. The limits are a bounded length and alphabet, a model whose hash is the identity
on small states, a bond of one unit (every payment is a multiple of it), an honest side that never spends its reserve,
and the token side condition above. Three checks
are weaker in the model than they look. With an exact verifier, a `decide` that finds both or neither transition valid
cannot occur, so that check passes vacuously and only the inexact mutant exercises it. The model's deadline check
compares its deadlines with its own `maxDuration`, and its payout check compares two counters it keeps itself; the
replay asserts both against the contract's own `maxDuration` and token balances. The model, the replay and their
outputs are in the artifact bundle's `game-model/` (Appendix B).

**Review history.** Five rounds of read-only review shaped this section, and each is kept in the verification record.
One finding is worth repeating for anyone building such a game. An early version revealed bare digests with no proof
and allowed a reveal on a converged interval. A faulty respondent could steer the interval to a step where both traces
agreed and win on a tie rule. A later version compared only part of each state, so two different states were both "the
successor", and a cheater forced a no-winner outcome and recovered its bond. Both were reproduced before they were
fixed. The rule since is that **the verifier compares whole states**.

### 4.3 Time, and its bound

Every move has an ordinary window: `answerWindow` from the opening, one `turnWindow` from the previous move, and
`decisionWindow` (at least `turnWindow`) once the game has converged. Since v21 each side also holds a finite overtime
reserve for the claim,
set at the opening and never refilled. A move is accepted until its ordinary deadline plus what is left of the mover's
reserve, and only lateness is charged against the reserve. Each ending records its cause: a step, a missed answer, a
side's timeout, or no decision. A timeout cause says only that a move was not on chain in time, not why.

The game's own duration is bounded:

`maxDuration(steps) = answerWindow + 2 * ceil(log2(steps)) * turnWindow + decisionWindow + respondentOvertime + challengerOvertime`.

Each side's late moves together spend at most its own reserve, and a converged game's grace is the larger of the two
reserves left. Since the larger of two non-negative amounts is at most their sum, lateness and grace together never
exceed the two reserves combined. This bound is what lets Section 5 freeze a
receipt's horizon `T*` at settlement. A fuzz test checks that every deadline of a claim lies within it. A timed-out
game is ended by `forfeit` from the second after its last deadline, so `T*` adds `settleGrace`, which the contract
requires to be at least one second, past the bound (Section 5).

### 4.4 Cost grows with the number of rounds

This section counts gas; Section 3.3 gives the cost of building the trace. A round is one reveal from each side. Each
reveal carries one state of fixed size and its Merkle path, which holds about one hash per round of the game. So in
principle a dispute's gas grows a little faster than its number of rounds, with the square of the logarithm of the
trace's length. In practice the paths are small beside the states, and over the traces measured the gas grew more
slowly than the number of rounds, although the longer trace below comes from a wider model (Section 3.2). From the
7,135-step trace to the 2,099,813-step one (294 times longer), a dispute costs 51% more and its largest transaction
1.9% more: a lie at
the last write costs 6,608,436 gas in 13 rounds
against 10,003,300 in 22, and the largest transaction 774,641 against 789,367. Both were measured on this release's
contracts, and each is a receipt in the release (`contracts/bench/GAS-RECEIPT-QVM2.txt`, `contracts/bench/GAS-RECEIPT-QVM2-LARGE.txt`). A
receipt for the trained model's 101,619-step trace (Section 3) that lies at the last step loses in 17 rounds and 40
transactions, 8,093,112 gas in all; the largest transaction is `challenge`, 781,347 (the release's verification
record). Its rounds cost
more than those of Section 7.3, whose bench runs the contract tests' toy trace specification with 32-byte states: a
QVM v2 state reaches 4,037 bytes. Section 7 gives the release's other figures. The largest dispute transaction
measured, 789,379 gas, is about 4.7% of the 2^24 gas that Ethereum has allowed one transaction since its Fusaka upgrade
(EIP-7825).

<!-- DRAFT 2026-11-11T19:14Z (lead). Sources at the time of writing:
- `v20-design/merge/tree-r18/SPEC.md` 19fc8179…
- `v20-design/research-v21/SPEC-V21-DRAFT.md` 5ec0fbb7…
- `v20-design/research-v21/O11-OVERTIME-CLOCK-D16-DRAFT.md` c6fee1d9…
- `v20-design/research-v21/O7-GAME-NOT-TAINT-DRAFT.md` bac4c4a6…
Gas and size figures are not typed here; Section 7 takes them from the r19 receipts by script. -->

## 5. Binding the game to receipts

Section 4's game decides which of two committed traces takes a bad step. On its own, every term of a claim is the
challenger's: the input state, the disputed output, the length, the bond and the claim id. This section derives each of
those terms from the receipt the hub settled. It then makes the outcome move money: the attester's stake, the charge the
hub holds and the requester's recovery. The contract is `ReceiptDispute`, with rules T3-1 to T3-19.

### 5.1 What a tier-3 receipt commits to

A tier-3 request names the runtime class that the dispute contract's trace specification models. It also names a
finality window at least as long as the deployment's minimum. Its receipt has exactly one attester, the executor. One
leaf of the receipt's `evidenceRoot` is a trace leaf with four fields:
- `traceRoot`, the Merkle root over every state of the execution;
- `steps`, the number of steps;
- `specId`, the trace specification;
- `finalStateHash`, the hash of the final state.

The hub checks the leaf and its path at settlement. The dispute contract records the leaf and publishes it. So a
receipt no game could be played over is never settled, and a challenger finds everything it needs except the trace
itself.

| Term of a claim | Chosen by the challenger in the bare game | Derived from the receipt |
|---|---|---|
| claim id | any `bytes32` | `keccak256(D_T3_CLAIM, hub, requestId, rootChallenger, challenger)` |
| defending root and length | the respondent's answer, the challenger's number | the trace leaf the receipt was settled with |
| input state | the challenger's bytes | `spec.initialState(requestId, queryCommitment, paramsDigest, modelRoot)` |
| disputed output | the challenger's hash | `finalStateHash`. To defend, the last state must also open to the receipt's `outputCommitment` |
| bond `B` | the challenger's number | `max(minBond, escrow * bondBps / 10,000)` of the request |

The claim id includes the caller. A transaction that copies a public opening therefore opens its own claim, funded by
itself, and never takes over the honest one.

### 5.2 The liability

A tier-3 receipt settles only if its attester has free stake for the receipt's liability, `L = I + R + K`, and keeps the
bond contract's `liveFreeFloor` free once `L` is reserved (zero unless a deployment sets one). With `E` the request's
escrow, `C` the charge for the units used and `B` the challenge bond, the parts are:
- **the indemnity** `I = E * indemnityBps / 10,000`, owed to the requester;
- **the recovery bonus** `R = B`, also owed to the requester;
- **the penalty** `K = max(minPenalty, E * penaltyBps / 10,000)`, which is burned.

`I` is a share of the whole escrow, not of the charge, so a receipt that uses few units can carry a liability larger
than its payment. The bond contract reserves `L` for this receipt alone. Reserved stake is never withdrawable and is
never reachable by a generic slash. The hub holds the charge `C` instead of paying the attester, and credits the unused
part of the escrow, `E - C`, to the requester at settlement.

A challenger pays `2B`: its own bond and the defender's, fronted, so defending needs gas but no money. `T*`, the
receipt's final time, is fixed at settlement (Section 5.3).

| Outcome of a claim settled before `T*` | Receipt | Challenger | Attester | Requester |
|---|---|---|---|---|
| defender wins | a LIVE receipt stands; any other is unchanged | loses its bond `B` | gets `B * defendBps / 10,000` of that bond; the rest is burned | nothing |
| challenger wins, receipt LIVE | INVALID | `2B` back | loses exactly `L` | `C + I + R` |
| a later challenger wins, receipt already INVALID | unchanged | `2B` back | nothing more | nothing more |
| no winner (converged and unsettled, or undecidable) | a LIVE receipt stays LIVE but is marked unsafe: never final; a later winning claim still makes it INVALID, and otherwise it closes INDETERMINATE; an INVALID one is unchanged | `2B` back | nothing | nothing |

The rules behind the table:
- **The first winning claim settles the receipt's money.** That is the first one settled while the receipt is LIVE and
  before `T*`. It discharges `L` once: the requester the hub recorded is credited `I + R` and the whole held charge, and
  `K` goes to the burn address. The payee is read from the hub's request, so neither the challenging address, the
  opening time, the claim id nor the order in which games finish can redirect any of it.
- **No challenger receives any part of `R`.**
- **An invalid receipt costs the attester at most `L`**, however many claims win, and exactly `L` when the first win is
  settled in time. With watchers, each watch seat paid for a won claim adds `W`, so the bound is `L + k * W`
  (Section 6).
- **The defender's share goes to the attester the receipt names, not to whoever made the defending moves.** Moves are
  open to anyone. Since `defendBps < 10,000`, a challenger that challenges its own receipt recovers at most that share of
  its bond and loses the rest.

**The all-roles coalition.** An attester that is also the requester gets `C + I + R` back on its own invalid receipt. It
therefore loses exactly `K` per invalid receipt, whichever addresses it uses. The constructor refuses `minPenalty = 0`,
so `K` cannot be rounded away on a small escrow.

### 5.3 Time

A tier-3 receipt is LIVE from settlement, then VALID, INVALID or INDETERMINATE. Settlement freezes an absolute horizon,
which never moves:

`T* = settledAt + finalityWindow + maxDuration(steps) + settleGrace`.

`maxDuration` is the game's own bound for a trace of that length (Section 4.3). A claim can open only inside the
finality window, and a game may outlast the window. So `T*` lies at least `settleGrace` after the last second at which
any game of the receipt can be decided.

At or after `T*`, anyone may call `close` on a LIVE receipt (it reverts before `T*`, and on a receipt in any other
status):
- A LIVE receipt that is safe, untainted and unclaimed becomes VALID, and its `L` is released.
- A LIVE receipt that is unsafe, still has an unsettled claim, or answers a tainted request becomes INDETERMINATE. Its
  `L` is released, the charge goes back to the requester, and nothing is burned.

A `settle` at or after `T*` first ends a still-LIVE receipt the same way, so the order of `settle` and `close` cannot
change the result. `T*` bounds when the receipt's money ends, not whether its result becomes final. A claimant can hold
finality open, by keeping a game alive, but never the money.

### 5.4 Censorship, and what no timeout rule can do

A won claim is not proof of a wrong result. A defence that is not on chain in time loses like a wrong one. A requester
and a challenger who can keep every defence of an honest receipt off the chain until a deadline passes therefore take
`I + R` of its attester's stake, and `K` of it burns. With watchers, each seat that wins such a claim also takes its `W`
(Section 6.1).

v21 gives each side a finite overtime reserve per claim, set at the opening and never refilled. A move is accepted
until its ordinary deadline plus whatever remains of the reserve of the side that must make it; `decide`, and a
converged game's grace, run to the decision window plus the larger reserve left. Only lateness is charged; ordinary
time saved is not banked. A defence delayed by up to `respondentOvertime` in total per claim therefore still counts.

Beyond the reserve, we state an impossibility instead of a fix. A decision made only from the transcript, the clock
and the bonds cannot tell a censored defender from an absent one. So no design has all three of:
- full compensation for a default, in finite time;
- safety for an honest attester whose moves are censored for as long as the censor likes;
- no further evidence and no inclusion assumption.

v21 keeps the first and bounds the second by the reserves. A deployment that claims censorship tolerance must publish
its inclusion assumptions and fallback paths. One fully played claim needs at most `2 * rounds + 6` calls included in
time, with `rounds = ceil(log2(steps))`, and their failure chances add.

`R` equals `B`. A requester and challenger who suppress the defence of an honest receipt with probability `p` therefore
gain at most about `p * (C + I + R) - (1 - p) * B` per false claim before gas. A larger `B` deters them only while
`p < 1/2`, and `K` is not in their payoff at all.

### 5.5 The game, not the quorum, decides a settled tier-3 receipt

Two receipts for the same request signed by disjoint quorums are evidence that some quorum lied. That evidence proves
no individual signer slashable. Up to v20 such evidence tainted the request whatever its tier. A coalition outside the
fault bound could therefore deny an honest tier-3 receipt its finality at little collateral cost: the receipt closed
INDETERMINATE, and its attester lost the fee.

Since v21, disjoint evidence neither taints a settled tier-3 receipt nor slashes anyone: the receipt's game decides it.
Evidence in which some address signed both bundles still taints, and slashes that signer's free stake, however little
that is.
The unburned share goes to the requester only if the request had settled, and to the finder otherwise: an open
request is refunded when the report voids it, and a voided one was refunded already.

The cost of this change is stated, not hidden. A false tier-3 receipt contradicted only by disjoint evidence still
becomes VALID, unless someone wins a claim against it in time. That is one reason Section 6's watchers exist.
Disjoint evidence still voids an open request of any tier, and still taints a settled tier-1 or tier-2 request.

### 5.6 What acting at once is worth

The title's claim is that a consumer may act on a tier-3 result when it settles, not when it becomes final. The rules
above say when that is safe. Let `X` be what the consumer loses by acting on the result if it is false.

**Proposition (lead-derived from the rules of 5.2 and 5.3 and the argument of 4.2, not machine-proved).** Suppose the
consumer is the requester the hub recorded, and that if the result is false some party with `2B` to front (returned on
its win) opens a claim inside the finality window, plays it from the true trace, and gets every move, its `decide` and
its `settle` included in time. Under Section 4.2's side conditions a false receipt cannot win such a game, so that
party wins before `T*`. Then on a
false result the requester is credited
`C + I + R` before `T*`, and acting at once leaves it worse off than never having asked by at most `max(0, X - I - R)`,
plus gas, the `withdraw` that collects the credit included. If the requester is that party, add its own checking and
trace work and its claim's gas; the `2B` it fronts comes back with the win, so that costs it capital only until then.
On a true result acting at once loses nothing against waiting. `X` must be a loss that money repays: a refund does not
undo a disclosed secret or an action outside the chain.

The requester paid `C` and the first win credits it `C + I + R`, whoever challenged. An earlier claim with no winner
leaves the receipt LIVE, and so does a taint of the request until `T*`; the win needs only a LIVE receipt before `T*`,
so neither blocks that credit. The claimant can be the requester itself, since the model image and the input are
public at tier 3, so whether a lie told to it is caught depends on no one else, only on inclusion. With a watcher
registry, no claim opens before `T_c` (Section 6.1), the requester's included: the credit still comes before `T*`, but
not before `T_c`. Measure each choice by how much worse off than never having asked it can leave the requester. Four
consequences follow.
- **If `X <= I + R`, waiting buys no protection against a lie that someone catches,** only delay: a caught lie leaves
  the requester at least whole either way. Waiting changes only its windfall, from `I + R - X` to `I + R`. Under v22,
  against a lie whose watch was incomplete, waiting protects at any `X` (next bullet).
- **Waiting protects against a lie that someone catches, and under v22 also against one whose watch was
  incomplete.** A false result that nobody wins a claim against in time is never overturned. In v21 it closes VALID,
  or INDETERMINATE with the charge refunded. Under v22's fail-closed rule (D1, Section 10), a tier-3 receipt whose
  watch is incomplete cannot close VALID and ends INDETERMINATE. INDETERMINATE refunds the charge `C`; it pays no `I + R`
  and undoes nothing a consumer has already done. So above `I + R`, waiting for VALID removes the shortfall
  `X - I - R` on caught lies, and under v22 it also avoids acting on any lie whose watch was incomplete. What is left
  is a false receipt that a complete watch lets pass. A complete watch shows that the draw was made and that every
  seat was ready to claim, not that any seat checked. A lie passes it in two ways: the liar holds every seat, with
  probability at most `x`, or the honest seats drawn do not check. In Section 6.3's equilibrium the second way is not
  rare. Honest seats check only as often as keeps the liar indifferent, so with a fixed `L_c`, wherever the seats
  deter and the requester's own check does not (`(1 - r) * x < λ < 1 - r`), a lie goes unchallenged with probability
  exactly `λ`, and lies go unchallenged at the rate `π* λ` per receipt (Section 6.3's corollary).
  That rate is positive even when `x = 0`. With one seat, `s = r = ℓ = 0`, `W = 11`, `c_d = c_w = 1` and
  `L_c = G = 20`, the liar lies at `π* = 1/10`, the seat checks with probability `1/2`, and one receipt in 20 is a
  lie that nobody challenges. Seats that are bribed lie outside even that rate (Sections 6.4 and 6.7). A requester
  that acts at settlement keeps the credit `C + I + R` from anyone's winning claim, but no claim protects it from a
  lie that nobody wins against. Against that lie it has only deterrence, which is weaker for a gain realised at
  settlement (Section 6.3) and needs an operator that does not withhold selectively (Section 6.2).
- **A consumer that does not check the result itself, and relies on the seats instead, should act only on VALID.**
  Then a lie harms it only if the receipt closes VALID. In Section 6.3's equilibrium that happens to a lie with
  probability at most `λ`, and to a receipt at a rate of at most `π* λ` with a fixed `L_c`, or at most
  `c_w / (W - c_d)`, even with a random `L_c`, if the requester is the only source of leaks (the corollary, which
  Section 6.4 shows still holds under v22's pool). These rates come from the seats' and the liar's economics, through
  `W`, `c_w`, `c_d`, `ℓ`, `G` and `L_c`; `x` and `r` only decide whether the equilibrium holds, and if
  `(1 - r) x > λ` nothing bounds them. The rates also assume that a challenge
  wins in time, as Section 6.3 assumes for the seats' claims (a censored challenge loses, Section 10), and an operator
  that does not withhold selectively (Section 6.2). Acting at
  settlement instead exposes it to every lie nobody challenged: under a VRF operator that withholds selectively, or a
  liar that can censor `draw` until it refuses, with probability `1 - r` per lie. In the contracts, acting only on
  VALID means waiting for `isFinal`. For a tier-3 receipt the hub's `isFinal` requires the dispute contract's
  `canFinalize`. Under v22 that also requires a complete watch, and an INDETERMINATE receipt never reads final. Later
  equivocation evidence can still turn `isFinal` false, and money already paid stays paid (Section 10). A consumer
  that acts inside `onCertifiedInference` before the result is final is the act-at-settlement consumer above. The
  reference consumer, `TreasuryGuard`, records its decision there and moves funds only behind `isFinal`: it is a
  waiting consumer. No consumer that moves funds at settlement has been built or tested.
- **Protection can be bought.** `I + R <= E + B`, and neither falls as the escrow `E` grows. Since `E - C` is credited
  back at settlement, the requester ties that capital only until settlement; the attester's reserved stake underwrites
  it until `T*`, or until the first won claim discharges it. The attester must hold free stake for the larger `L`
  (with watchers, `L + k * W`), and will price it.

Neither tiers 1 and 2, which have no game, nor a third party that acts on someone else's result, which wins only its
`2B` back, get this. They should wait for `isFinal`.

### 5.7 What is not claimed

- **No succinct proof.** The game proves a wrong step only against an exact specification, and only if someone plays
  it in time.
- **Only the executor's stake answers for a false trace.** The quorum that signed the receipt appraised attestation
  evidence and could not check a trace.
- **The trace is not encrypted.** The specification needs a public query, so confidential queries are out of scope for
  tier 3.
- **Data availability of the trace is the attester's obligation for the window,** as a rollup proposer's is. A defence
  nobody makes loses.
- **Griefing must cost more than a defence.** A defence is paid only by the defender's share, so `B * defendBps / 10,000`
  must exceed what a defence costs.
- **No bound on bribes.** The reserve's deterrence rule is true for the `b_max` a deployment declares: a party that
  values a false result above it defeats `L >= b_max/p`, and no finite bond closes that.
- **Two parameters are capped.** `indemnityBps` and `penaltyBps` are capped at 10,000, so some incentive targets are out
  of reach.

### 5.8 What protection costs

The bounds of Section 6.3 and the pool of Section 6.4 constrain `B`, `W` and `k`, but they leave the values to the deployment, and the contracts accept any `minBond > 0`. The dispute game's gas is measured, so the floors can be stated: one side of the traced dispute costs 4,046,556 gas, settling a tier-3 receipt costs 823,654 gas, and the largest single transaction costs 781,347 gas. At 20 gwei and $3,000 per ETH the attester's own liability covers a defence from 485.59 dollars of escrow, a third party paid `defendBps` of the bond defends from 2,427.93 dollars, and a seat must be paid more than one side costs, so the seat floor is 242.79 dollars, three seats 728.38 dollars, against 49.42 dollars to settle one receipt. Protection therefore costs about fifteen settlements per receipt: a marketplace needs a fee, not a policy of watching everything.

Two consequences follow, and neither is in the contracts. `minBond` decides where the floors begin to bite, and the deployed fixtures' 100 sits below every one of them, so a deployment that leaves it there has a region of requests where the third-party rule cannot hold. And the falsifier of Section 6.3 puts 263 of its 1,920 parameter points in the region where the bound cannot hold; each is excluded by a requester that checks with `r >= 1 - lambda`, or by a bond at or above these floors. Nothing in this subsection bounds repeated play: the bribes there remain one-shot prices.

**What an adversary buys.** Three of the four moves price out against this schedule. A lie nobody challenges is worth `b_max`, which with the fee at zero and each seat's work priced at the escrow is twice the escrow plus the third-party price: 40 per receipt when the third party pays 20 for a ten-unit answer, so deterrence needs a liability of 80 at `p = 0.5`. A challenger that carries a baseless dispute to the final step burns one side of the game, 242.79 dollars, and costs the defence the same, so griefing buys delay rather than tokens: against the fixture horizon and settle grace it is 48.56 dollars an hour of finality. A copier's claim pays nothing, because only a drawn seat may claim a receipt already made INVALID and `claimSeat` checks the claim's root at the seat's own index.

### 5.9 Repeated play

The bribes of Section 6.3 and of 5.8 are one-shot prices. An attester that lies on `m` receipts gains `m*b` and, with probability `1 - (1-p)^m`, loses `B + V`, where `p` is the per-receipt probability that a lie is caught, `B` the bond and `V` the rents the attester forfeits. Its expected profit is `f(m) = m*b - (1 - (1-p)^m)(B + V)`.

Uncapped, a bond forfeited once deters no patient adversary: `f(m)` tends to infinity for every `0 < p < 1` and `b > 0`, because `m*b` grows without bound while the loss saturates at `B + V`. The one-shot condition `b < p*B` is the `m = 1` term of a sum that diverges; at `V = 0` the two coincide, and with rents the first term is `p*(B + V)`, which is larger.

In that regime a settlement lag bounds it. If a lie can stay unrevealed for at most `M` receipts, `g(m) = 1 - (1-p)^m` is concave with `g(0) = 0`, so `g(m)/m` is non-increasing and `sup f(m) <= 0` over `1 <= m <= M` for every `b <= (B + V)(1 - (1-p)^M)/M`, with the bound attained at `m = M`: a hair above it the last term is positive. The model's own verifier, `econ/repeated_play.py`, confirms that the minimum sits at `M` for sixteen `(p, M)` pairs and that the supremum is zero at the bound and positive just above it.

The lag, not the checks, sets the price where the bond is shared. The shortfall from `(B + V)/M` is exactly `(1-p)^M`, so once `(1-p)^M` is below 0.0005 — eleven receipts at `p = 0.5`, four at `p = 0.9` — the entry is within three decimals of `(B + V)/M` and `p` drops out. At `p = 0.3, M = 10` the shortfall is 2.8 % and the entry is `0.0972` against `0.1000` at `p = 0.7`. Raising the seats' checking rate past that point buys nothing against repeated play, while halving the lag nearly doubles the bribe the bond survives (1.94x at `p = 0.5`, `M = 10`). Rents shift the level, not the shape: `V = 99*B` multiplies every entry by 100.

Two changes follow where the loss is shared. The lag must be bounded: the count of receipts a lie may leave unrevealed is what the bound is over, and a bond that is forfeited once has nothing else to bound it. And `minBond` follows from the bound rather than from gas, `B >= b_max * M / (1 - (1-p)^M) - V`, and the deployment section has to print `b_max`, `p`, `M` and the floor it derives. `b_max` is the largest gain a false receipt can be worth to its attester: the payout it collects, `C - fee`, plus the cost `W` of the work it did not perform, plus `T3`, what a third party pays for the false answer. Where the deployment's schedule prices work at cost, `W = C` and `b_max <= 2C + T3`; a seat that runs above that price must count its own cost advantage as part of the gain. `T3` is the term no contract can see: the deployment declares it, as it declares `p`. The fixtures' 100 is not a bound under either floor.

A falsifier is a parameter set at which some `m <= M` has `f(m) > 0` under the deployment's own stated `p`, `B`, `V` and `M`. The scan covers `p` from 0.1 to 0.9, `M` from 1 to 64, four rent ratios and seven multipliers: 16,128 points, 6,912 profitable. The profitable count is arithmetic, three multipliers above the bound and four at or below; what the scan tests is the threshold, and the smallest profitable `b` located by bisection on the supremum agrees with the closed form in all 2,304 cells. That comparison is not independent either, since the bound is the same inequality rearranged. The independent content is the min-at-`M` enumeration and the divergence: the algebra is not the weak part; the weak part is that nothing forces a deployment to name `M`.

**This construction is not in that regime** (Section 5.10): an attester that lies on `m` receipts loses `p*m*L`, not a saturating `B + V`, and everything above prices a design that forfeits its whole bond on the first winning claim. The twenty-eighth edition published this subsection without that distinction: the algebra is right for the regime it describes, and the claim that it described this construction was wrong.

### 5.10 The reserve prices honesty, the clock prices capital

5.9's `M` exists because a bond that is forfeited once has a loss that saturates while its gains do not. This construction does not forfeit a bond: it reserves the receipt's own liability and releases it when the receipt closes, so the count cancels and what the window bounds is capital. Two rules replace one.

**The loss is the receipt's own.** At settlement the hub hands the trace to the dispute contract inside its own settle path; the booking routine reserves the receipt's liability, `indemnity + recovery + penalty`, against the attester and one `watchW` reservation per drawn watcher, before any money moves. A winning claim discharges exactly that receipt's reservation: the bond contract pays the reservation's payees from the reserved amount and debits that reservation, and its plain `slash` takes only stake that is neither pending nor reserved. No function in either contract ejects or bans an attester. An attester that lies on `m` receipts earns `m*b` and expects to lose `p*m*L`, where `L` is the receipt's liability and `p` the chance a lie is caught, composed in 6.3 from the draw, the requester's challenge and the leak terms: the `m` cancels, and `b < p*L` is the condition for every `m`. Repeated play buys more lies, not cheaper ones.

The two regimes agree exactly where one bond is one receipt's liability: at `B = L` and `m = 1`, `p*B` and `p*L` are both 50 at `p = 0.5`, `B = 100`. Where one bond funds several receipts the shared-bond bound is looser by `1/p`: at `L = B/10`, `m = 10`, its cap is 9.9902 and the per-receipt cap 5.0000; at `L = B/100`, `m = 100`, 1.0000 against 0.5000. And the shared-bond `f` diverges while this one is exactly zero at its cap for every `m`: at `b = 1` and `m = 1000` the first pays 900. `econ/liability_model.py` asserts the agreement, both caps, and the divergence.

**What the reserve leaves is capacity.** A booking reserves `L + k*watch` of the seat's free stake, and the two parts are held on different clocks: the liability until the receipt becomes final at its window, and the watcher reservations until the receipt's final time `T*`, which adds the game's own horizon and the challenger's settle grace to the window; a live claim can hold the liability past its window too, and a reservation is refused when it would take the seat below its free floor. A seat can therefore have at most `floor(B_free / (L + k*watch))` receipts awaiting finality at once, and, since each of them holds its `L + k*watch` for its window, their turnover bounds the rate at `floor(B_free / (L + k*watch)) / W` too; the seat reservations outlive finality to `T*`, so the two clocks bound the mean capital as `lambda <= B_free / (L*W + k*watch*T*)`; `MAX_FINALITY` caps `W` at 604,800 seconds. That integral is a mean-capital bound, not a service rate: a booking must also fit its own `L + k*watch` beside the reservations already outstanding, because the refusal rule reads the seat's free stake at the instant of booking. On a schedule of spacing `s` the seat holds `L*ceil(W/s) + k*watch*ceil(T*/s)`, its own booking included, and the admission rule is that this sum stays at or below `B_free`; the smallest spacing that satisfies it sets the rate, and it lies below the integral wherever an earlier receipt's watch reservations outlive a later arrival. That is what the clock is for once the loss is per receipt: it says how long a seat's capital is held, not whether lying pays.

The two rules are different objects, and a deployment needs both. Deterrence is per receipt: `L >= b_max/p`, a liability of twice the largest gain a receipt is worth to a liar at `p = 0.5`, with no count of receipts in it. Capacity is the clock's, on both holds: `B_free >= lambda_max*(L*W_max + k*watch*T_max)`, for the receipt rate `lambda_max` the deployment intends to serve, its longest window `W_max` (at most `MAX_FINALITY`) and the largest final time `T_max` its trace bound and settle grace allow. Reading either count back into the deterrence rule prices a design this one is not.

The fixtures' numbers follow from their own windows, in units of one seat's cost of checking: 300 seconds, 1,000 seconds, and the one-hour floor that `minChallengeWindow` sets, with `MAX_FINALITY` accepted as well. At `minBond` 100, a liability of 10 and three watchers at 1 each, a seat funds 7 receipts awaiting finality at a time. Counting windows alone would say 7 an hour at the one-hour window and 84 an hour at 300 seconds, a turnover of 12 against 1; with a declared game horizon of 14,400 seconds for a 1,024-step trace and a settle grace of 3,600, the final time is 18,300 seconds past settlement at a 300-second window, and the two clocks give 6.2176 an hour there, 5.3731 at 1,000 seconds and 3.5714 at an hour; at the seven-day cap the window dominates and the window-only figure is right to 0.7 percent, while at 300 seconds it overstates by 13.5 times. The admission rule binds below every one of them: 5.9016 an hour at 300 seconds, 4.9263 at 1,000, 3.3333 at an hour and 0.0417 at the cap, where it coincides with the count bound; those are the rates a deployment may plan for, and Poisson arrivals are lower still. **Are the two rules jointly sufficient?** The paper's own model (`econ/adversary_model.py`, its output served beside it) evaluates the priced moves at the fixture's numbers on a grid that sits at the deterrence floor and above it and up to the delay price, checking each condition's boundary from both sides. With both rules and a delay price at or below 48.56 dollars an hour, the price Section 5.8 charges grief, no single-actor move profits: the lie sits at zero at the boundary and one step below it profits, and both grief moves break even at the price and profit above it. The colluding coalition of 5.4 is priced there and is not this model's subject. One percent above that price a baseless dispute profits although both rules hold, +2.43 dollars on a liability of 80 at `p = 0.5`. That witness is the attacker's best case: it charges the side a baseless dispute burns, 242.79, and not the bond a losing challenge forfeits, 100. Charging that bond as well puts the price at which grief pays at 68.56 dollars an hour, so 48.56 is the floor a deployment can rely on and the bond is the rest of its margin. Either way the delay price is a third condition and this subsection named two. In general the third condition is `v_delay <= S * 3600 / T_grief`, equivalently `S >= v_delay * T_grief / 3600`: the grief stops paying when the delay price is at or below one disputed write's destroyed value spread over the grief window in seconds, and the model prints that bound for the fixture's own numbers. The rules also pull against each other at a fixed bond: the fixture's bond admits 5.9016 receipts an hour at a liability of 10 and 1.1803 at the `p = 0.5` deterrence floor's 80, so meeting deterrence costs 80.0% of the throughput the fixture was priced for, and nothing at all at 160 (`p = 0.25`), where one receipt's `L + k*watch` already exceeds the bond. The fixture's liability of ten is not a point where both rules hold at all — deterrence needs it at or above the bond divided by `p` — and carrying the fixture's throughput at the deterrence floor takes a bond of 170, seven tenths larger. What binds honest watching is the bond, not its yield: the whole bond's capital costs 0.1386 dollars an hour at 5% a year and 0.5543 at 20%, while one drawn receipt pays 242.79, so one draw covers between 438 and 1,752 hours of it; the receipt rate that merely pays that capital at 20% is 7.61e-04 an hour against 1.1803 of admitted capacity. A seat that cannot be drawn is idle for want of selection, not for want of margin.

What a deployment writes down is `p` it will stand behind, the `L` its escrow rules produce, `k`, `watchW` the final-time bound, the price it sets on a stalled hour, and the inequalities those bounds imply. Tiers 1 and 2 are outside both, as in 5.9: neither receipt can be challenged; their protection is evidence, not the game, and Section 10 counts the gap.

**Erratum (r63 edition).** The r62 edition printed the two-clock integral as the rate a deployment may plan for, and compared the deterrence floor against it. That integral lets a booking's own reservation share capital already held; the admission rule binds below it, at 5.9016 receipts an hour at 300 seconds, 4.9263 at 1,000 and 3.3333 at an hour (0.0417 at the cap), and the `p = 0.5` floor's 80 carries 1.1803. The bounds above state both.

<!-- DRAFT 2026-11-11T19:13Z (lead). Sources at the time of writing:
- `v20-design/research-v21/SPEC-V21-DRAFT.md` 5ec0fbb7…
- `v20-design/research-v21/O8-BOUND-DERIVATION.md` 24d1528a…
- `v20-design/research-v22/SEAT-POOL-NOTE.md` 5bd2555c…
- `v20-design/research-v22/SPEC-V22-SEAT-POOL.md` 305e8fe9…
- `v20-design/research-v22/SPEC-V22-ZOMBIE-SLOTS.md` f99ac333…
- `v20-design/research-v22/BEACON-V22-DESIGN.md` 0d27b0ea…
- `v20-design/research-v22/PRIVATE-DRAW-NOTE.md` 97a7edbf…
Status words: **built** = in the contracts with tests; **designed** = text and checks, no code. Citation keys are those of
Section 9's reference list; each is checked in `sources/RELATED-SOURCES.md` (URL, how read, verbatim quote). -->

## 6. Who checks: assigned watchers

A dispute game protects nobody unless someone plays it. Up to v20, anyone could open a claim against a tier-3 receipt
during its finality window, but only the requester the hub recorded was paid when a claim won. An independent party that
found a fault got back the `2B` it had put up and nothing more, and paid its own gas. A requester that did not check, and
hired nobody who did, had no protection from the liability. A false receipt nobody won a claim against in time became
VALID, and its attester was paid. This is the verifier's dilemma [LTKS15], which optimistic systems inherit:
checking costs something and, when everyone checks, finds nothing. v21 adds to every receipt challengers drawn after
it settles and paid only for claims they win. v22 makes silencing those challengers more expensive at no extra capital.

### 6.1 The mechanism (v21, built)

A deployment may name a `WatcherRegistry` and fix five terms. With no registry, every rule of Sections 4 and 5 is
unchanged.

| Term | Meaning | Constraint the dispute contract's constructor enforces |
|---|---|---|
| `k` | watch seats per receipt | 1 to 3 |
| `W` | bounty per seat, reserved from the attester's bond | `0 < W`, `k * W` within the amount cap |
| `δ` | draw delay, in blocks | `δ >= 2` |
| `blockSeconds` | an upper bound on the block time | nonzero |
| `commitWindow` | commitment window, in seconds | nonzero; `minChallengeWindow`, the floor on every request's finality window, must exceed `(δ + 256) * blockSeconds + commitWindow` |

Watchers bond the payment token in the registry. Stake is kept in a checkpointed sum tree, so a receipt's draw weighs
the stake bonded, and not asked out, as of the end of the block the receipt settled in. An unbond request removes the
weight from every later snapshot but not from that one. So that a watcher who asks out after the snapshot is still
bonded when the draw runs, a deployment should set the registry's unbonding period above the longest time from
settlement to the last legal draw. Under v21 that is the draw window, `(δ + 256) * blockSeconds`, plus whatever missed
slots add (below). Under v22 every draw is refused after `T_c - C_min` (below), on the late path and in the VRF
variant too (Section 6.2), so the bound is `(δ + 256) * blockSeconds + commitWindow - C_min`. The constructor checks
only that the period is nonzero, and a watcher that has withdrawn by the draw is still seated, with no bond behind its
seat. When a receipt settles, the dispute
contract reserves `W` for each of its `k` seats, each under its own reservation id, on top of the receipt's liability
`L`. A receipt therefore needs `L + k * W` of the attester's free stake.

After block `settleBlock + δ`, and within the 256 blocks after it, anyone may call `draw` with that block's RLP header.
The registry checks the header against `blockhash` and takes its `prevRandao` field (EIP-4399) as the beacon. Its
parser walks the header only as far as that field, field 13. Given two recorded Sepolia headers, one in the 21-field
layout that mainnet uses today and one carrying the two fields the Glamsterdam upgrade appends, `draw` takes each
block's recorded `prevRandao` (the artifact bundle's `hdr/`). It fills the seats by stake-weighted sampling without
replacement, redrawing a watcher already seated at most 16 times; a seat still empty after that stays empty. A drawn
watcher cannot withdraw before the receipt's final time `T*`. A drawn seat must learn that it was drawn: the notification layer is outside the model above and is not priced in `k * W`; Section 10 carries it as an open item. A receipt whose draw nobody calls in that window keeps
no seats; its requester's protection is unchanged.

A seat that checks the receipt and finds a fault seals a commitment before
`T_c = settledAt + (δ + 256) * blockSeconds + commitWindow`. The commitment covers its own trace root and that root's leaf at an
index the beacon chose (no leaf when the trace has one step). **No claim of any kind opens before `T_c`, the
requester's included.** Until then no root, path or intermediate state is on chain to copy, and after it the
commitments are closed. A drawn seat, and nobody else, may still open a claim on a receipt that another claim has
already made INVALID. Without that exception a liar could shut the seats out by having an alias win a claim at `T_c`.
Once a seat's own claim is won, anyone may call `claimSeat` before `T*`. It opens the commitment and checks that the
claim's root holds the committed state at the seat's index. It then discharges that seat's `W` from the attester's bond
to the seat, once per seat. The payout is kept out of the claim's settlement, so nobody can void a seat's bounty by
settling first. A claim won because the defence did not move pays `W` like one won on a step; otherwise a liar could
strip every seat by staying absent. The price is that a censor who keeps an honest defence off the chain (Section 5.4)
can cost its attester `L + k * W`, not only `L`.

Closing or finalising a receipt releases only `L`, so even a VALID receipt keeps `k * W` reserved until someone calls
`closeWatch`, at or after `T*`, which ends every seat reservation still held. Under v21 no `W` moves at or after
`T*` (v22's pool moves the unpaid reservations in `closeWatch`, Section 6.4), and `settle` never touches a seat's
reservation, so `closeWatch` and a late `settle` never touch the same reservation.

The checkpoint proves only that the leaf is in the seat's own root, not that the seat computed anything. Its one job is
to stop a seat from reusing a root it did not build: a copier that waits for an honest claim and then claims the same
fault cannot have sealed a matching commitment before `T_c`.

**Missed slots.** `T_c` is set in seconds, but the draw window is counted in blocks. Each missed slot therefore moves the
last legal draw `blockSeconds` later in wall time. A draw in the window's last block after `m` missed slots leaves
the seats `commitWindow - m * blockSeconds` to commit, and nothing once `m * blockSeconds >= commitWindow`, because
`commit` refuses from `T_c` on. A liar that runs validators can add missed slots by skipping its own proposals, and
anyone may wait to draw until the window's end. Under v21 the seats of such a receipt are drawn but cannot act, so the
receipt is in effect unwatched. A draw in the block right after `settleBlock + δ` leaves the seats at least
`commitWindow` unless more than 255 slots were missed before it, whatever happens later, so anyone who wants the
receipt watched can draw early. v22's fail-closed rule (**built**, slice S5; Section 10) makes `draw` refuse once less
than `C_min` of the commitment phase is left. The watch then stays incomplete, and the receipt cannot become VALID:
missed slots cost availability, not safety.

### 6.2 The beacon

`prevRandao` is the beacon chain's RANDAO mix after the previous block. Consensus fixes it, so a block's builder cannot
choose it, as it could choose the block's hash. Each beacon proposer before the draw block can only propose or skip, one
bit of influence each (EIP-4399, Security Considerations). With `δ >= 2`, at least one proposer's reveal falls after
the stake snapshot. So an attester cannot know the beacon when it committed its trace or when the snapshot was fixed,
unless it held every proposer from `settleBlock` to the block before the draw block. Proposers are known in advance
(Fulu fixes them up to two epochs ahead), so a liar that runs validators can time its settlement just before a run of
its own slots: `δ >= 2` is only the constructor's floor. A deployment should follow EIP-4399's advice of at least four
epochs of lookahead, `δ >= 4 * 32` blocks, which moves `T_c` about 25 minutes later. A liar that controls the last `c`
proposers chooses among at most `2^c` beacons (`s` is its share of watcher stake, summed over every address it
controls: the contract cannot tell entities apart, so no per-address cap bounds `s`). If each of them seats watchers
independently, as a random beacon would, its capture probability `s^k` becomes at most `1 - (1 - s^k)^(2^c)`; without
that assumption, only the union bound `2^c * s^k` holds.

This beacon exists on Ethereum L1 only:
- On an OP Stack chain, an L2 block's `prev_randao` is that of its L1 origin. The sequencer advances the origin by at
  most one L1 block per L2 block, within its drift window, and every candidate's value is public on L1 before it does.
- On Arbitrum, the header field packs the send count and the L1 block number.

The contract cannot tell: its zero check (`NoBeacon`) does not detect a rollup. Turning watchers on only on L1 is a
deployment rule.

v22 (**built**, slice S4) keeps the header-proved `prevRandao` on L1. When the block is older than 256, it
authenticates the block hash through the EIP-2935 history contract, which extends the draw's reach from 51.2 minutes
to about 27.3 hours.
That reach is provability only. A draw helps only while its seats can still commit, before `T_c` (and, under v22's
fail-closed rule, before `T_c - C_min`), so the history contract is a liveness margin for a late draw, not a longer
watch. That contract is accepted only if its code hash matches the EIP's runtime: a history source that answered with
a hash of the caller's choice would let the caller supply any header. On rollups v22 requires a VRF variant, and on
chains with neither, watchers stay off. The VRF operator sees each word before it fulfils the request, so it could
re-roll a word by withholding it if the receipt could ask again. The variant therefore makes one request per receipt,
at settlement.
For the same reason its stake snapshot must use the rollup's own block height: Arbitrum's `block.number` is the parent
chain's, shared by many L2 blocks, so a snapshot keyed to it would still take stake bonded after settlement, when the
operator may already know the word.
A word that does not arrive by the draw's deadline leaves the receipt with no seats, for good. Anyone may still
challenge it after `T_c`, as in v20, but under v22's fail-closed rule its watch is incomplete: unless a claim wins
first, it ends INDETERMINATE at `T*`, never VALID. Withholding never buys a second draw, but it is selective: the
operator sees the word, so it can withhold exactly when the draw would seat an honest watcher on a false receipt.
Section 6.3's two claims rest on different assumptions here.
- **Paid lies.** That the draw seats only the liar's watchers with probability at most `x` (the term of Section 6.3's
  bound that the beacon controls) needs three things: the operator does not grind the word with the sequencer, the
  stake snapshot predates the word (hence the rollup's own block height), and each receipt makes one request.
  Withholding a word, or draining the registry's subscription so that no word comes, is the incomplete watch of
  Section 10 and ends the same way.
- **The equilibrium** also needs the operator not to withhold selectively. A colluding operator turns a lie the seats
  would catch into an unpaid one. Split what a lie gains into `G_v`, which accrues only if the receipt is paid, and
  `G_a`, which accrues when a consumer acts at settlement and survives INDETERMINATE. Let `F` be the honest attester's
  net margin on the receipt: its fee minus its cost of computing the result. Against such an operator no seat catches
  a lie, so the liar never loses `L_c`; when the word is withheld it forgoes only `F`. Lying then stops paying at
  `r = 0` exactly when `x G_v + G_a < (1 - x) F`. Once `G_a >= (1 - x) F`, the seats deter nothing.
- **On L1** the header beacon cannot be withheld, but it is public. A liar that can censor every `draw` until `draw`
  refuses gets the same costly abort. The refusal comes at the earlier of the block bound and `T_c - C_min`, and
  missed slots bring the second closer (Section 6.7).
- **The consumer rule** of Section 5.6 protects against the abort in both cases: a withheld word or a censored draw
  never yields VALID. It does not restore the equilibrium, so it does not bound how often a lie with a complete watch
  passes once the operator withholds selectively.

### 6.3 What paying the seats buys (v21)

The claim is an equilibrium bound for a one-shot receipt with risk-neutral seats, not a guarantee. It assumes that the
draw is independent of whether the receipt is false, that the liar holds each seat with probability at most `s`
independently (so `s^k` bounds its chance of holding all `k`), that the liar's own seats never challenge it, that a
seat that checked gets its commitment, its moves and its `claimSeat` included by their deadlines and wins its claim
in time, and that the requester challenges with probability `r`, independently of the seats. A receipt's request id
and trace are fixed at settlement, before its beacon exists, so a liar cannot retry one lie's draw under another id
without settling another receipt, with its own liability; each such retry is a one-shot receipt of its own, to which
the bound applies.

The bound also presumes that inclusion is not auctioned. If a seat must pay a priority fee `f` to have its claim included, its per-seat individual rationality becomes `W >= c_w + c_d + f`, and Lee, Nguyen and Lee's scale-free deposit condition sizes `L_c` against the registered seat count, not only the drawn `k` [LNL25].

The model imposes no human-in-the-loop duty: a seat is an automated process. If a deployment adds human approval, the checking cost `c_w` and the bribe price of Section 6.4 no longer describe it, and an approval event is not evidence that a human attended to the step [BVWZ+26].

The model's terms:

| Symbol | Meaning |
|---|---|
| `s` | the liar's share of watcher stake, over every address it controls |
| `r` | the probability that the requester challenges |
| `G` | what a lie gains if unchallenged |
| `L_c` | what the liar loses when caught: a model input, at least `L` for an attester acting alone, at least `K` for a coalition that includes the requester (which recovers `I + R`) |
| `λ = L_c / (G + L_c)` | |
| `c_w` | a seat's cost of checking |
| `c_d` | a seat's cost of a dispute |
| `ℓ` | the probability that a seat that did not check can still claim, through an off-chain leak |

**Proposition (v21; lead-derived, script-checked, not machine-proved).** Let `s < 1` and `ℓ < 1`, and let checking pay
a seat when every lie is caught: `π* = c_w / ((1 - ℓ) * (W - c_d)) < 1`, which needs `W > c_d`. Write `x = s^k` for an
unbiased beacon, and `x = 1 - (1 - s^k)^(2^c)` when the liar controls the last `c` proposers and each of its choices
seats watchers independently (Section 6.2).
- If `(1 - r) * x < λ`, the attester lies at a rate of at most `π*`, whatever `k`, `s`, `r`, `G` or `L` is: not at
  all where the requester's own check deters (`1 - r < λ`), at `π*` where it does not (`1 - r > λ`). The lying rate
  and the chance that a lie goes unchallenged are the same in every equilibrium, except on the boundary `1 - r = λ`
  between those two, where every lying rate up to `π*` is an equilibrium. Where the seats deter and `k >= 2`, how
  they split the checking is not unique, though exactly one equilibrium has every seat checking equally often
  (PQ-0346).
- If `(1 - r) * x > λ`, lying pays even when every honest seat checks, and nothing is bounded.

**Corollary.** If the requester is the only source of leaks (so `ℓ <= r`), lies go unchallenged at a rate of at most
`c_w / (W - c_d)` in the first case, and also when `π* >= 1` (where no seat checks if `π* > 1`). When the liar's loss
`L_c` is fixed, the unchallenged rate is exactly `π* * λ` where the seats deter and the requester alone does not
(`(1 - r) * x < λ < 1 - r`), zero where the requester's own check deters (`1 - r < λ`), and any value up to `π* * λ`
on the boundary `1 - r = λ` (PQ-0346).

So `k` and `W` must make the first condition hold for any stake share and any proposer control a liar can plausibly
buy. The all-roles coalition (attester, requester and seats in one hand) still loses the burned penalty `K`: `W` is not
carved out of `L`, and a coalition's own seats' `W` comes back to it.

**A gain realised at settlement (v22).** The model counts a lie's gain `G` only when the lie goes unchallenged. That
is right for a consumer that waits for `isFinal`, because a won claim stops it acting; `G` is what Section 6.2 calls
`G_v`. A gain `G_a` realised when a consumer acts at settlement is not undone by a won claim. Take the consumer to be
the requester: when it challenges (probability `r`), it has checked and does not act on the lie; otherwise it acts at
settlement. Then, if every honest seat drawn checks, the liar's expected gain is
`(1 - r)(x G + G_a) - (1 - (1 - r) x) L_c` (lead-derived; checked in exact arithmetic by `ga_general_check.py` in the
bundle's `v22-s5/`). So the seats multiply the liability's reach only for gains that need the receipt to stand. With
`p = (1 - r) x`, full checking makes such a lie unprofitable only for a gain below `L_c (1 - p) / p`, and a lie for a
gain realised at settlement only below `L_c (1 - p) / (1 - r)`; above these, lying pays even when every honest seat checks.
This is why Section 5.6 advises waiting for `isFinal`.

The proof and its cases are in the release's `design-v21/D14-BOUND-DERIVATION.md`. Three scripts beside it check, in
exact arithmetic, the equilibrium's algebra (`o8_bound_check.py`), the idealised draw without replacement
(`o8_draw_check.py`), and the draw as built, with its capped redraw, together with the beacon-bias bound
(`o8_bias_check.py`).

### 6.4 Bribery, and the pooled seat bounty (v22, built)

Seats are public once drawn, so a liar can pay them to stay silent. To silence every honest seat, the briber must pay
each one at least what that seat earns by deviating alone while the others stay silent. Under v21 that is
`W - c_d - c_w` per seat, so the bribe is `k * (W - c_d - c_w)`. These are one-shot prices. A seat that expects
further payments from the same liar, or is paid in something other than tokens, gives those up by deviating, so in
repeated play it may accept less; we do not bound that.

v22 changes one function. At `T*`, if `n_paid >= 1` seats were paid, `closeWatch` discharges every unpaid seat's reservation
and shares it equally among the paid seats. The remainder of the integer division goes back to the attester. Each
winner then ends with `floor(k * W / n_paid)`, between `W` and `k * W`. The equilibrium formulas below treat that
share as divisible, which is exact when `n_paid` divides `k * W`; otherwise a winner's share is up to one token
unit less (PQ-0346). If `n_paid = 0`, every reservation is released, as in v21. The
capital reserved is unchanged, `k * W`, and it is paid out only on a false receipt that at least one seat won.

Against a liar holding `a` of the seats, the pool has three effects (exact checks in `seat_pool_check.py`):
- **No winner gets less than v21's `W`.** With `h` honest winners and `a` aliases, a winner gets
  `k * W / (h + a) >= W`, since `h + a <= k`.
- **A liar caught by seats loses at least as much as under v21:** `h * k * W / (h + a) >= h * W`.
- **The bribe to silence every honest seat rises** to `(k - a) * (k * W / (1 + a) - c_d - c_w)`. This drops v21's
  assumption that the liar's seats never challenge: under the pool its `a` alias seats, which can seal valid
  commitments too, claim beside a lone deviator and take shares of the pool. If they stayed silent the deviator would
  get `k * W` and the bribe would be higher, so claiming is the liar's cheaper choice. With no aliases the bribe is
  `k * (k * W - c_d - c_w)`, so the same capital buys about `k` times the resistance. That comparison is one-shot and assumes a static bribe budget; a budget that scales with the value at stake, or repeated play, lowers the price (Section 10). At `W = 10`, `c_d + c_w = 1`,
  `k = 3` the bribe is 87 against v21's 27; with one alias, 28 against 18 (58 if the alias stayed silent). With
  `a = k - 1` only one honest seat remains, its share is `W`, and the two rules coincide.

**The equilibrium under the pool.** A seat's pay now depends on how many others win, so the threshold must be
re-derived. With `k` honest seats and no leaks, a checking seat expects `f(q) = W * (1 - (1 - q)^k) / q` when the
others challenge with probability `q`; `f` falls from `k * W` at `q = 0` to `W` at `q = 1`. Suppose `c_w > 0`,
`W > c_d + c_w`, and an unchecked lie pays the liar. Then the symmetric equilibrium is unique: the liar's gain falls
strictly in `q`, so it must be indifferent at one root `q̂`, and the seats must then be indifferent too (a short proof,
`SEAT-POOL-NOTE.md` §3a in the bundle's `v22-design/`). Its lying rate `c_w / (f(q̂) - c_d)` is strictly below v21's
bound for `k >= 2`, and the corollary on unchallenged lies still holds. A 61 × 61 grid scan over 144 parameter points,
run as a check, finds no other symmetric equilibrium. The proof and the scan leave out the branch
in which `q̂` is so high that checking pays even at `π = 1`; there the liar lies always and seats are indifferent. For
asymmetric profiles, a winner's share `k * W / (1 + N)` with `N <= k - 1` other winners always lies in `[W, k * W]`,
so v21's bound still holds, though uniqueness is not claimed.

**A new regime.** The pool also opens one. When `W < c_d + c_w < k * W`, v21's seats never check, but under the pool
checking can still be an equilibrium. At `W = 10`, `c_d = 1`, `c_w = 12`, `k = 3`, `r = 1/4`, `L = 5` and `G = 112.5`
(chosen so that seats check at `q̂ = 1/3`), the liar lies at `π̂ = 108/181`, and lies go unchallenged at
`24/181 ≈ 0.1326`, against v21's `1 - r = 0.75`. The example is `seat_pool_eq_check.py`'s E5.

**Two side effects, one helpful.**
- A paid seat now gains when another seat's payout misses `T*`, since its share rises from `floor(k * W / n_paid)` to
  `floor(k * W / (n_paid - 1))`. Delaying another party's transaction on L1 needs a builder or censorship, which the model already
  leaves open. We record the motive and do not bound it.
- Leaking a fault now costs the leaker, since every seat it tips off takes a share of its pay. That pushes `ℓ` down.
  TrueBit made the same observation about its jackpots [TR17, §5.3].

**Build.** The pool is built on the v22 contracts with six new tests. Against the v21 payout rule, the four tests whose
behaviour it changes fail first, and the two controls pass. The full suite of the v22 tree as it stood for this slice passes: 474 tests, including the size test (Section 7.1 counts the release's).
To fit EIP-170's 24,576-byte limit, v22 replaces six getters that only repeat constructor arguments with one
constructor event. In the L6 seat-pool slice, that leaves `ReceiptDispute` at 24,438 bytes. Section 7.3 reports the release build. Removing the getters changes no runtime path, and the pool changes
only `closeWatch`, which no row of Section 7.3 measures, so the recorded gas stands. In a booked band on the v22 tree as it stood for this slice, the tests kill all nine of the pool's mutation rows.
The v22 tree as pinned for that run, its full suite's output and the mutation receipt are in the artifact bundle's
`v22/` (Appendix B).

### 6.5 Registry hygiene: recycled slots (v22, built)

v21's registry never frees a watcher slot. 65,536 addresses that each deposit and withdraw any amount fill it for the
cost of gas alone, after which nobody new can register. v22 adds two mechanisms:
- **A minimum first bond.** A deposit that would start a bond from zero is refused below the minimum: the first, and
  one made while the whole bond is asked out and its slot is still held. An unbond may leave zero or at least the
  minimum.
- **Slot recycling.** A full exit frees the slot, and the next newcomer takes it, last in, first out.

A slot's checkpoints are never reset, and each slot keeps a history of its occupants. A receipt's draw therefore
seats the leaf's holder as of the block the receipt settled in, never a newcomer who took the slot later.

Occupying every slot now locks `65,536 × minFirstBond` for as long as the slots are held. The parameter rule is
`minFirstBond >= B_deny / 65,536`, where `B_deny` is the capital a deployment requires of anyone who would deny
registration. The minimum does not stop a small holder from being drawn at its small weight.

The seven new properties are tested. All twelve mutation rows of the pre-check are killed, and
the same twelve are killed again in a booked band on the v22 tree.

### 6.6 A private draw (v22, designed and parked)

A public draw names its seats, and the named seats are what a briber pays. A private draw, with per-watcher VRF
sortition or seed hash chains [GHMVZ17], removes the target: nobody
knows who holds a seat until it commits. We did not adopt it, for three reasons:
- **Silence is costly to police.** A silent eligible holder looks like an ineligible one until someone challenges it.
  An ECVRF's output is unique for a given key and input, even when the key was generated maliciously [RFC9381, §7.1.1],
  so a challenged watcher has exactly one proof to publish, and that proof settles whether it was eligible. But no list
  names the holders, so finding the silent ones takes a challenge per registered watcher. A silence fine can only work
  by sampling, with a fine large enough that the sampling probability times it exceeds `W` plus the challenge cost.
- **A zero-knowledge proof of eligibility lets a holder prove its seat to a briber.** That defeats any silence fine.
  Resisting willing holders needs receipt-freeness, which we do not have.
- **The pool loses its floor.** The number of eligible holders `S` is random. Keeping v21's guarantee of `k = 3` seats
  except with probability `ε = 10^-6` needs mean `τ ≈ 20` (the smallest `τ` whose Chernoff bound gives
  `P[S <= k - 1] <= ε`), and then `S` reaches `m = 49` with probability up to `10^-6`. A pool split among more than
  `k` winners pays each less than `W`, and when validators share a fixed reward, the equilibrium rate of false
  assertions rises with their number [MF23, Prop. 2]. Keeping a per-holder `W` instead would reserve up to `m * W`.

Neither reward model makes the private draw dominate the public draw with a pool.

### 6.7 What the money path costs, measured (v22, measured 2026-12-01)

The registry's money path is measured twice: every call as its own transaction in an isolated EVM, and the whole
join-and-handover cycle on a live local chain.

In whole transactions, so with the 21,000 base and calldata included and cold access charged, an address that has
never registered joins in one call for 1,213,482 gas, and a second address that takes a freed slot joins for
1,188,259. A top-up costs 1,013,672. The tier-3 request costs 362,914 and the settle that opens the watch
1,164,903. The draw costs 534,076. Each seat's commitment costs 31,442 of execution, and its whole-transaction
total differs only by the calldata of its index word: 53,646 for seat 0 and 53,658 for the other two. Closing the
watch at `T*` pays every seat for 54,206. A full exit costs 1,028,731 to unbond the 1,000 bond and 151,532 to
withdraw after the delay.

The slot is reused rather than leaked: `freeSlotCount()` reads 0 before the exit's withdraw, 1 after it and 0 after
the handover, and the registry's high-water count reads 5 before and 5 after, so a departure frees a seat and the
next arrival takes it without growing the register.

The same path on a live chain, measured end to end.

On a throwaway chain started by bench/live_join.py (anvil 1.5.1, deploy block 12; the contracts this edition pins,
`WatcherRegistry` b076afb7 among them), the join-and-handover cycle ran
cleanly: each fresh key entered by permissionless mint+approve+deposit, the deposit call (1,000 wei of test token)
costing 1,179,318 gas at best and 1,443,491 at worst across the eight joins, which land three blocks apart. The
tier-3 opening request succeeded (block 45). A full handover — requestUnbond, the bond delay, then withdraw —
freed slot 1 (occupant → 0x0, bondOf 0), and the ninth key's deposit reused that same slot. The draw is honest
about what it cannot do: it reverted UnknownWatch, since no receipt settles yet, and a direct open from a key
reverted NotDisputes, since only the dispute contract may open the watch. The harness prints a wall-clock
round-trip per transaction; those are subprocess times, not block times.

What the watch does not claim is listed with the paper's other open items (Section 10).

<!-- TEMPLATE r22 (lead, 2026-11-15; from r21's template by the draft r22/paper-drafts/07-10-indep.draft.md). Every number
below is a double-brace key filled by `r22/s7/s7_numbers_r22.py` from the release tree's own records, or a typed count
with a check_numbers row. Three keys in sections 7 and 10 are written by hand, not by the script: release_snapshot
(from the r22 site plan, never guessed), indep_failed_summary (from the failure classification) and spec_gaps_more
(from INDEP-SURVIVORS.md). The script refuses any key it cannot fill
(s7_numbers_r22 L31, L548), so a render refuses while any is unwritten. indep_outside is filled by s7_numbers_r22
b99005ae (L411; Security ACCEPT_SOURCE 2026-11-15, after its 08:02:51Z clock read), the count of INDEP-SUITE rows
whose read column is not `none`. Render: python3 s7_numbers_r22.py <tree> --mut <series receipt> --own <RECEIPT-own.json> --mut-indep <indep
receipt> --indep22 --conf --cprime <C′ results> --c2 <C″ results> --aprime <result.json> <RESULTS-A-PRIME.md> --render
sections/07-evidence.tmpl.md sections/07-evidence.md (--draft marks missing keys pending). r69: the paragraph on the
run no longer uses indep_failed_summary; indep_now_passed, indep_now_total and indep_now_suites are read by
s7_numbers_r22.py from VERIFICATION.md's sentence on the suite's run against the release's own contracts. -->

## 7. Evidence

The contract figures in this section (tests, mutation, size and gas) are measured on the release tree (snapshot
r22), whose files and hashes are listed in its `VERIFICATION.md`. **[measured]** The three experiments (C′, C″ and A′)
were preregistered and run on lab hosts. Their preregistrations, addenda, result data and code are not in the release
tree, and neither are the game model of Section 4.2 or the seat-pool checks of Section 6.4. They are in the paper's
artifact bundle, which also lists the few files it withholds and why (Appendix B). We report what was measured, how,
and what it does not show.

### 7.1 Tests

The contract suite passes 689 tests in 77 suites with 0 failures. A second
set of suites was written blind. We cut v22's rule list (`SPEC-RULES.md`) into 25 slices, one per group
of rules, and gave each slice to a model with only those rules, the contracts' declarations and the shared test
fixture, and told it not to read the contracts. Each file names the rule behind every expectation. We read every
writer's tool calls: none opened the source of the contracts under test, and the writers of 10 files
read something outside their packet, which `design-v22/INDEP-SUITE.md` names file by file. Each writer's system prompt
also carried long-term memory text that our agent harness injects, which no tool call shows, so this establishes that
no writer read the contracts, not that none knew anything about them. 25 files with
300 tests came back. Beside them, v22 keeps r21's independent suite of 45 tests. It was
written from the v15 rule list, its blindness was not verified, and r21 edited two of its assertions to the v16 rule text
after the review proved them wrong, so those two are not independent.
`INDEP-SUITE.md` lists every new file with its slice, author and sha256, and every edit made after writing;
24 files were edited, and each edit is disclosed there.

The run IS10 passed 345 of 345 tests in 31 suites, the 300 blind
tests and r21's 45, on the contracts of its day, before r40. r40 required every attester a receipt names to sign it and
raised the tier-2 signer floor, and five of those tests then failed on the release's contracts until r67 edited them:
four only in which members sign their receipts, and one, the tier-2 floor's own test, in what it expects. The rule list
did not state the new floor until r69, so that one expectation came from the code, not from the rules. r67 also added
four tests that we wrote with the code in hand, which are neither blind nor independent. Against this release's
contracts the suite passes 349 of 349 tests in 31 suites, as the
fourth edition of `design-v22/INDEP-SUITE.md` records.
We read every failure as the test's or the code's before deciding, and a test was dropped only with a written
disposition.

Passing tests show that the stated cases behave as written. **[tested]** They do not show that the cases are the right ones, which
is what the mutation run tests.

Two of these tests pin the trace check's re-entrancy lock: a payment token whose `transferFrom` re-enters `checkTrace`
during the bond pull must see `Locked` rather than the `NotHub` sender check, and a direct call from a stranger must
still see `NotHub`, so the first assertion is not vacuous. On a copy with the modifier removed the first test fails —
the four bytes it observes change from `Locked` to `NotHub` — so the guard is pinned by the suite, not only present in it.

The same day's re-read of the watcher registry found that the minimum first bond covered only a watcher's first deposit.
A watcher who joined at the minimum, asked the whole bond out, deposited one wei and then withdrew kept its slot at a
bond of one wei with the minimum recovered; 65,536 such slots reach `TooManyWatchers` and deny every new watcher any
weight. The deposit that starts a bond from zero — the first, and now also one made while the whole bond is asked out
and the slot is still held — must meet `minFirstBond`. `contracts/test/ZombieSlots.t.sol` walks the path: the dust
deposit reverts with `BondBelowMinimum` and moves no money, a whole minimum put back while the unbond is pending keeps
the slot at its floor, and a full exit frees it for a newcomer. With the check reverted to `bondOf == 0` the new test
fails on the deposit the exploit needs, and the suite still passes 689 tests in 77 suites.

Two further findings are now pinned. The unbond refusal reports the bond the caller would be left with rather than the
amount asked out — the quantity a caller can act on — and `SPEC-RULES.md` T3-16 names that quantity; the release suite
and the independent suite both assert the left-behind value, the independent one against a bond well above the minimum
and the release one at one wei below the floor. A watcher drawn into a watch is held to the watch's T*:
`requestUnbond` and `withdraw` revert `Locked` and move no money, and at T* the withdrawal goes through, the bond leaves
and the slot is freed; `contracts/test/ZombieSlots.t.sol` walks the path from the seated refusal to the freed slot. A
seat-pool suite pins the empty seat: with two of three seats filled, the empty seat's bounty joins the pool and the paid
seat takes it at `closeWatch`, and with no paid seat `closeWatch` releases every reservation, the empty one included,
before the receipt's close releases the charge. Two independent audits of the reservation ledger and of the
claim-and-close matrix found no money-path defect: every credit is atomic with the transfer behind it, and a request's
seat money is exactly the bounty of all its seats. The two notes they left — the dispute contract's escrow record
trusting its `onlyHub` caller, and a Merkle leaf separated by the seat commitment rather than by the tree — change no
money path.

### 7.2 Mutation

Every row of the mutation runner changes one rule in the contracts, for example deleting a check or moving a bound by
one, and runs the full suite against the changed code. The suite passes on the unmutated tree first, so a kill is a
test failing on the mutated code alone. A row is KILLED when some test fails. The release's series ran
r21's rows against v22's contracts. It left out the 11 rows whose code v22 moved from the dispute contract into the
watcher registry, rewrote 24 rows where v22 moved the line they change, and added 12 rows that copy r21's rows for
opening a claim onto the prefix claim's entry points. The series has 790 rows; of the rows that ran,
785 were killed by the full suite and 5 survived. One of the 785, H69, is killed by
the artifact and not by the behaviour: the released H69 receipt names only the EIP-170 size test, and the
behavioural count is 784. A kill is a finite-catalog fact — for that row, a test in the tree
fails when the rule is removed — and not a claim that the rules are necessary. Each survivor is argued at its line
in the release's verification record, and the extractor refuses a survivor the record does not name; the record now settles two of the five on the
bond's invariant — fuzzed over the release's own invariant runs, not proved — and leaves three open. Two premises carry them: one invariant over the bond's counters,
`pendingOf + reservedOf <= bondOf` after every write, so a withdrawal's cap always covers the pending amount; and one
decoding fact for the consent guard: the guard sits after the whole-payload decode of `TraceReport`, and the type's
static head alone is longer than the 65-byte tail the guard checks, so no payload the decoder accepts can reach it.
The 11 rows that left the series are mutated again at their new place among v22's own rows (below). The one of
them that survived r21's run, `D14.RD.invalid_unchecked`, is `D14.WR.invalid_unchecked` there. It also survived v22's
first mutation run on the registry. Two reviewers, each given the argument and excerpts of both contracts, checked it
line by line and named the conditions it rests on. The release's receipt names, for each range of rows, the part
receipt it came from, and each part's band log gives that band's start and end; a part that stopped early contributes only
the rows it reached, and its receipt says so.
By contract, the series' rows were: `ReceiptDispute` 175, `InferenceHub`
129, `DisputeBisection` 128, `Qvm2TraceSpec` 93, `AttesterBond`
62, `AnchorSetRegistry` 56, `QvmTraceSpec` 52,
`WatcherRegistry` 39, and 56 over the libraries, the toy verifier and an example consumer.

<!-- Sources (lead, 2026-11-15, `date -u` 06:28:12Z). 789 / 11 / 24 / 12 / 790: ROWS-v22series.py L2 "789 v21 rows - 11
skipped (split carries them) + 12 V22.PFX rows = 790 rows"; RETARGET-v21-on-s5.py, parsed with ast, not executed:
RETARGET 24 keys, SKIP 11 (all D14.RD.*), NEW_ROWS 12; APPLY-R22-REQS L61-66. check_numbers needs a row for each of 11,
24 and 12 (two digits, so its scan does not see them), against the series rows file's header and the catalog tuple
(790, 789, 754, 24, 11 retired, 12 added) that apply_r22 asserts. The 11 at their new place: ROWS-v22own.py has the 10
D14.WR.* rows and V22.WR.wrong_seat_id ("retargets D14.RD.wrong_seat_id"). "Survived v22's first run":
v22/mutband/SURVIVORS-v22.md L10-14 (the delta run on s5). "Two reviewers": the survivor review
(v22/mutband/SURVIVORS-v22.md de43db91; WrSurvRev raw 54cc7ac7, 0400) and r22/review-d14equiv/DISPOSITIONS.md
c432c057. The own run had not run when this was written, so the text does not say it survives there; the own keys
report that. If the own run kills it, rewrite this sentence and drop its EQUIV entry. -->

Beyond the series' rows, v22's own 94 rows mutate the code v22 added or moved, on the release tree:
15 for the fail-closed rule and its VRF cases, 9 for the beacon's late path and VRF
variant, 6 for the metering bound, 12 for the prefix claim, 22
for moving the seat logic into the registry (the seat pool's code moved with it, so these rows stand in for the pool's
own, and the 11 rows that left the series are among them), 12 for recycled slots and
18 for tier 3D. One of them, `D14.WR.bit_not_set`, repeats a series row's mutant under another id,
`D14.W.paid_not_marked`, and the two copies agree in every run. The contract suite kills 93 of the
94, and VERIFICATION.md argues each survivor by id.

<!-- Sources (lead, `date -u` 06:38:45Z): ROWS-v22own.py (70b38d38) group headers L4/22/34/47/54/78/91 =
15/9/12/6/22/12/18 = 94 rows; the 11 at L62-75, all in the v22/split group (L54-77). Group keys: s7_numbers_r22 L492
over OWN_GROUPS (L385). Agreement of the repeated mutant: apply_r22 DUPO (L156) with asserts L333-334 (contract suite),
L402 (blind suites), L675 (conformance). The pair is named in the text (lead, 21:12Z): own `D14.WR.bit_not_set` is
series `D14.W.paid_not_marked`, the one DUPO entry; apply_r22 L158 asserts that mapping is the only such pair. -->

The series' 790 rows and v22's own 94, against the blind suites: 462 of
884 killed (61 of the own rows). That count credits the suites with
some knowledge the rules do not give. The rules name an error only where they fix it: of the 168
errors the contracts declare, the rules name 105. The writers took the others from the declarations, and
65 expectations in 8 files check for one of them. Events are the same: of the
51 the contracts declare, the rules require 22, and 8 expectations in
5 files check for one of the others. Such an expectation tests our deployment, not the rules. So we
derived a conformance variant of the suites in which each expected unnamed error accepts any revert and each expected
unnamed event is no longer checked, and counted the rows it kills: 456. A row the variant still kills
fails some check that rests on no unnamed error or event. That is needed for the check to be one the rules state, but
not enough, since a test can still assert a value or an order the rules do not fix; the count is an upper bound on the
kills that rest on the rules alone. **[inferred]**

| Label | Rows | Meaning |
|---|---|---|
| KILLED | 456 | killed by the full blind run, and still killed once the unnamed error and event checks are relaxed |
| KILLED-UNCOVERED | 6 | killed only by a check of an error or event the rules do not name |
| SURVIVED | 422 | not killed by the blind suites |

<!-- r23 item 2. Source: the pinned join of the merged blind receipt (sha256 ceb3e1a8be24978ac4d1c797e43b2751991064433dffc8b804ad0cc57a21401f, 884 rows) with the conformance receipt (a62e12eaca6e3ecbc57d7d1273f250dfcbba3a556b9ea1bfbb2cd9c63ed51c72, 66 rows): 462 killed in the full run, 60 of the 66 still killed under the variant, 6 KILLED-UNCOVERED, 422 SURVIVED. check_numbers needs a row per count against that file at release. --> Each relaxed expectRevert has one argument, the expected error, and every relaxed expectation still evaluates its arguments, in the same order and place, so a relaxed test makes the same calls; since a bare expectRevert accepts every revert and a removed event expectation only removes a check, the variant kills a subset of what the original kills. A kill by a test the relaxation leaves unchanged stands as it is; the other 66 kills were run again against the variant in their own band, and 60 of them still fail.

<!-- PQ-0352 (ChatGPT Pro, relayed by Deploy 22:19:13Z, untrusted, checked by the lead): a kill under the variant is
row-level persistence, not proof that the failing check is a rule's; wording narrowed here, in 00-front (abstract and
contribution 6), 10-limits and the memory scope above (lead, date -u 22:24Z). -->

The survivors of the blind run are the evidence this section was built for. Each is one of four things, and
`design-v22/INDEP-SURVIVORS.md` gives each its class and reason: 51 expose a gap in the rules,
185 a rule a slice covers but no test checks, 16 are equivalent mutants, and 170
change code under rules no slice covered (`Qvm2TraceSpec`, `QvmTraceSpec`, `ToyVM` and `TreasuryGuard`).

A killed row shows that some test fails when the code under the rule changes. **[tested]** It does not show that the failing check
is the rule's, or that it checks the rule's purpose, and rows cover the rules we thought to write down. Rules nobody
listed have no systematic coverage, though a test may check one in passing.

One such gap was found while retargeting v21's rows for v22. M2 copies eleven of the game's opening guards and effects
into `openPrefix`, and its double bond into `challengePrefix`. No row was written for the copies, and the suite of that
time killed only one of the twelve v21 rows retargeted onto them, the double bond's. The eleven others are reachable
only by a direct caller of the game, never through `ReceiptDispute`, so they were a gap in testing the game as a
standalone contract, not a hole in the deployed path. Twelve tests written for the copies (`PrefixGuards.t.sol`) are
now part of the contract suite, and the twelve rows are the series' added rows above.

### 7.3 Size and gas

EIP-170 limits deployed code to 24,576 bytes. `InferenceHub` is 23,965 bytes (611
to spare), `ReceiptDispute` 23,839 and `WatcherRegistry` 20,772
(`design-v22/SIZES-V22.txt` for the build this release ships).

Gas per call (`contracts/bench/GAS-RECEIPT-T3.txt`), measured with the contract tests' toy trace specification, whose
states are 32 bytes. Each row is one transaction, except the whole-dispute rows, which
sum every transaction of the dispute: 12 at 8 steps and 20 at 120.

| Step | Gas |
|---|---|
| settle a tier-1 receipt | 453,364 |
| settle a tier-2 receipt (floor `(n + f) / 2 + 1` signers, every one named in the bitmap) | 471,281 |
| settle a tier-3 receipt (trace leaf checked and published, `L` reserved, charge held) | 809,918 |
| open a challenge against a lying receipt (receipt, leaf, both bonds), 8 steps | 659,867 |
| a whole dispute, lying receipt, 8 steps | 1,558,043 |
| a whole dispute, lying receipt, 120 steps | 2,072,793 |
| a whole dispute, lying challenger, 8 steps | 1,493,659 |

A dispute's cost grows with its number of rounds, `ceil(log2(steps))`, and each round costs about the same: both
reveals of a round took 132,482 gas on
average at 8 steps (3 rounds) and
133,741 at 120
(7 rounds), while the calldata of the whole dispute grows
from 45,420 to
102,376 gas. A QVM v2 state reaches 4,037
bytes, so a real model's rounds cost more (Section 4.4). Every receipt pays for settlement. Only a disputed one pays
for the game.

**Erratum (2 December 2026).** The r57 edition printed pre-re-record figures in this table: 1,557,211 for the
8-step dispute and 2,071,831 for the 120-step one, where the bench receipt then said 1,557,229 and 2,071,979. Those rows
were rendered before the receipt was re-recorded, and no gate could see it because they are filled from the
receipt's keys. The rows above state the receipt's values.

### 7.4 One real model under the game (C′)

C′ asked whether a real model can be put under the game at all. A BERT-tiny prompt-injection classifier was
converted to the integer semantics of Section 3 and compiled to one QVM v2 image, which runs 3,040,522 steps per
input. Four gates were registered before any run (`PREREG-C-PRIME.md`). They were checked on the
1,000-input held-out set H, read once, and for exactness on H together with the edge set E.
- **G0: the source model keeps its published operating point on H.** Holds. It blocks 7 of
  520 benign inputs (1.35%) and catches 452 of 480 injections
  (94.2%).
- **G1: the integer model's accuracy stays within the registered margin of the source's.** Holds. The gate required
  accuracy at most one point below the source's on H. Accuracy is 96.6% against
  96.5%. The discordant pairs split 10 to 9
  (exact McNemar p = 1.0, reported as description, as registered: it does not show the two models
  equivalent). The false-positive rate rises from 1.35% to
  3.08%. Every disagreement blocks where the source passes, so the integer model's score sits slightly
  higher near the threshold, which was calibrated on other data. A deployment that needs the source's rate must
  recalibrate on a fresh split, not on H.
- **G2: the engine computes exactly what the reference computes.** Holds. 1,038 of the
  1,038 inputs of H ∪ E match, with 0 traps and 0 faults.
  12 inputs were also run with the trace committed, and all of them match.
- **G3: the engine is fast enough.** Fails. The bar is 10 times native at p95.
  - Run without a trace: 14.48 s at p95 over the first 50 inputs of H, against
    2.85 ms native over all 1,000. That is 5,081 times native.
  - Run with the trace committed: 180 s at p95 over 5 inputs, or
    63,160 times native, with a peak of 12.8 GiB.

  These runs shared a host and ran under a memory cap; `RESULTS-C-PRIME.md` discloses both. The run without a trace
  alone misses the bar by a factor of 508.

C′ therefore shows two things. Exactness holds at the scale of a real model. **[measured]** The reference interpreter cannot be the
executor that an attester or a challenger runs, so the question becomes whether a native executor of the same integer
semantics can be (Section 7.5).

### 7.5 A native executor of the same integers (C″)

C″ asked whether a receipt for C′'s classifier can be issued at near-native cost when nobody challenges it. This is
tier 3D (Section 3.3): the receipt carries the exact integer output, computed natively, and commits to the input and
the output. The trace root is built only if someone challenges. The native executor is a Rust port of the
reference interpreter (X1). R1 is X1 followed by the steps an attester takes before it answers: the input digest, the
request id, the output commitment and one signature. R1 does not produce the rest of tier 3D's trace leaf. Its step
count is the compiled program's constant and needs no computing, but the final-state hash covers the interpreter's whole
last state, not only the output, and C″ did not measure computing it natively. A 3D receipt certifies its output, not
the path of the execution that
produced it (Section 3.3). **[design]** Three gates were registered before any timing
(`PREREG-C2-DRAFT.md`, frozen by its first addendum):
- **D1, exactness.** X1's output equals the reference's on all 1,038 inputs of H ∪ E, TRAP for TRAP.
- **D2, latency.** R1's 95th-percentile latency is at most ten times N0's. N0 is the publisher's int8 ONNX model under
  onnxruntime. The two are timed interleaved on the same inputs, by one clock in the driver: around the in-process
  onnxruntime call for N0, and around one request to a long-lived R1 server and its answer for R1. R1's clock
  therefore covers everything N0's does, plus a pipe round trip.
- **D3, memory.** R1's peak resident memory is at most 512 MiB.

A gate is read only from its result file, as the second addendum fixed before the band.

On all 1,038 inputs of H ∪ E, the native executor's output equals the reference interpreter's, TRAP for TRAP: 0 mismatches and 0 receipt errors (gate D1). Over 3,000 interleaved timings per profile on H, R1's 95th-percentile latency was 5.85 ms against 2.12 ms for N0, the publisher's int8 ONNX model under onnxruntime: a ratio of 2.76 (bootstrap 95% interval 2.73–2.79), within the bar of 10 (gate D2). R1's timed call contains N0's plus a pipe round trip; R1's own time from token ids to a signed answer had a p95 of 5.73 ms. None of the 1,000 inputs of H traps in the reference, so every timed R1 call includes its digests and signature. Sampled when the timing started and ended and once per round, the one-minute load average stayed between 2.64 and 3.09; the ratio was measured at that load only. The R1 server's peak resident memory was 62.9 MiB (bar 512 MiB, gate D3). For this model on this host, then, an unchallenged receipt costs 2.76 times native latency at the 95th percentile once the R1 server runs (starting it took 107 ms, once), and the challenged path's local cost is measured (Section 7.4). The dispute's deadlines and gas under load (D4, D5) are not yet measured, so we do not claim a bounded dispute.

The sentences above are generated from the gate files by wording fixed before the band. Two were corrected after the
paper's review read them, and no verdict changed: the load sentence said the ratio holds for the load measured, where
the record shows only that it was measured there, and the closing sentence called an unchallenged receipt cheap without
giving its ratio or the server's start-up cost.

C″ does not re-measure the challenged path. Building the trace root took 180 s at p95 over
5 inputs, with a peak of 12.8 GiB (Section 7.4), and only a challenge pays it.

**The clock, from those numbers (D4, D5).** Neither gate was run as a live game, but both are now bounded by measured
inputs. C′'s trace is 3,040,522 steps, and a game needs 22 rounds: 1,410 s of game clock at the contracts' default
60/30/30 and 13,800 s at the 300-second clock the economics fixture uses (Section 5.10). Building the trace costs 180
s and 12.8 GiB, 0.6 of a 300-second answer window and three windows of the 60-second default. A challenged party need
not build it: the interpreter's run to halt is 14.48 s at p95 and 15.05 s at its measured maximum over 50 inputs, at
1.32 GiB; the default clock's 30-second turn holds that run 2.07 times over at the p95, 1.99 at the maximum; and a
replay to an earlier state executes a prefix of that run, costed here at no more than the run itself.
Checkpointing every 65,536 steps bounds one query at 0.282 s at the measured per-step p50 and 0.328 s at the 5.0 µs
upper end, both far inside that turn, and 47 checkpoints hold 185 KiB. Under the same round count the gas is the measured dispute over the 2,099,813-step trace,
10,003,300 gas. The dispute was also played to settlement on a real clock rather than `vm.warp`: an 8-step toy trace, nine
transactions, nine blocks in one second of chain time, each transaction at a p50 of 16.1 ms (17.8 ms at the maximum)
and 18.1 ms with four competing hogs pinned to the same cores (20.8 ms at the maximum), decided for the
challenger. The same probe at the paper's own round count settles the whole bisection over a four-million-state toy trace:
47 transactions, a turn at a p50 of 11.7 ms (14.1 ms at the maximum) on an idle host and
17.5 ms (24.3 ms at the maximum) with the chain's cores shared with eight competing hogs, every turn inside
the game's turn window, decided for the challenger. What the toy still cannot show is the paper's own trace and its cost under load,
or a replay stopped short of the halt.

### 7.6 The operational loop (A′)

A′ asked whether the loop works when the parties exchange nothing but published bytes and the chain: publish a receipt,
find it false by re-executing it, challenge, bisect, decide, and settle with a reason code. Each role runs in its own
processes on one shared host, against a local devnet. The attester publishes requests and receipts on a static server
and submits the receipts to the hub. The watcher is given only that server and the chain, and re-executes each receipt
with its own executor. It is not meant to know which receipts are false; the audit (A3) checks that its log never
mentions the fault file, not its inputs. The keeper settles any claim nobody else has settled, closes and finalizes,
and never answers a game. An auditor reads the chain and the logs at the end.

The registered run had 20 requests, 10 honest and 10 false
(3 output, 4 trace, 3 units), with fault positions drawn before the run from a seeded generator. Two more requests carry the equivocation leg (W2) and
the honest-trace, wrong-output leg (W3). Five gates were registered (`PREREG-A-PRIME.md` and its six addenda; the sixth
discloses a first attempt that ran no request because the deployer found the compiled contracts missing): A1, discovery;
A2, outcome; A3, separation; A4, the settlement horizon; A5, the three special receipts W1–W3. A dry run with two
requests and W3 failed on substance first; its fixes are addendum 4, and the formal dry run after them passed with no
further process fix.

The watcher challenged all 7 false receipts that the contracts can judge and none of the 10 honest ones (A1). The 3 receipts that claim more units than they executed were not challenged: no watcher can see over-reported units, because no on-chain rule binds a receipt's units to its work, so A1 reports them rather than counting them (Section 10). Every judged false receipt ended INVALID, 4 by a played game (cause STEP) and 3 because the attester did not answer (ANSWER_TIMEOUT), and every honest receipt of the run ended VALID (A2). The auditor found the 5 roles in distinct processes, none shared. The watcher fetched published bytes 701 times, and its log never mentions the fault file (A3). The keeper's transactions (3 closes and 13 finalizations) all succeeded, no claim was left unsettled, and every cause booked at settlement equals the game's (A4). A5: W1: the 3 receipts whose output commitment is not their trace's final state each lost by ANSWER_TIMEOUT; W2: a second digest for one request was reported as equivocation, the request was tainted and 1 signer was slashed; W3: the receipt with an honest trace and a different published output lost by ANSWER_TIMEOUT. From publication to challenge took 206 s at the median and 314 s at p95 over the 7 challenged receipts of the run (W3's, outside the run, excluded), in 242 transactions in all. The operational loop therefore holds end to end on a devnet, between roles in distinct processes that exchange only published bytes and the chain, as far as A3 audits them. They ran on one shared host, so this is a process result, not a timing result.

The sentences above are generated from the auditor's result by wording fixed before the run. Five were corrected after
the run was read, and no verdict changed: the slash count (the bond logs the one slash as two `Slashed` events, the
burned share and the payee's), W1's count, the keeper's transactions (the watcher settled its own claims, so the keeper
sent only closes and finalizations), the roles' processes (the watcher's equivocation report ran as a second process
of the same role) and the latency's scope. Two more were corrected after the paper's review: the cause given for the
unchallenged over-reported receipts, which now leads with the record's (no watcher can see them), and what the roles
share, which the run shows only as far as A3 audits it; the abstract's sentence changed with it.
`RESULTS-A-PRIME.md` lists each.

v22 binds a tier-3 receipt's units to its trace (Section 10). A receipt that charges more than
`ceil(steps / stepsPerUnit)` units is refused at settlement. Under that rule A′'s three over-reported receipts would
not settle: each charged the request's cap of 200 units for a 101,619-step trace, whose bound is 102. A′'s engine
charges `steps // 1000 + 1` units, which equals the bound here because 101,619 is not a multiple of 1000. At an exact
multiple it is one unit above the bound, so v22 would refuse that receipt too. v22 states `ceil` as the rule, and A′
stays v21 evidence.

### 7.7 A model-checked finality state machine

Finality rests on guards over four fields — the request status, the taint flag, `settledAt +
finalityWindow`, and the dispute book — and they interact: evidence that arrives after finality must
revoke it (Section 2), a challenge may open until the window closes yet outlast it, and a tier-3
receipt is final only with no live challenge, a book that is not INVALID, and the watch complete.
`tree/formal/ReceiptFinality.tla` models those guards as a TLA+ state machine, one request and one
receipt, and TLC explores the whole bounded state graph in four configurations (tier 1; tier 3 with
an adversarial challenger and with none) under a pinned Temurin JRE 21 and tla2tools 1.7.4. Four
invariants hold everywhere — every final state satisfies the `finalize` guards, taint implies
un-finalized, escrow leaves at most once, and a voided request is never final; and in the
challenge-free configurations a settled receipt whose window has closed finalizes. Four mutants,
each a deleted guard, are each killed by a named invariant, so the check is not vacuous. The model
abstracts signatures, quorum arithmetic, escrow amounts, callbacks and gas: it proves the finality
rules and nothing else. `formal/README.md` maps each action to its function and records the
scope; `run-tlc.sh` re-runs every configuration inside the standard sandbox with every tool
pinned by sha, and `mutate.py` re-runs the mutants against a green baseline.

### 7.8 The dispute clock, model-checked

A claim's safety rests on its clock and its money, not on who is right: every move has an
ordinary deadline plus the moving side's overtime reserve, which a late move spends exactly as it
is late; `decide` may run until the converged deadline plus the larger remaining reserve;
`forfeit` fires only after the hard deadline of the move it punishes; and settlement pays out
exactly the pot the claim took in. `tree/formal/DisputeBisection.tla` models one claim — the
disputed interval, whose turn it is, both reserves, the clock, `decide` and the four `forfeit`
outcomes — and TLC explores its whole bounded state graph in five configurations: a one-step and
an eight-step trace, a four-step trace in two parameter sets, and a liveness run, under the same
pinned JRE and jar. Six invariants hold everywhere: a live claim's hard deadline lies at most
`maxDuration(steps)` after its opening, which is what the function promises; a decision never
lands after its hard deadline; every timeout lands strictly after the deadline it punishes; a
claim settles at most once; the converged timeout refunds both bonds and names no winner; and
settlement pays the pot it held. Under a fair clock and a fair forfeit, every claim settles.
Seven mutants are each killed by a named invariant — half the turn windows, no decision window,
no reserves, a late move that keeps its reserve, a decision with no hard deadline, a timeout at
the last accepted second, and a converged refund that pays one bond — so the check is not
vacuous. The model does not model the verifier's answer (which side's step is valid) or Merkle
content: that argument is the fuzzer's in `test/Dispute.t.sol`, and this model proves the clock
and the money, and nothing about who deserves to win. `test/D16.t.sol` checks the same bound on
real claims dynamically, so the model's arithmetic and the contract's function are tied at both
ends.

### 7.9 The bond floor, model-checked

The floor rules live in four views of one account: what a slasher may take (`slashableOf`), what an
unbond request must leave behind (`requiredFreeFloor`, zero only while nothing is reserved and no lock
runs), what a reservation must leave free, and what a slash takes. They interlock in a way tests sample
but do not exhaust: a lock blocks withdrawal yet must not stop a slash, a reservation makes stake
unwithdrawable yet must not make it unslashable, and the registry's acceptance of an anchor set is
where both the floor check and the window bound belong. `tree/formal/AttesterBond.tla` models one
attester's bond under those actions — deposit, reserve, discharge, release, unbond, cancel, withdraw,
hold, release, lock, slash, time — with the registry's two rules as guards: a lock is placed only on an
attester holding the floor, and never further out than the set's maximum window. Three configurations
explore the machine: safety, a wider slash search, and a tight one. Three invariants hold everywhere —
the bond never falls below pending plus reserved, so neither a slash nor a withdrawal can eat reserved
money; while a reservation is live or a lock runs and no slash has yet been taken, the slashable part
stays at or above the floor, which is Security's F1 turned into a checked predicate; and no modelled
lock outlives the window it was placed under. Four mutants are each killed by a named invariant: the F1
defect itself, a reservation that ignores the floor it must leave free, a slash that takes the whole
bond instead of the slashable part, and a lock placed beyond the window. The model abstracts tokens,
slasher permissions, the cooldown's calendar value into a tick count, and the registry's roster loop
into one member: it proves the floor arithmetic, not the registry's bookkeeping.

### 7.10 The beneficiary rule, model-checked

A decisive equivocation report slashes one signer's free stake and splits it into a burn and a reward. Where
the reward goes depends only on the status the request had when the report landed: a settled request pays the
requester that paid for the answer; an open request is voided and refunded in the same call and pays the
finder; a voided request, already refunded by the report that voided it, pays the finder and must not pay the
requester again. The third arm is where r51 found a defect. `tree/formal/HubEquivocation.tla` models the rule
over one request and one signer — request, settle, a disjoint report that voids and refunds, a disjoint report
that taints a settled request, a deposit, and a decisive report whose beneficiary is a function of the status
alone — with the pre-r51 routing kept as a constant so the old rule can be run rather than described. Eight
rules hold on every reachable state of the safety configuration, beside the type ranges: money is conserved across the hub, the
refund, the two payees, the burn and the remaining free stake; the refund plus any slashed share never exceeds
the escrow the requester paid; a voided request was refunded in full once; a decisive report on a voided request
pays the finder and leaves the requester at zero; a decisive report on a settled request pays the requester; a
decisive report on an open request refunds it and pays the finder; and a tainted request is never marked
finalized; and the burn for one offence is taken once, however often the signer re-deposits. Five mutants are each
killed by a named invariant: the r51 defect itself (the voided case pays the
requester, caught by `VoidedDecisivePaysFinder`), a settled request that pays the finder, a decisive report that
voids without refunding, an offence claimed twice after the signer re-deposits, and a taint that leaves the
finalized flag standing. The model abstracts tokens into whole units, the burn's basis-point arithmetic into one
unit (the contract's arithmetic is covered by tests), the settlement split (the escrow stays with the hub), and
the tier-1/2 taint arm: it proves the routing and single-payment rules, not the fee split. It has one roster, so
every report in it binds the request. Since r68 a report under a set outside the request's anchor bounds
(Section 10) pays the party the request's status names, as before, but neither voids nor taints it; the contract's
tests cover that rule, the model does not.

### 7.11 A genuine RISC Zero seal settles

Section 2.4's tier-4 design ends with a proof: the requester's output is the first final state of the machine named
by the trace specification, run on the committed query under the committed model. This section records the first
time that proof has been checked against a real seal. A matching-parameter re-prove produced a succinct proof of
22,020,096 cycles in 6,671.428493738 seconds (`verified true`); the wrap compressed it into a 260-byte seal and a
320-byte journal in 303.504380102 seconds. The journal binds the chain, the settlement address, the request id, the
specification, the model root, the query, the parameter digest, the output digest and 89 steps.

The settlement contract was deployed on a deterministic local EVM (chainId 31337) with the real vendored risc0
Groth16 verifier pinned by codehash. The test settles the genuine seal: the contract verifies the proof, charges
1 unit (100), refunds 900 of the escrow, and marks the request settled. Gas for the positive settlement
is 359,358. A one-bit-corrupted seal reverts `BadProof` (gas 1,008,172,731 in the test runner's accounting). The
full tier-4 suite is 41 tests in three suites — 36 control-flow tests of rules T4-1 through T4-9, two on-chain
verifier tests, and three matching-parameter settlement tests — all passing.

This is not a production deployment. The proof is of the specified QVM's output on a local EVM; it is not an
attestation appraisal, not a transformer proof, and no verifier is deployed on any public chain. The canonical
image id is `0x93d80d3a…`; the `wrap.json` `image_id` `3a0dd893…` is its per-4-byte reversal, not the value the
verifier accepts.

<!-- TEMPLATE (lead; counts by `s7/s7_numbers_r22.py` from the release tree's CLAIMS.json and merged mutation receipt). Drafted 2026-11-11T19:18Z. Sources: `tree-r18/claims/CLAIMS.json` 59837251… (118 rows: ENFORCED 69, TESTED 21, OPEN 22,
DESIGN 3, ASSUMED 3, counted in the cell that wrote this), `tree-r18/claims/check_claims.py` de83853b…, `merge/claims_r22.py` 9fd08f87…,
v14 `sections/08-ledger.md`. The r22 counts replace r21's at release, by script. -->

## 8. The claims ledger, and what checks it

Every claim this paper makes about the release's contracts (the v22 release) is one row of the release's
`claims/CLAIMS.json`; the v22 claims of Sections 3.3, 6.4 and 6.5 rest instead on the receipts in the paper's
artifact bundle (Appendix B). A row has an id, a
status, the specification section it belongs to, its sentence, and pointers. A pointer names a file of the release and
a token that must occur in it; a `receipt` pointer also names the file's sha256. A checker shipped with the release resolves every pointer, of every kind a row carries,
and exits non-zero if any fails, if two rows share an id, if a row's status is not one of the six below, or if its
sentence is empty. The status fixes which pointers a row needs:

| Status | Meaning | Needs |
|---|---|---|
| ENFORCED | a contract check refuses the violation | a `source` pointer to the guard, and a `test` pointer |
| TESTED | behaviour exercised by tests, with no refusing check | a `test` pointer |
| DESIGN | written down, no code | a `doc` pointer |
| ASSUMED | a trust assumption the protocol rests on | a `doc` pointer |
| OPEN | a known gap | a `doc` pointer |
| MEASURED | a count a run produced | a `receipt` pointer: the file's sha256 and a token in it |

A row may also carry `demo` pointers: a test that shows a gap on the released code, outside the release's suite. The
v22 release has 159 rows: 96 ENFORCED, 26 TESTED, 23 OPEN,
6 DESIGN, 4 ASSUMED and 4 MEASURED. Over r21 it adds the rows of v22 and replaces those whose text v22
changed. Its update script counts its own edits: every replaced row must exist
once with its old opening words, every new id must be absent, and the result must pass the checker.

### 8.1 What makes a green ledger worth something

A pointer that resolves proves only that a token is present. Three further records carry the weight:
- **The suite run.** Most `test` pointers name a test file in the release's suite, whose result is recorded with the
  source hash it ran on (Section 7). The others point at benchmark receipts, vectors and evidence runs, and `demo`
  pointers at tests outside the suite. The checker checks none of this; a reader must.
- **The mutation run.** Each mutant changes one guard or one arithmetic step of the contracts, or of the toy verifier
  the tests dispute, and the suite must fail. For v22 that is 790 rows, split by contract as Section 7.2 gives them. A guard whose mutant survives is a guard no test pins. The
  ENFORCED status is meaningful only to the extent that the pointed test is among those that kill such mutants.
- **Preregistration.** Each experiment of Section 7 froze its gates, inputs and analysis in a dated document before any
  measured run. Every later change is a dated addendum naming the frozen file's hash. A gate that fails stays failed in
  the record. C′'s cost gate is the example.

### 8.2 What it does not do

- **Pointers, not truth.** A token that is present but beside the point passes. A reviewer must still read the row
  against its pointers. The release's verification record lists every review, with its findings or the file that holds
  them and their dispositions.
- **Test pointers are not run confirmations.** The checker does not run tests. Run confirmation comes from the suite
  receipt, which is a separate artifact.
- **A row's sentence is prose.** The checker binds it to files, not to meaning. The release's verification record says
  which spec text and code model reviewers other than the author read before release, and which they did not (r19's
  evidence rule had no model review of its code). For v21, every quote a lead disposition relies on was checked against
  the bytes it cites; the scripts in outside answers were not run. For v22 the same rule held, and every reviewer's quoted
  line was checked against the packet's own numbering; the dispositions are in the bundle's `r22-reviews/`.
- **A model review is evidence of a measured strength, not a proof.** We calibrated the reviewer behind Section 5's
  sign-off by planting errors. Nine copies of Section 5 each carried one planted one-line error in a formula, cell,
  coefficient or payoff attribution, and three clean copies served as controls. The same read-only reviewer read each
  copy once, with the same wording, and was not told that anything was planted. Results:
  - It flagged 8 of 9 plants at major or blocker severity (Wilson 95%: 0.57–0.98), and named all 9 at some severity.
    The miss was a payoff attribution (who bears `K`): it saw the change and argued it away.
  - On payoff algebra it caught 2 of 3.
  - It raised a false major alarm on 1 of 3 clean copies. Off the plant, it raised a false major in 2 of 12 runs, both
    times the same slope error.
  So a "holds" from this reviewer on Section 5's formulas carries about this strength. A "holds" on payoff algebra is
  weaker, and its slope claims are recomputed before they are cited.
  The limits: one model, one wording and one run per file; the same author planted and graded; the plants were local
  defects only. Errors between sections are outside that measure. The draft of this edition's Section 5.6 bounded a
  waiting consumer's harm by `(1 - r) x`, which Section 6.3's corollary contradicts: honest seats that do not check
  let lies pass too. The author and the review rounds passed it, one round by checking it against the design note it
  came from, which made the same mistake. An outside review found it before release; the dispositions are in the
  bundle's `r21-reviews/`.
  For a corrected draft, which was held and not published, three more rounds read the changed passages, each from copies carrying one planted
  error, and all three found their plant. Every finding on this paper's text that held was fixed before release. Two
  were in Section 10, which had said that the consumer rule bounds the harm either way, though it holds only for a
  consumer that waits, and that C″'s gates tested the design's whole bet, though they tested only its unchallenged
  half. The dispositions are in the bundle's `r21-reviews/r21b-a` to `r21b-c`.
  For this edition, a second outside review, PQ-0346, found three overstatements and one imprecision in Sections
  5.6, 6.3 and 6.4, all corrected here: the corollary's rate `π* λ` is exact only where the seats deter and the
  requester alone does not; the equilibrium is unique in its lying rate and in the chance that a lie goes
  unchallenged off the boundary `1 - r = λ`, not in how the seats split the checking; a coalition that includes the
  requester loses at least `K` when caught, not `L`; and the pool pays each winner `floor(k * W / n_paid)`. The "at
  most" bounds of Section 5.6 were correct as stated, conditions included. The dispositions are in the bundle's
  `r22-reviews/pq0346/`. A model review of the changed text, from copies carrying one planted error, then found the
  plant, and found that the fix had missed two restatements of the corollary's rate, in Sections 5.6 and 6.7, and
  that Section 9.2 had dropped the scope of three of its new sources; all are corrected here. Of two errors the
  author had found and fixed before it ran, kept in its copies, it found one. The dispositions are in
  `r22-reviews/p22rev/`.
- **Nothing outside the ledger is certified.** No row asserts anything about real hardware, real enclave vendors or
  live chains.

<!-- DRAFT 2026-11-11T19:39Z (lead); 2026 systems added 2026-11-12T01:00Z. Every citation is checked in
`sources/RELATED-SOURCES.md`: URL, how it was read, a verbatim quote. TEE-based inference is covered by the v14 paper's
§9 survey (`v14-draft/sections/09-related.md`) and is summarised here, not re-surveyed. -->

## 9. Related work

### 9.1 Refereed games and fraud proofs

The bisection game of Section 4 is a refereed game. Canetti, Riva and Rothblum showed that a client delegating to
several servers "is guaranteed to determine the correct answer as long as even a single server is honest", with a
protocol of "logarithmically many rounds, based on any collision-resistant hash family" [CRR13]. TrueBit carried the
game onto a blockchain [TR17], and Arbitrum gave it its rollup form: two parties bisect "to narrow the
disagreement down to the execution of a single instruction", whose one-step proof the chain checks [KGCWF18]. BoLD,
Arbitrum's replacement protocol, makes parties "commit to the entire execution history" in a Merkle tree, so that "there
is only one (feasibly computable) justifiable bisection move" at each step, and it is "resistant to delay attacks"
[ABB+24]. Cartesi's Dave makes the honest side's cost "grow only logarithmically with what the adversary ultimately
loses" [NCT24].

Our game is in this family and claims no novelty in its search. Its opening move is closest to BoLD's: the challenger
commits to a Merkle root over states, not over an assertion tree. What differs from these games is what the game is
about (Section 9.2 compares the machine-learning systems that share some of it):
- **The one-step referee is a trace specification of an inference machine.** It is QVM, an integer machine for
  transformer operations (Section 3), not a general-purpose instruction set.
- **The terms are not chosen by the players.** In Section 5 the disputed output, step count and inputs are all derived
  from the receipt the attester signed. A dispute is about one receipt and one liability, not about a chain state.
- **The time bound belongs to the receipt.** Bounded resolution is not new: BoLD is "resistant to delay attacks"
  [ABB+24], Dave's dispute "completes in 2--5 challenge periods" [NCT24], and Baranos sets bonds and windows per run
  (Section 9.2). What v21 adds is that the game's duration bound is frozen into each receipt at settlement, so it
  bounds when the receipt's money moves (Section 5.3).

Outside inference, Recourse binds a signed record of an agent's tool action and a signed record of its recovery to a
bounded payout and collateral, settles objective claims under an optimistic assertion with a challenge bond, and routes
subjective ones to ERC-792 arbitration or exclusion [BBS26]. Of the systems we read, its receipt-derived settlement
terms are the closest in form to ours; what differs is the subject (an action's residual harm, not an inference's exact
execution), the referee (an oracle assertion or an arbitrator, not a trace specification and a bisection game), and the
money (collateral held in a vault against open exposure, not a per-receipt liability reserved at settlement).

### 9.2 Checking machine-learning inference

Three families check delegated inference, a split a 2026 survey of on-chain LLM inference also uses [LQ+26].
- **Fraud proofs and refereed delegation for ML.**
  - opML runs an interactive fraud-proof protocol, "reminiscent of the optimistic rollup systems" [CSYW24], whose
    one-step referee is a MIPS virtual machine.
  - Gensyn's Verde adapts refereed delegation to ML programs, with "a guarantee of obtaining the correct result if at
    least one of them is honest". Its RepOps library makes floating point reproducible "by controlling the order of
    floating point operations performed on all hardware" [ASA+25].
  - Arbigraph is an optimistic delegation protocol in which "the parties submit their computation results, allowing a
    smart contract to arbitrate in case of dispute". It reports experiments on LLM inference and a deployment on
    Avalanche [MCE+25].
  - Anchuri et al. commit to an inference trace with Merkle vector commitments and open "only a small number of
    entries along randomly sampled paths". They also give a refereed-delegation protocol in which "two competing
    servers enable correct output identification in a logarithmic number of rounds" [ACC+26].
- **Succinct proofs.**
  - zkLLM proves "the entire inference process" of a 13-billion-parameter model "in under 15 minutes", with a proof
    "less than 200 kB" [SLZ24].
  - DeepProve proves GPT-2 and Gemma 3 at "approximately 174 and 86 tokens per minute", with verification in "1 to 3.7
    seconds" [GHL+26].
  - FlashProve proves a 400B-parameter mixture-of-experts model, in 4-bit weights and over contexts of up to 1,024
    tokens, on one H100 at "around 110 tokens/second", "~70-95x the GPU time of running the model itself on vLLM",
    with proofs of about 19 MB per 1,024-token request [RAC+26]. Its report qualifies both figures [RAC+26b]: "a token
    is any of the 1,024 tokens of a request, since the prover processes them all, even though the proof checks only
    one of them", in batches proved after the fact, and the baseline is vLLM running the model in FP8 on eight H100s,
    compared per GPU with its prefill. A 2026 follow-up commits to the native bf16, fp8 and mxfp4 computation and spot-checks sampled steps after the fact; its reported escapes are the 4-bit down and up projections and a tail expert, and sampling of reply tokens is not checked [Son26].
    Inference Proofs [IP26] uses a different denominator: full-load FP8 vLLM serving, not prefill. Across three
    sessions with 512 prompt tokens and 512 reply tokens, generation took 230.0 GPU-seconds per further reply
    and proving took 7.837 GPU-seconds. The serving baseline was 0.1918 GPU-seconds per reply on four H200s
    at 512 concurrent requests. Proving alone cost 40.85× the serving baseline; generation plus proving cost
    1,240×. Both ratios exclude one-time work. The integer model generated one reply at a time; proofs were
    generated in batches of 24 replies and verified individually. Neither ratio measures a user's wait for a reply.
  - Sable proves that "a committed, integer-quantized transformer produced a given token sequence from a given prompt,
    bit for bit". On one GPU it proves all 64 layers of Qwen2.5-32B "in 92.5 s for 4,096 tokens", and "A proof costs
    41 to 50 times the serving time" [SOL26].
  - Sampled Layerwise Proofs commit the boundary activations of every chunk of a trace, absorb "all commitments
    before any challenge is drawn", and then prove a verifier-selected subset of the chunks, "together with the chunks
    that bind the prompt and the answer" [LY26]. The authors state the limits: "a fixed invalid chunk in the 70B
    setting is covered with probability 3/161", and "a manifest-only Fiat-Shamir schedule can be ground at 12.5 ms
    per attempt and needs an externally ordered challenge". Tier 3 samples which watchers hold seats, not which steps
    are checked, and it draws them from a beacon read after the receipt settles (Section 6.2).
  - EZKL compiles ONNX graphs into zk-SNARK circuits, and states that, because operations are quantized, "outputs in
    python and ezkl may differ slightly" [EZKL].
- **Attestation of the execution environment.**
  - This is covered by our earlier survey (v14 §9). There, every one of eleven deployed confidential-inference systems
    (one of them known only from a secondary source) had one party that publishes or controls the reference values.
  - Chainlink's own Confidential AI Attester, a hackathon demonstration, is "a confidential AI inference pipeline that
    runs inside an AWS Nitro Enclave", and its delivery "is best-effort with a 10-second timeout and no retries" [CL26].
    Tiers 1 and 2 certify that kind of evidence (Section 2).

- **Verified delegation with a participating client.**
  - Maverick composes an information-theoretically sound check on delegated matrix–vector multiplication with LPN
    input masks, so a constrained client that runs the non-linear layers itself gets an exact output and a verdict
    that the server multiplied by the public matrix it named [MER+26]. The weights stay on the server in plaintext,
    and in the paper's verification-only mode the server "sees the prompt, as it does in today's inference services";
    its stated target is a computationally constrained client such as a mobile device, and the clients it measures
    are a laptop and a desktop [MER+26].
  - What it does not leave behind is a record: the verdict convinces the client that holds the preprocessing state
    ("the client learns that the response is the output of the claimed model"), and there is no receipt, no escrow and
    no adjudication [MER+26]. Tier 3 differs in who can be convinced and in what happens when they are not: the
    receipt is a public object, and a game someone wins moves money.

- **Sampled and post-hoc rerunning.**
  - DiFR reruns a provider's completion "against predictions made by a trusted reference implementation conditioned on
    the same random seed", and reports that "over 98% of tokens exactly match between provider and verifier" [DIF26].
    It needs no receipt: "the output tokens themselves serve as evidence of legitimate inference, auditable post-hoc
    with zero overhead for the provider" [DIF26]. The commitment is the seed, and the verifier must hold a trusted
    implementation of the same model.
  - VeriLLM recomputes an answer as one prefill, "at approximately 1% of the underlying inference cost by exploiting
    the structural separation between prefill and autoregressive decoding", compares hidden states with a
    "noise-tolerant comparison algorithm" that calibrates its "acceptance thresholds based on real-world
    hardware", and has sampled states "undergo on-chain adjudication via the smart contract" [VER26].
  - Cankaya records what a bit-exact rerun needs. An unmodified engine's outputs are "bitwise reproducible without
    performance-degrading settings if the following information is recorded for later reference", beginning with the
    hardware SKU and the software stack [CAN26], and a software emulator can predict "every bit of intermediate tensors
    in a transformer forward pass" [CAN26].

  Against all three, tier 3 changes what must agree. Not a seed and a trusted rerun (DiFR), nor a tolerance calibrated
  on hardware (VeriLLM), nor a recorded stack and an emulator (Cankaya): the receipt names an integer model, and the
  game decides one step against that model's specification (Sections 3 and 4).

**Two 2026 systems are closest to tier 3.** Both are described here from their own documentation, and neither
description is independent evidence of a deployment.
- **Baranos** "currently supports an integer-quantized version of `qwen3.5-4b`" [BAR26]. Its documentation describes a
  mainnet alpha in which "transactions spend real FOGO", and also says "The program is not deployed yet". Its homepage,
  read on 14 November 2026, says instead that it "currently runs on Fogo testnet", with a 27B-parameter starting model.
  - The executor commits "one position root per model position" and publishes the roots at finalization. A challenge
    is "a multi-round bisection game, where the challenger descends through the executor's Merkle tree until arriving
    at a dishonest kernel entry", and one transaction re-executes that entry.
  - Its game has tier 3's shape, a bisection down to one step that a transaction decides, on a far larger model than
    any we disputed.
  - Bonds and windows are terms of each run, and the mainnet alpha's tooling uses "no executor bond". The built-in
    settlement pays the winner a set share of a won pot and burns the rest. A custom settlement program may divide it
    otherwise: "its code chooses the allocation", and the built-in route applies if it misses its deadline.
    Results "become final only after the dispute window", and "After the challenge period, a successful completion is
    returned back to the smart contract that originated the prompt".
  - Its specification is "to be published", so we cannot compare its step semantics with QVM's.
- **EigenAI** makes GPU inference bit-exact by fixing the hardware: "operators and verifiers must use identical GPU
  SKUs", and its tests showed "0% cross-architecture" agreement [EIG26].
  - Its results "are accepted by default but can be challenged during a dispute window". If challenged, "a committee of
    verifiers re-executes the inference inside trusted execution environments".
  - Its whitepaper adds the committee's rule [APP+26]. On a full challenge it "samples a stake-weighted committee of
    verifiers", which decides by a supermajority (two thirds in its example). On a mismatch "the operator is slashed
    and the committee's majority output replaces the disputed one", and the slashed stake "is redistributed to
    challengers and verifiers" in shares "set by governance".
  - It keeps inputs confidential with the hardware: "decryption only happens inside attested enclaves during
    verification" [EIG26].

**Where tier 3 differs.** In the Baranos and EigenAI columns, each cell states what the source says, not what its
system may do.

| | Baranos [BAR26] | EigenAI [EIG26, APP+26] | Tier 3 |
|------|----------|----------|------------|
| The referee | its own kernel set, whose specification is unpublished | a stake-weighted committee of identical GPUs re-executing inside enclaves, deciding by supermajority | an integer specification that does not depend on the hardware, decided by the chain one step at a time |
| When the result is usable | after the challenge period | by default; an overturned result is replaced by the committee's, and the sources do not say what becomes of actions taken on it | at once; a won claim voids it |
| Whom a lost dispute pays | the parties to the dispute on the built-in route; a custom settlement program chooses | the challenger and the verifiers, from the slashed stake | also the requester, from a liability reserved when the receipt settles (Section 5) |
| Who checks | "Anyone may open a challenge" | a challenger, and then a stake-weighted committee | watchers drawn by stake weight after settlement and paid only for claims they win; under Section 6.3's condition the attester's lying rate is bounded |

Neither source describes repaying the requester. Baranos's custom route could; its documented built-in route does not.

**Repaying the harmed party is not new.** Verifiable Agent Insurance escrows an agent provider's funds against
registered promises, and "Upon verification of the violation, the agent provider's escrow funds are paid to the
reporting user" [HTCF26]. In its reference implementation a trusted independent verifier decides, only the registered
user may challenge, and "Filing a
claim does not hold p in reserve for the claim, so other concurrent claims may use up the reserve first". EigenLayer's
redistribution lets slashed funds be "repurposed and distributed according to their specific use case", naming "user
reimbursement" among them [EL25]. Against these, tier 3's repayment differs in three ways: the liability is reserved
for one receipt when it settles and no other claim can draw on it (Section 5.2); an on-chain game over an exact
specification decides, not a trusted verifier; and the first winning claim pays the requester the hub recorded,
whoever brought it.

**Where exactness comes from.** Two honest machines must agree bit for bit, and there are three ways to get there.
- RepOps fixes the order of floating-point operations, and EigenAI fixes the GPU. Several 2026 systems make GPU
  inference reproducible without changing its arithmetic:
  - Vosti specifies the property: "under a fixed model and deployment configuration, requests with the same prompt and
    initial sampler state produce bitwise-identical logits at corresponding output positions across executions". Its
    tests find that vLLM's batch-invariant mode and SGLang's deterministic mode "produce different logits under some
    execution variations" [QDZLZ26].
  - CoRun observes that "although most kernels are not batch-invariant, they are position-invariant", and runs prefill
    in isolation [ZYC+26]. BlockLock fixes the batch geometry that the protected request sees: "Under a stated
    per-deployment contract, both modes preserve the target's output bitwise when its companions change" [QRCL26].
  - Across GPU architectures, Cooper et al. fix the reduction order as "a pure function of the problem shape", and
    report linear-layer outputs "bitwise identical across NVIDIA Ampere, Ada, and Hopper GPUs" [CJJYK26].

  Each makes honest replicas agree under its own contract: one deployment's configuration, or, across architectures,
  the linear layers. None gives a referee a specification it can apply one step at a time.
- opML, like us, fixes the arithmetic in software: it "adopts the fixed-point arithmetic and the software-based floating
  point libraries to guarantee the consistency and determinism of the ML execution" [CSYW24]. Its referee is a
  general-purpose instruction set running a compiled ML engine.
- We define the model's operations themselves in integers. I-BERT showed that GELU, softmax and LayerNorm admit
  "lightweight integer-only approximation methods", and that BERT inference can run "without any floating point
  calculation" [KGYMK21]. QVM v2's opcodes follow those methods, so the referee is a specification of those operations
  and a receipt names one integer model.
- Integers alone do not settle it; the rounding must be specified too. Swapping only the INT8 linear kernel (CUTLASS
  for Triton) inside vLLM, at 1.7B "each arm reproduces itself bit-for-bit across cold restarts, yet the arms agree on
  no sequence in any end-to-end comparison we ran (0/8, 0/16, and 0/64)", although under a no-overflow bound "the
  INT32 dot product is exact and order-independent". The study "localizes the divergence to scale application and
  output rounding after the exact accumulator". Fed identical operands under power-of-two scales, the two kernels give
  bit-identical outputs in every linear layer of the 1.7B and 8B models, and, applied as a probe checkpoint, "the
  same intervention restores end-to-end bitwise agreement" [CHE26]. In QVM that step is `REQUANT`, whose rounding the
  specification fixes (Section 3.1).
- FlashProve makes the same choice for a proof system: "We prove an exact integer version of the published weights",
  under greedy decoding [RAC+26].
- Sable, another proof system, fixes "an integer function F_O with no floating-point step", and reports the fidelity
  cost on WikiText-2: "F_O's greedy token matches the BF16 model's at 86.3% of positions" [SOL26].

TOPLOC makes the opposite choice. It encodes the top-k values of the intermediate activations, with their indices, and
compares them with a recomputation that needs one prefill, an approach "robust across diverse hardware configurations,
GPU types, and algebraic reorderings". Validation succeeds when the exponent and mantissa differences "are below a set
of thresholds" [ODP+25]. A tolerance admits honest rounding without fixing any arithmetic, but it does not fit a
referee that rules on one step at a time. With a per-step tolerance, a deviation could accumulate over many steps while
each step stays within it.

The cost is that the receipt is for the integer model, not for any float model it approximates. Section 7 reports what
that cost is for one classifier (C′) and what a native executor of the same integer semantics achieves (C″).

**Succinct proofs as complements.** Succinct proofs avoid the game altogether.
- A policy that proves every reply pays for proof generation on every reply. Proving after the fact also permits
  sampling, but then a deployment needs a selection rule and cannot claim a proof for the replies it skips.
  Tier 3 aims at native cost per request and re-executes only on
  challenge; C″ measured the unchallenged path at 2.76 times native int8 latency at the 95th percentile (gate D2's bar
  was 10), for one classifier on one host at one load (Section 7). These are different assurance policies on
  different workloads, not a speed contest. An independent 2026 study of six provers and seven kernels finds the dominant cost shifting with the proof system and the proof length, so no single ratio summarizes proving overhead [XXW26].
- FlashProve's measured verifier runs on a CPU. Using its verdict for CIF settlement would require a verification
  path the contract can enforce. A recursive proof is one possibility; the cited timings do not measure it.
- A verifier can check a FlashProve reply without holding the weights. That is not the same as a confidentiality
  guarantee for the serving software. The Lean theorem covers the protocol for one request, not the compiled
  batch run [IP26, FP26]. Settings fitted to the weights are public. Sable explicitly targets open-weight models
  rather than zero knowledge [SOL26].

A proof that checks every reply against the required computation can replace tier 3's correctness game. If the
weights must also remain secret from disputers, the proof system must separately meet that privacy requirement.

### 9.3 Who checks, and who is paid to

Luu, Teutsch, Kulkarni and Saxena named the problem Section 6 starts from. Attacks "drive miners to an ill-fated choice,
which we call the veriﬁer’s dilemma, whereby rational miners are well-incentivized to accept unvalidated blockchains"
[LTKS15]. They stated it for miners checking scripts, and optimistic systems inherit it: a check costs something and, when
nobody cheats, finds nothing.

Five answers exist in the literature, and a sixth, the alert, is a different game:
- **TrueBit pays for expected bugs.** It occasionally forces its solver to submit a wrong answer and pays the verifiers
  who catch it a jackpot. "In case of challenges from multiple Veriﬁers, the jackpot is split among them", which gives a
  verifier a reason not to reveal what it found [TR17]. Our v22 pool (Section 6.4) has the same property, and we cite
  it for that.
- **Attention games price checking in equilibrium.** Mamageishvili and Felten show that, with rewards only from caught
  false claims, the game has no pure-strategy equilibrium. In their model the validators who find a false claim share a
  fixed reward: they "are paid equally", and the equilibrium probability of a false claim "is increasing with increasing
  n", the number of validators [MF23].
- **Sampling with arbitration pays for every sampled check.** Proof of Sampling triggers a check "with a predetermined
  probability p". The validators drawn are unknown to the asserter until it has submitted, and on a match "each
  validator receives RV /n". A mismatch goes to an arbitration that the analysis takes to be "always accurate", and the
  computed function is assumed deterministic. Under these assumptions, the analysis finds a pure-strategy equilibrium
  in which every node is honest [ZWT+24].
- **Private sortition protects committees from targeting.** Algorand selects committee members "in a private and
  non-interactive way", each user computing a VRF of its private key, with selection proportional to weight [GHMVZ17].

- **Random checks with a direct payment.** Landis shows the verifier's dilemma is a pure-strategy equilibrium for optimistic rollups and prices a fix: a challenge raised with a probability above a threshold set by the attacker's stake, with a payment whose expected value is at least the honest payoff (his Lemma 4) [Lan23].
- **The alert is a separate game.** A drawn seat must first learn that it was drawn. The notification layer is outside all of the games above, and alerting carries its own bounds and its own bribe (Section 10), so we price the check and not the alert (Section 6.1).

Our watchers borrow from all five, and depart from each:
- **The draw.** Seats are drawn by stake weight like a sortition committee, but publicly, after the receipt settles.
  Section 6.6 gives our reasons for not making the draw private.
- **When seats are paid.** A seat is paid only for a claim it wins and that settles while the receipt is still LIVE,
  before its horizon, as in the first game of [MF23], where "validators obtain rewards only when they ﬁnd false
  claims". A game decided for the challenger and settled after that horizon still pays `I + R` and ends the receipt
  INVALID. The bounty is reserved from the
  attester's bond when the receipt settles, so a liar funds the seats that catch it. Proof of Sampling instead pays every sampled check, and its
  equilibrium is pure. Ours, like the first game of [MF23], is mixed where the requester alone does not deter
  (`1 - r > λ`) but the seats do (`(1 - r) * x < λ`, Section 6.3): the attester then lies at rate `π*`, which need not
  be small, and seats check only part of the time, so some of those lies pass unchallenged (Section 5.6). Where the
  requester alone deters, nobody lies. In exchange, nobody is paid to check a receipt that turns out to be true.
- **What a win pays.** Lee shows a hazard in the same direction: in optimistic rollups a validator "may not be awarded
  a proper profit despite winning a dispute challenge" [Lee25]. Our bounty is reserved from the attester's bond when
  the receipt settles and kept out of the claim's settlement, so settlement cannot void a winning seat's share (Sections 6.1 and
  6.4); whether that share covers a seat's checking cost is a deployment parameter, not a theorem here.
- **What the arbitration rests on.** The arbitration that Proof of Sampling assumes accurate is, here, the game of
  Section 4 over an exact integer specification. Determinism is constructed by that specification, not assumed.
- **How v22 shares the pool.** It splits the unpaid seats' reservations equally among the seats that won, like the
  equal split in [MF23] and TrueBit's split jackpot. Unlike both, the pool is capped by the `k` seats drawn for one
  receipt, so it never splits among more than `k` winners.

None of the sources above combines these with a receipt whose liability terms the dispute enforces. That is a
statement about the sources we read, not about every system.

### 9.4 Testing a protocol against its specification

Ethereum's client conformance suites are the nearest practice. The execution tests state an expected failure as a
specification-level exception and map each client's error strings onto it, client by client (the `ExceptionMapper` in
ethereum/execution-specs [EELS]); a contract suite cannot map errors that way, so our variant accepts any revert where
the rules name no error. SpecTrum [JDRH26] measures how much of the consensus specification the hand-crafted tests
exercise by premise coverage, which counts conditions reached, not faults caught. Mutation has been used to judge
specifications: Certora's mutation verifier treats a mutant that still passes a formal specification as a sign that
the specification "is vacuous or not rigorous enough" [Cer], and Gu et al. [GZC+20] instrument device specifications
with mutant-killing constraints to "measure whether the designs have been sufficiently validated". JEST [PAY+21]
synthesizes conformance tests from the ECMAScript specification and runs them across engines. Solidity mutation tools
(Gambit [Cer], SuMo [BMP21]) score suites written by developers who can read the code.

One proof system labels a verdict by what backs it. In OPM, a Lean-checked zkVM, the verifier's commands that no
end-to-end theorem covers print `ACCEPT-UNCOVERED` instead of `ACCEPT`, and its trusted base is a table whose rows are
kernel-checked, run-time checked or trusted [OPM26]. Section 7.2's second kill count is the same idea for mutation: a
kill counts toward the rules only where the check that killed it rests on neither an unnamed error nor an unnamed
event, and Appendix A.1 labels each rule by whether a blind mutant reaches its line.

We know of no dispute or
fraud-proof system that reports a mutation score for tests written from its specification by authors told not to
read the code; Section 7.2 reports one, and separates the kills that rest on error names the rules do not fix.

### 9.5 Standards: attestation roles and an agent registry

The IETF's attestation documents and an Ethereum agent-registry draft each describe part of this supply chain, and the
specification maps the receipt onto both (`SPEC.md` §11). In the RATS architecture [RFC9334] the operator's enclave is
the Attester, and the appraisal, run identically by every oracle node, is the Verifier, whose Attestation Result is the
receipt. The receipt counts only under `f + 1` roster signatures, so the Verifier is replicated, which RATS has no term
for. The hub, then the consumer contract, is the Relying Party; the model owner and the runtime publishers are Reference
Value Providers through the anchor set's tables, and the hardware vendors are Endorsers. Freshness is explicit time plus
an anchor sequence that works like an epoch; the request id is unique but predictable, so it is not a RATS nonce.

The nearest document is the draft Attested Inference Receipt [TSY26]: one enclave signs a receipt for one inference, and
its verifier, in the draft's words, "generally cannot recompute the response to confirm the configuration was actually
applied". AIR sorts a receipt's claims into self-asserted, externally corroborable and attestation-corroborable. A CIF
receipt is signed by a quorum after appraisal and checked on chain, which adds three classes: chain-checked, enforced by
the hub at settlement; quorum-attested, which no contract can check; and, at tier 3, re-execution corroborable, since
anyone can disprove a false trace through the game of Section 4, after which the hub taints the request. Two fields
differ from AIR's table on purpose: the hub compares `modelRoot` at settlement, where AIR rates a model hash the
workload signs externally corroborable, and the quorum signs `executedAt` inside bounds the hub checks, where AIR rates
its timestamp self-asserted.

An EAR view of a receipt [FVTB26] stays a design. It would be an unsigned claims-set, since the quorum signs the oracle
report and not an EAR encoding, so a relying party would check the view's receipt digest against the hub. It would
conform to the draft only by carrying a trustworthiness vector for each attester, which "MUST be present unless the
party requesting Evidence appraisal explicitly asks for it to be dropped"; those vectors sit in the archived appraisal
record that the receipt binds by digest, not in the receipt. And no keccak-256 algorithm is registered for EAR's input
digest, so CIF digests would ride in extension claims.

ERC-8004 [DCER25], a draft, defines identity, reputation and validation registries for agents. In the validation
registry a validator that the agent names answers a request hash with a score from 0 to 100 and a tag, and "Incentives
and slashing related to validation are managed by the specific validation protocol and are outside the scope of this
registry." This edition adds such a validator for one hub, `contracts/src/adapters/Erc8004CifValidator.sol`: a contract
with no owner, no state, no funds and no upgrade path, which anyone may call to write the hub's current verdict on a
claimed output. It reads the hub in a fixed order: a voided, expired or tainted request gets 0, as does a tier-3 request
that has reached its horizon without becoming final; an open request, or a sealed answer still standing, gets nothing;
a different certified output gets 0; otherwise the entry gets 100, tagged final or settled. A first 100 is credited
only to an agent whose owner or agent wallet made the request. The registry entry is a copy: it is as current as its
last write, which nobody is paid to make, and the reference registries can be upgraded by their owner, while the hub
has no owner, so a contract that moves value reads the hub. The adapter's tests run over registries written from the
ERC text and over the ERC's reference registries, and each of its 44 mutants is killed by the test written for it over
both. Nothing ran on a chain. The ERC's Abstract names the same three families Section 9.2 surveys: "stake-secured re-execution, zkML proofs, or TEE oracles" [DCER25].

Neither document prices a wrong answer: RATS stops at the Relying Party's appraisal of an Attestation Result, and
ERC-8004 leaves incentives to the validation protocol. At tier 3, Sections 5 and 6 supply that part: the liability a
receipt reserves when it settles, and the watchers paid only for the claims they win.

<!-- Sources for 9.5 (r70; read 2026-12-05; sha256 of the saved copy in parentheses): RFC 9334
https://www.rfc-editor.org/rfc/rfc9334.txt (b80d035f…); draft-ietf-rats-ear-07
https://www.ietf.org/archive/id/draft-ietf-rats-ear-07.txt (62ffb8e1…), the quote from its ear_trustworthiness_vector
claim; draft-tsyrulnikov-rats-attested-inference-receipt-02
https://www.ietf.org/archive/id/draft-tsyrulnikov-rats-attested-inference-receipt-02.txt (f81c05d0…), the quote from
its discussion of trust assumption TA-2, the classes and the `model_hash` and `iat` rows from its claims table; ERC-8004
https://eips.ethereum.org/EIPS/eip-8004 (8f293d53…), the quote from its Validation Registry section; the IANA Named
Information Hash Algorithm Registry https://www.iana.org/assignments/named-information/hash-alg.csv (bf2ec5a3…), which
has no keccak entry. The mapping and the adapter: `SPEC.md` §11.2 and §11.3, and `research/RELATED-WORK.md` §7, in this
edition's tree. -->

### 9.6 The 2026 supply chain, and what tier 3 still lacks

Five systems published since our last survey bear on this work: four on the pillars above — a record of the query run,
a record of the model run, and a consensus that decides between them — and one on a quality axis we do not claim.

| System | What it makes checkable | How the money moves | Pillar it strengthens |
|------|------|------|------|
| Open Inference Market [OIM26] | that a worker was audited at all, not that a result is correct: "A worker delivers a result without knowing whether it will be audited; its unsettled earnings serve as collateral during a challenge window; and confirmed cheating forfeits all of it" | earnings as collateral; "the number of audits needed for deterrence is a constant per worker per day, independent of the worker's throughput" | watcher-seat sampling and stake |
| HadAgent [HAD26] | that a block body is inference: Proof-of-Inference "earn[s] block-creation rights by executing deterministic LLM inference tasks", with separate "DATA, MODEL, and PROOF" Merkle channels, and it reports a perfect detection rate and no false positive on tampered records in its prototype | consensus rewards, no requester liability | the query-run and model-run records |
| Optimistic TEE-Rollups [OTR25] | that a trace came from attested hardware: Proof of Efficient Attribution "cryptographically binds execution traces to hardware attestations", with "sub-second Provisional Finality, underpinned by an optimistic fraud-proof mechanism and stochastic Zero-Knowledge spot-checks" | slashing with committee replacement | hardware attestation as a tier-1 evidence path |
| AFTUNE [AFT26] | that sampled execution blocks were recorded: "verifying sampled execution blocks inside a TEE, each covering only a small portion of the model and the execution trace" | none public; the client audits | post-hoc sampling of a model run |
| Cost-aware Proof of Quality [POQ26] | not execution but quality: evaluator scores aggregated into a consensus signal, with "strong variance across evaluators, including task-dependent misalignment that can invert correlations", so that "robust aggregation improves consensus alignment with the ground truth proxy" | payouts by score | a quality axis this paper does not claim |

Tier 3 differs from each in the same place: the referee is an integer specification of the inference machine, decided a
step at a time by the chain, and the money that a won claim pays the requester was reserved when the receipt settled
(Section 5). None of the five abstracts describes paying the harmed party from a liability reserved per receipt, which Section 5
does, and only OTR describes a fraud proof at all: it calls the mechanism "optimistic" without stating the step
semantics, where Sections 3 and 4 name the machine and the step.

**What we lack, in the order a consuming DAO would pay for it.** Each item names the pillar of Section 1 it belongs to.
1. **Provisional finality below our window** (query run). OTR's sub-second provisional finality rests on hardware; our
   receipt is usable at settlement and its challenge window is its own bound (Section 5.3). We do not model a
   provisional tier.
2. **A hardware-attestation tier with a named reference-value publisher** (model run). Section 2 certifies attestation
   evidence, and the earlier survey found every deployed system has one party that publishes the reference values — for
   NVIDIA, the Attestation Suite (NRAS with its RIM Service and an OCSP responder) [NVD26]; for Apple's Private Cloud
   Compute, a transparency log [PCC24] — and we have no end-to-end test of a tier-1 path. What a tier-1 path would have
   to attest is itself a property: I-HITL's Table I leaves a key that is both attested and encumbered, generated inside
   the attested device and reported non-extractable, as the only row that keeps authority and confidentiality when a
   human delegates; an extractable anchor key lets an operator delegate its authority to an agent, and no rotation rule
   detects it [BVWZ+26].
3. **A derived audit budget** (watcher-seat sampling). OIM proves a constant number of audits per worker per day
   suffices under its model; Section 6.3 bounds the attester's lying rate given a sampling rule, not the daily budget
   that rule implies. Two calibration families exist for such a budget: a sampling threshold, as in Landis [Lan23] and Proof of Sampling [ZWT+24], and a base rate from a diligence period, as in Proof of Diligence's Lemma 7 [SRB+24].
4. **A succinct fallback for a lost dispute** (consensus). DeepProve-class proofs would let a loser's error be
   *proved* rather than re-run, which is what our game does.
5. **Quality, not just execution** (consensus). Robust PoQ aggregation is a separate axis; tier 3 says nothing about
   whether a correctly computed answer is good.
6. **Consensus over receipts** (query run). HadAgent makes inference the block body; our receipts are not a chain, and
   we do not claim an ordering.

<!-- Sources (r56 literature scan, 2026-12-01): arXiv API abs pages read the same day, method `arxiv`, verbatim quotes in
next-cut/r56-LIT-20261201.md: 2611.01865 [OIM26], 2604.18614 [HAD26], 2512.20176 [OTR25], 2603.07466 [AFT26],
2601.21189 [POQ26]; DeepProve 2026/1112 [GHL+26] already cited in 9.2. -->

<!-- Sources: r22/lit-survey-20261114/VERIFIED.md (survey 2, six rows, each quote re-checked by the lead on 2026-11-15:
arXiv API abs-20261115/arxiv-api-92conf.xml, the two Certora docs pages saved beside it, and the archived
eels-f877e85a-exception_mapper.py 3ea50ef7). "We know of no" rests on survey 2's absence findings (BoLD, OP fault
proofs, Truebit, Cartesi, Gensyn), which are not independently established; keep the hedge. -->

<!-- TEMPLATE r22 (lead, 2026-11-15; from r21's template by the draft r22/paper-drafts/07-10-indep.draft.md). Rendered
by `r22/s7/s7_numbers_r22.py` from the series' merged receipt, v22's own receipt and the independent and conformance
receipts. The one hand-written key is spec_gaps_more, as in 07-evidence.tmpl.md's header: a render refuses while it is
unwritten. -->
<!-- DRAFT 2026-11-11T19:18Z (lead). Sources: `tree-r18/SPEC.md` 19fc8179… §12 (open items by id), §8.1–§8.4 "Open, and not
claimed", §9; v21 deltas 5ec0fbb7… (D14, D15a, D16). Each item below names its SPEC id so a reader can find the
normative text. The count of open ledger rows comes from `claims_r19.py` at release. -->

## 10. Limits and open items

We group the open items by what they would take to close. Where an item has an identifier in the specification's
open-item list, we give it; the list holds the full statement and its history.

**Execution is not truth, and consequences are bounded by the escrow and dispute design.** A valid receipt is evidence that a specified computation ran under the published rules; it is not evidence that a model's answer about the world is true or that acting on it is good judgment. The rules can invalidate an incorrect execution claim or expire a claim whose verification did not finish; they cannot void an action already taken or make a consumer whole beyond the escrow, liability and bonds the receipt committed.

**Scale and hardware (closing them needs measurement we have not done).**
- **No production setting has been tested (V15-O2).** Every measurement ran on a local EVM or a lab host. **[measured]** No real
  enclave, no real GPU attestation, no live oracle network and no public chain took part.
- **The disputed models are small (V19-O1).** The largest trained one is two blocks of width 64 over 16 tokens. C′ is a
  real 4.4 M-parameter classifier, but it was not disputed on chain. A model of real size is projected, not measured. **[inferred]**
- **Whether accelerator kernels match the integer steps bit for bit is untested for GPUs and NPUs (V19-O2).**
  One CPU engine family was compared at three sizes and matches: ONNX Runtime's int8 `MatMulInteger`, on an AVX2-class
  host, returns the reference int32 `DOT` sum in all nine cells of the 33,056 to 131,072-lane matrix, including every
  wrapped value, among them −2,145,500,896 at 33,056 lanes and −33,488,896 at 65,536 lanes. OpenVINO lowers the same
  node to a float accumulator: it returns 2,147,483,520, the largest float32 below the int32 ceiling, in all five
  wrapped cells, and is low even without a wrap, by 24,448 at 33,056 lanes with zero offsets, 57,216 at 65,536,
  122,752 at 131,072 and 97,792 with +127 at 33,056. The probe covers `DOT` only; offsets stay inside the zero-point
  envelope (|xoff| ≤ 127), the host is one AVX2-class machine with no VNNI, no third engine was available to compare,
  and no GPU or SYCL kernel ran. Traces come from interpreters and a second software implementation.
- **T4 is a design.** **[design]** The shipped T4 proof is of the specified QVM's output on a local EVM, not an attestation appraisal. No proof of an attestation appraisal has been measured; the shipped proof is one seal on a local EVM, not a production deployment, and k-of-m is unshipped.

**Confidentiality against disputability (a design tension, not a bug).**
- **A dispute needs the model image and the input in the clear for whoever plays it.** Tier 3 therefore suits public
  models, or disputers who already hold the weights. Encrypted execution of the game is not addressed.
- **Model selection is itself a privacy channel (new).** πCreds formalizes adversarial model selection: an operator or
  model owner that chooses among the anchor set's entries can leak different properties of the same committed prompt
  [BVL+26]. CIF commits the model and the quantization per request, so the choice is auditable after the fact; that is
  partial mitigation, not a defense.
- **A proof in response to a challenge could let the verifier work without the weights.** The attester would
  prove that the output follows from the input and model committed in the receipt, under the specified integer
  operations. Both FlashProve and QVM use integer models; that does not make their computations interchangeable.
  CIF would need a proof of its own receipt statement and a verifier the contract can enforce.
  The privacy requirement is separate: FlashProve distinguishes its protocol theorem from the behavior of
  the released programs and documents public settings fitted to the weights [FP26]. Deferring proving until a
  challenge could avoid proving every reply; it does not establish native latency or weight privacy. CIF has not
  implemented this route.

**The quorum (closing them needs a different signing rule or more evidence).**
- **Uniqueness of a receipt needs `t > (n + f) / 2` signers (`2f + 1` when `n = 3f + 1`), and Mode D enforces it at
  tier 2 (O1, r40).** Two receipts over a roster with `n > 3f` that each carry `t` signers must share at least `f + 1`
  of them, and a member who signed both is provably faulty, so under the fault bound two conflicting tier-2 receipts
  cannot both settle in Mode D. Tiers 1 and 3 settle in Mode D with `f + 1` signers, as before r40, so there
  conflicting receipts are detected, not prevented. The hub also compares a receipt's bitmap with the signers it
  recovered, at every tier: a receipt may name only members that signed it. Mode F keeps `f + 1`, because the
  forwarder does not pass the signatures on and the hub cannot check more. Roster rotation can lower `f`, and the bar
  with it (O2). The price is one attester share and one recovered signature per tier-2 settle, measured on the
  release's own fixture (Section 7.3). (r69 correction: from r40 this item said that Mode D prevents conflicting
  receipts, without naming the tier.)
- **Disjoint quorums can still taint a settled tier-1 or tier-2 request and void an open request of any tier
  (V20-O7, narrowed in v21, and in r40 for Mode D's tier 2).** Evidence authenticates with `f + 1` signatures a side
  in either mode, and any `f + 1` of a report's signatures make a side, so `f + 1` faulty members who see an honest
  report before it lands can front-run it in either mode, and nobody is slashed. r40's floor narrows this at tier 2 in
  Mode D: while `n <= 3f + 2`, any `f + 1` members who sign against a tier-2 report include one of its signers, and
  although a first report can leave that member out, anyone can then file the whole report against the same bundle
  and slash it. From `n = 3f + 3`, and at tier 1, no such member need exist. A settled tier-3 receipt is no longer
  exposed (Section 5.5). (r69 correction: from r40 this item said that `t` faulty members were needed in Mode D;
  evidence has never needed more than `f + 1` a side.)
- **Equivocation evidence changes a request only under a set within its anchor bounds (r68).**
  `reportEquivocation` checks each report's signatures against the anchor set that report names and slashes every key
  that signed both, whatever that set is. Until r68 the same evidence also voided or tainted the request, so a quorum of
  any roster the registry ever accepted, retired or accepted after the request settled, could void or taint it at no
  cost once its members had unbonded. Now the request changes only when both reports name a set no older than the head
  when it was made less its `maxAnchorLag` and, once it has settled, none accepted after that. These bounds are
  necessary for a set to have settled the request, not sufficient. What remains: a set in range whose validity window
  rules out the request can still void or taint it, a set accepted after an unanswered deadline can still void it,
  crediting exactly what `refund` would, and a roster that could have settled it can still taint it after its members
  unbond (the deterrent and finality items below).
- **A retired roster can freeze the registry only within thirty days of handing over (R68-O1, closed in r69 with four
  residuals).** The registry's own `reportEquivocation` accepts a body that conflicts with the accepted one at any
  accepted sequence after genesis, signed by `f + 1` of that set's predecessor roster. A freeze is permanent: the hub
  then refuses new requests and settlements, `refund` and `withdraw` still work, and recovery is a migration to a new
  deployment. Until r69 any such roster could freeze the registry, however old. Since r69 its evidence freezes only
  while the roster's publishers are the head's or stopped governing less than `EVIDENCE_WINDOW` (thirty days) ago,
  counted from the latest hand-over away from them; later evidence still slashes the keys that signed both sets, once
  per offence, and leaves the registry live. Under a nonzero bond floor the hand-over locks every outgoing member until
  the window closes, so a key that signed both sets keeps its floor at risk for as long as its evidence can freeze. The
  bound gives up a roster that equivocated, handed over and is found out more than thirty days later: its evidence then
  only slashes, and in Mode F or with no bond contract changes no state. Inside the window a conflicting quorum
  disjoint from the accepted set's signers still freezes the registry and slashes nobody. Four residuals remain: a
  genesis roster that never staked freezes for free inside its window; members whose last set had expired, and who
  asked to unbond before a late hand-over, freeze for free inside it, the lock only delaying their payout; a receipt
  can settle after the window of the roster that authorised its set, when evidence about that set only slashes; and at
  a zero floor such a set can itself stay valid after that window closes.

**Money.**
- **The equivocation deterrent is the signer's free stake when the evidence arrives (V20-O2, narrowed in r45).** A
  deployment sets a bond floor `F`; when it is nonzero the registry refuses a rotation that names a member holding less
  than `F` as slashable stake, refuses a set whose window ends more than thirty days after acceptance, and locks each
  member's stake until the set expires. A lock keeps the floor slashable, not merely unwithdrawn: unbonding under a
  lock cannot take a member below `F`, so a receipt's signers could not have moved what backed it out of the slasher's
  reach while their set governed receipts. The genesis set is the trust root and is exempt, `F` is a deployment
  parameter (at `F = 0` nothing is required of a member), and a deployment with a nonzero floor must name the registry
  a slasher. The bond records each proved offence — one key per
  (request, signer) — so a fault pays once: the first report takes the free stake it finds, and a re-deposit after
  that backs the signer's later receipts instead of being swept by a stale reporter (V20-O4, closed in r49). The
  record deliberately stays open when nothing was reachable, so evidence still collects once a reservation
  is answered after a later deposit, unbond cancellation or reservation release (a discharge pays the reservation out
  and a lock expiry only lifts the unbond floor), and a later report naming a key the first pair did not prove still
  slashes it. The
  first nonzero report settles the record whoever files it: a signer can report itself through a second address
  while its free stake sits near the floor, and an honest finder later gets nothing even after the rest of the
  stake comes free. The floor and the burn remain the penalty, and a self-report never recovers more than the
  unburned fraction (r50). What
  remains is that one bond answers every offence of its signer: the floor guarantees a penalty for the offences it
  finds, not that a bond sized for one offence pays for many (V20-O4 narrowed).
- **Operators, who run the enclaves, are neither staked nor slashed (V15-O1).** Their output is checked, and only the
  attesters' bonds answer for a receipt.
- **An operator's control plane may itself be agent-run (new).** Model choice, price, liability cap and key provisioning are
  operator decisions, and by I-HITL's impossibility result a gate the agent can reach is not a gate [BVWZ+26]. CIF's
  structural answer today is that operators are neither staked nor slashed (V15-O1), so the risk is misattribution, not
  theft.
- **There is no fee market, and insurance is partial.** A consumer that acted on a result that is later tainted has no
  claim beyond the slashed stake of signers of both receipts, and none when the quorums are disjoint (V16-O3); since v21
  disjoint quorums no longer taint a settled tier-3 request (Section 5.5). At tier 3 a requester that acted at once is
  also covered up to `I + R` on a lie someone catches in time, and not at all on a lie nobody catches (Section 5.6).
- **A chain-abstraction layer can act before CIF settles (new).** Crossroads abstracts chains into a smart-contract layer:
  assets live as ERC-20s on one backend chain under a committee, and deposits are gated on finality, but access before
  finality is optimistic [AVJ26]. A consumer credited there on a receipt that later reads INDETERMINATE or INVALID has
  acted before CIF's own finality, and the receipt cannot repay it (Section 5.6).
- **Finality can be undone (V19-O9).** Equivocation evidence against a final request taints it and `isFinal` turns
  false; money already paid stays paid. A consumer that waits for `isFinal` (Section 5.6) can still see it reversed.
- **Payouts name addresses, and may name providers (V15-O4, closed).** A tier-1 or tier-2 receipt may carry up
  to sixteen payees — an address and a share in basis points each, summing to exactly 10,000 — bound by
  `payeesDigest`, the receipt's twentieth word: settlement pays that list, the first payee absorbing the
  rounding dust. Without a list the payout splits across the attesters' roster as before, and a tier-3
  receipt refuses one. Sub-contracting is modelled at settlement, not at admission: the hub does not check
  that a payee is an executor, and who may report stays the quorum's claim.
- **The indemnity, and the proportional part of the penalty, are capped at the escrow (V20-O5).** `indemnityBps` and
  `penaltyBps` are capped at 10,000; `minPenalty` can still raise `K` above the escrow.
- **Metering is signed, not proven, below tier 3.** A receipt pays for the units it reports, and the signing quorum
  authenticates that count. The game rules on the output, so a receipt with a correct output that over-reports its
  units cannot be disputed. A′ seeds such receipts at tier 3 and reports them apart from the false receipts it counts
  (Section 7.6). v22 closes this for tier 3:
  - a receipt that charges more than `ceil(steps / stepsPerUnit)` units is refused at settlement, and a tier-3D
    receipt the same way when its trace is supplied;
  - a *prefix claim* shows that the trace was final before its stated length, and a padded receipt then loses at once
    (cause `PADDED`); as with any claim won in time, the attester loses its liability `L` (Section 5).
  v22's own mutation rows test both (Section 7.2): 6 of 6 are killed for the
  bound and 12 of 12 for the prefix claim. A trace specification that reports zero
  steps per unit leaves units unbound, as in v21. Within the bound, units are not policed: the bound limits what a
  trace can charge, and does not prove that the trace was the work the requester wanted.
- **A settlement the bond cannot fund is a delay, not a loss.** An attester whose free stake is below `L + k*watch` at settlement makes the booking revert with the settle, so the receipt stays unsettled; past the request's deadline the hub's `refund` returns the whole escrow to the requester. Nothing forces the seat to top up, and nothing is lost but time.
  <!-- Sources: SPEC-RULES applied-1d506cde L477-483 (T3-20: the ceil rule, UnitsOverTrace, "a tier-3D receipt is
  bounded the same way when its trace is supplied", "A specification that reports zero leaves units unbound, as in
  v21"); T3-21 for the prefix claim. Keys: s7_numbers_r22 L492 (m1 = metering bound, m2 = prefix claim). -->

**Liveness and censorship (closing them is impossible without an inclusion assumption; Section 5.4).**
- **The defence is not passive (V20-O6).** Moves, `decide` and `settle` must be included by their deadlines, beyond a
  finite overtime reserve. Claims on one root from several addresses multiply the defender's work, each funded by its
  own opener.
- **Inclusion has a price (new).** Berger, Felten, Mamageishvili and Sudakov show that a fraud-proof move can be censored
  by bribing block proposers, and that the challenge period making such censorship unprofitable is a ratio of budgets,
  not an arithmetic constant, so `T_c` should be derived per deployment chain [BFMS25]. Their single-proposer model,
  one proposer per block, is the one CIF's inclusion fits; their multi-proposer variant is not claimed here.
- **A won claim is not proof of a wrong result (V20-O11).** A censor that keeps an honest defence off the chain wins the
  claim. No timeout rule can tell a censored defender from an absent one.

**Who checks (Section 6).**
- **A lie nobody wins against in time is not overturned (V20-O8, narrowed by v21 D14 and by v22 D1).**
  - The seats bound how often lying pays at equilibrium, and only when `(1 - r) * x < λ` (Section 6.3). They do not
    catch a given lie.
  - In v21, three kinds of receipt are left with no working seats and can still become VALID:
    - one whose draw nobody calls;
    - one whose seats all stay empty;
    - one whose draw comes so late after missed slots that its seats cannot commit (Section 6.1).
  - v22 fails closed. **[tested]** Rule D1, built as slice S5 and reviewed independently, means that a tier-3 receipt whose watch
    is incomplete never reads final and cannot close VALID. It ends INDETERMINATE at `T*`: the charge is refunded and
    the attester is unpaid. "Incomplete" covers the three kinds above, a draw refused after `T_c - C_min`, and on a
    rollup a word that never arrives.
  - A complete watch still lets a lie pass if the liar holds every seat (probability at most `x`) or if no honest
    seat checks. Section 6.3 bounds how often lies go unchallenged in its equilibrium, not either event.
  - A consumer that acts on the result before `isFinal` is not protected by either rule (Section 5.6).
- **The bound is an equilibrium of a one-shot model with risk-neutral seats.** The derivations are lead-derived and
  script-checked, not machine-proved. **[derived-and-script-checked]** The model pays a seat one `WATCH` per draw;
  the contracts pay a seat only for a claim it wins and slash none (`WatcherRegistry`), so the model's seat revenue is
  not the contract's, and every equilibrium figure above is read with that difference in view.
- **Drawn seats are public and can be bribed.** When the liar holds no seat, v22's pool raises the price about
  `k`-fold in one-shot play; it does not prohibit, and repeated play can lower the price. The `k`-fold figure is one-shot and assumes a static bribe budget. A deployment that secured its seats through an EigenLayer AVS would also inherit that system's premise, stated there as an assumption rather than a check: "We assume that all pre-existing operators are honest and cannot be bribed to corrupt the task" [ELSM24].
- **The draw's beacon is Ethereum L1's RANDAO,** biased by one bit per controlled proposer. The constructor accepts any
  `δ >= 2`; a deployment should choose at least four epochs, so that the proposers before the draw are not yet known
  when a liar that runs validators settles (Section 6.2). Likewise the registry's unbonding period should exceed the
  time from settlement to the last legal draw (under v22, to `T_c - C_min`); otherwise a watcher that asks out after a
  receipt settles can withdraw its bond before the draw, which still seats it (Section 6.1). The contract cannot detect
  a rollup, so keeping watchers to L1 is a deployment rule. Rollups need the v22 VRF
  variant, built in v22 slice S4: Chainlink VRF v2.5, one request per receipt, and a stake snapshot keyed to the
  rollup's own block height. Its operator, and whoever funds its subscription, can withhold a word. Under v22 that
  ends the receipt INDETERMINATE, never a re-roll and never paid. The withholding can still be selective, because the
  operator sees the word first. The bound `x` on a draw that seats only the liar survives it. Section 6.3's
  equilibrium does not when a lie gains at settlement (`G_a > 0`); it then needs an operator that does not withhold
  selectively (Section 6.2). A consumer that waits for `isFinal` never acts on a receipt whose word was withheld, since
  that receipt never reads final; one that acts at settlement acts on the lie either way (Section 5.6). On L1, a liar
  that can censor `draw` until it refuses (Section 6.2) gets the same abort.
- **The checkpoint does not prove that a seat computed anything,** and no seat is fined for silence. A fine for a
  missing commitment would not change that: a bribed seat can seal a commitment and then never claim.
- **The alert is not priced (new).** A drawn seat must learn it was drawn, and that notification layer sits outside
  Section 6.3's model and outside `k * W`. Alerting is a separate game with its own bounds and its own bribe [MBEJ26];
  no protocol here pays for it (Section 9.3).
- **A silence fine can be priced without naming the reporter (new).** Proof of Diligence reserves `R_w` per window: a
  correct fault report pays `R_w + d` and a wrong one forfeits `d`, so a report carries no attribution (§7.2), and its
  Lemma 7 prices `R_w` above the silent seat's pool share plus the dispute cost plus the lie's gain `G` [SRB+24]. CIF
  does not implement the channel.
- **A censor must block `draw` until it is no longer legal, and that moment is arithmetic (Section 6.2).** It is the
  earlier of two limits: the block bound (256 blocks after the draw block, or 8191 on the EIP-2935 path) and D1's
  cut-off `T_c - C_min`, which missed slots reach in fewer blocks. With full slots in header mode the 256-block bound
  comes first, because `T_c - C_min` lies at least `commitWindow - C_min` seconds after it — exactly that when
  `blockSeconds` is 12, more when it is larger. The 8191-block reach counts only when that gap exceeds 26.45 hours
  (7,935 more 12-second slots); otherwise it is a liveness margin, not extra censorship cost.
- **Three of the four aborts are the liar's to choose.** A seat that stays empty is the exception; a refused draw, a
  late draw and a withheld rollup word are aborts the liar can time. A consumer that acts at settlement acts on the lie
  in all four cases; only one that waits for `isFinal` is spared (Section 5.6).
- **Watchers cost an honest attester too.** A VALID receipt keeps `k * W` reserved until `closeWatch`, and a censored
  defence can cost it `L + k * W` (Section 6.1).
- **A party that checked can leak the fault off chain before `T_c`.**
- **A′ is an operational run, not a measurement of the equilibrium.** Attester, watcher and keeper are separate
  processes on a local devnet that share no memory and exchange only published bytes, and the watcher must find each
  false receipt by re-executing it; the run shows the loop works end to end (Section 7).

**Engineering bounds.**
- **Two contracts sit just under EIP-170's limit (Section 7.3).** Any larger feature in either needs a split or a
  library.
- **A trace has at most `2^32 − 1` steps.** Larger computations need a two-level game, which is measured off chain only.
- **The game's exhaustive check is bounded (Section 4.2).** It enumerates every opponent strategy for every step
  function only up to length 3 (2 with time), seeded random step functions up to length 33 (8 with time), over a
  three-symbol state alphabet with a one-unit bond. Longer traces and richer states rest on the argument of Section 4.2
  and on the fuzz tests. **[tested]**
- **What the rules pin down is measured, not complete.** **[measured]** The blind suites kill 462 of 884
  rows, and 456 once their checks of unnamed errors and events are relaxed (Section 7.2), an upper bound
  on the kills that rest on the rules alone. 170 survivors sit in code no slice covered
  (`Qvm2TraceSpec`, `QvmTraceSpec`, `ToyVM` and `TreasuryGuard`). Those rules have no blind suite yet: Appendix A.1 lists each of r26's 113 rules with the line that enforces it, where one line does, and, for 71 of them, names a blind test that a killed mutant at that line exercises; the rest are listed with the reason no test reaches them, 15 lines that no blind mutant mutates, 17 whose mutants all survived, and 10 rules that no single line enforces. The appendix and its index are r26's: they do not cover the rules added since, and their lines are r26's (Appendix A).
- **The rules leave seven things to the reader** (`design-v22/INDEP-SURVIVORS.md`; found by the blind writers, not by
  us). The writers marked each place they had to choose with an `AMBIGUOUS` note: 100 whole-word markers in 25 of the 26 test files, 99 in comments and one in a runtime diagnostic. A marker is not necessarily a distinct question, and the public bytes do not establish how many of the notes a rule already decided.
  <!-- ambig_markers: check_numbers counts whole-word `AMBIGUOUS` markers in the release tree's
  contracts/test-indep/*.t.sol (100 markers, 25 of 26 files, 99 inside comments and 1 inside a string literal on a
  require/revert line, none in bare code). Earlier drafts also
  assigned each note a class from a lab record that is not shipped; the public bytes do not establish those
  adjudications, so the text states only the markers. The lead-in's seven counts the seventh bullet, spec_gaps_more,
  which adds the gaps v22 records but does not close. -->
  - **Which error a refusal raises.** SPEC-RULES names an error only where a rule fixes it. v22 adds a paragraph to
    the rules' preamble: where a rule names an error, the revert carries it and its arguments mean what its declaration
    names them; any other refusal may revert with any error. A test that expects an unnamed error tests the reference
    deployment, not conformance.
  - **What an error carries.** The rules named `DrawExpired` but not its argument, the window's last block. The same
    paragraph settles it.
  - **A number the rules name but do not give.** A VRF request "that cannot be forwarded `requestGas` plus the margin"
    is refused, but the rules never said what the margin is. v22 defines the word by what it guarantees: the request
    always gets its full `requestGas`, or `open` reverts. The threshold itself (20,000 gas kept beyond `requestGas`,
    after EIP-150 holds back a 64th of the gas left) is the reference deployment's, and no test from outside can pin it.
    <!-- 20,000 and 63/64 are source constants, not receipt numbers: check_numbers' DERIVED vrf_margin (r2 draft
    4a57992b) checks WatcherRegistry.sol:114 (`VRF_GAS_MARGIN = 20_000`) and :514 (`g - g / 64`) in the tree. -->
  - **A claim stated too broadly.** C-T3-22 said "every discharge burns at least `minPenalty`". Since v21, paying a
    watch seat discharges without a burn. The row now says "every discharge of a receipt's liability". Its conclusion,
    that a coalition holding every role loses `K` on every invalid receipt, held throughout.
  - **An encoding the rules point to but do not write.** The rules prove a trace leaf into the receipt's evidence
    root and check a signature over the receipt digest, but said only that encodings are in `contracts/src/CifTypes.sol`. The four
    writers of the first tier-3 slices hashed the leaf without its domain tag. v22 writes the leaf hash, the receipt
    digest and the three domain tags the tier-3 rules use into the rules (the fourth, the prefix claims' own tag, is
    spelled out where v22 adds the prefix claim, in T3-21). The two tier-3 slices written after the same text reached
    their packets, as an erratum, hash the leaf with its tag.
    <!-- T3-A..D wrote before the G5 erratum; T3-E and T3-F after it (T3-F's D_LEAF_TRACE, NOTES L600). Re-check both
    files at assembly. -->
  - **Which refusal wins, and which events count.** Some tests fed one call an input that breaks two rules and
    expected the reference's order, and others expected events no rule names (Section 7.2 counts those). v22's
    preamble says a call that breaks several rules may report any of them unless the rules order the checks, and that
    only named events are required.
  - **The gaps v22 records but does not close.** The suite's record names five: `seat` in the WR-3 commitment preimage (the seat's index or the watcher's address); `finalize` at exactly `settledAt + finalityWindow`; the refusal for a draw on a watch whose VRF request was skipped; the requester's `I` in a padded prefix loss, where the rules leave open whether it comes from the request's escrow or the held charge; and the zero-trace-root refusal for a deferred profile, which a deployment with `deferredSpecId == 0` cannot exercise. Each removed test is listed with its reason in `design-v22/INDEP-SUITE.md`, one further check rests on a false bound in the registry's API notes (`F-IS9-1`), and r23 states each rule and restores the tests with fresh blind slices.

**What a reader can check without us.** This edition serves its own reproduction kit beside this file: `repro/`
holds the section files the assembler reads, the assembler, the number-gate baseline this edition bound, the
five economics models with their served outputs, the gas benches with their receipts, and `repro/EDITION.json`.
`sh repro/RUN-ONE-COMMAND.sh` reassembles this markdown byte for byte, regenerates the five model outputs, and
re-checks this file's significant numbers against the baseline, using `python3` and `curl` and nothing else. Its
gas row re-runs the three benches Section 4.4's figures come from and compares the fresh receipts with the pinned
ones line for line; that row needs `forge` 1.5.1-stable and `solc` 0.8.26, which the kit does not ship, and says
SKIP without them. It does not cover the trace and latency rows or the mutation series: those need the private
release tree and its model runtimes and remain reproducible only in the lab.

**What would change our mind.** The design's central bet is that exact integer execution is cheap enough to answer
natively at settlement and to re-execute in a dispute. C′ already showed that committing a trace at settlement is not
cheap, which is why tier 3D exists. C″'s registered gates tested the bet's first half, answering natively at settlement,
and all three passed for one classifier on one host (Section 7.5).

None of the three covers the final-state hash that a tier-3D trace leaf commits at settlement (Section 7.5).

The bet's second half is bounded by its inputs and measured only in part: Section 7.5's clock puts a trace built this
late inside the deferred game's deadlines, and the game settles on a real clock rather than `vm.warp` at the toy's size
and, in a 22-round run, at the paper's own round count too (Section 7.5). What that game cannot show is the paper's own
trace and its cost under load, or a replay stopped short of the halt. Two results would change our mind: a larger model whose native executor misses D2's bar (ten times native int8 at the 95th percentile), or
a game under load whose replay misses its turn window.

<!-- TEMPLATE (lead, 2026-11-13T09:59Z). Rendered by `tools/s7_numbers.py`; every number is a key. It adds no claim:
each sentence restates Sections 3-10. The references moved here from Section 9 unchanged. -->

## 11. Conclusion

Acting on a model's answer and knowing that the answer is right can be separated. A tier-3 receipt is usable when it
settles, by a requester whose loss on a false answer is within what the liability repays, provided someone plays the
game against a lie (Section 5.6). It is also a stake-backed claim about one exact integer computation, which
anyone who holds the model and the input can void during the finality window. Four parts make that claim enforceable:
- an integer machine whose steps the chain checks (Section 3);
- a bisection game whose duration bound is frozen into the receipt's horizon at settlement (Section 4);
- a liability booked at settlement that repays the requester the hub recorded (Section 5);
- watchers drawn after settlement and paid only for claims they win (Section 6).

Section 9 places each part among its relatives. What we did not find in the sources we read is the binding: the
dispute's terms are derived from the inference receipt the attester signed, and its outcome moves the liability that
receipt reserved.

The evidence is local and small. A published
classifier, converted to integers, stays within the registered one-point margin of the source's accuracy, though it
blocks more benign inputs, and our machine reproduces it exactly on 1,038 inputs.
A native executor of the same integers (C″) passed its three preregistered gates, for exactness, latency and memory, and an end-to-end run of the watcher network (A′) passed its five (Sections 7.5 and 7.6). What remains is scale and liveness: a trace built only on challenge must meet the game's
deadlines, the final-state hash a tier-3D receipt commits must be produced natively, and a larger model's native
executor must stay within D2's bar of ten times native latency. v22, released with this edition, adds the rollup
beacon, metering by the trace and the fail-closed draw; its private draw is designed, not built (Section 10). The
deployment choice is direct or forwarder: direct mode is the strong path — the hub and registry verify the quorum
themselves and signers are slashable; forwarder mode defers quorum verification to the KeystoneForwarder and carries
the three stated Section-10 limits (no rotation rule, no slashable signers, no DON-config-change evidence), each
pinned by a test. The provider sub-payment — up to sixteen payees in the receipt, bound by its twentieth word — is built in
this edition: settlement splits the payout by the list, the roster path stays the default, and a tier-3
receipt refuses one (Section 10).

## References

- [ABB+24] M. M. Alvarez et al. BoLD: Fast and Cheap Dispute Resolution. AFT 2024; arXiv:2404.10491.
- [ACC+26] P. Anchuri, M. Campanelli, P. Cesaretti, R. Gennaro, T. M. Jois, H. S. Kayman, T. Ozdemir. Towards Verifiable
  AI with Lightweight Cryptographic Proofs of Inference. IACR ePrint 2026/541.
- [APP+26] D. Ribeiro Alves, V. Patankar, M. Pereira, J. Stephens, N. Vaziri, S. Kannan. EigenAI: Deterministic
  Inference, Verifiable Results. arXiv:2602.00182, 2026 (v1 read 2026-11-14).
- [ASA+25] A. Arun et al. Verde: Verification via Refereed Delegation for Machine Learning Programs. arXiv:2502.19405, 2025.
- [AVJ26] J. Austgen, D. Vilardell, A. Juels. Crossroads: A Smart Contract Layer for Chain-Abstracted Assets.
  arXiv:2607.06525, 2026 (read 2026-12-11).
- [BAR26] Baranos. Baranos docs: overview, and watcher and challenger guide (DCG unified document format v1,
  specification revision 7). https://baranos-docs.pages.dev/ (read 2026-11-12 and 2026-11-14); and the Baranos
  homepage, https://www.baranos.ai/ (read 2026-11-14).
- [BBS26] L. Bindschaedler, Q. Botha, C. Siebenbrunner. Bonded Recourse for Smart-Contract Settlement of Compensable
  Agent Side Effects. arXiv:2609.01939, 2026 (abstract and HTML read 2026-11-16).
- [BFMS25] B. Berger, E. W. Felten, A. Mamageishvili, B. Sudakov. Economic Censorship Games in Fraud Proofs.
  EC '25; arXiv:2502.20334, 2025 (v1 HTML read 2026-12-11).
- [BMP21] M. Barboni, A. Morichetta, A. Polini. SuMo: A Mutation Testing Strategy for Solidity Smart Contracts.
  arXiv:2105.03626, 2021 (abstract read 2026-11-15).
- [BVL+26] S. Breckenridge, D. Vilardell, D. Leung, A. Fábrega, J. Austgen, F. Koushanfar, A. Juels. πCreds: Privately
  Inferred Credentials. arXiv:2606.03771, 2026 (abstract read 2026-12-11).
- [BVWZ+26] S. Breckenridge, D. Vilardell, W. Wang, F. Zhang, A. Juels. I-HITL: Inalienable Human-in-the-Loop.
  arXiv:2610.35835, 2026 (v4; read 2026-12-11).
- [CAN26] N. Cankaya. Bit-Exact AI Inference Verification Without Performance Tradeoffs. arXiv:2606.00279, 2026 (read
  2026-11-24).
- [Cer] Certora. Gambit: Mutant Generation for Solidity, and Using Gambit with the Prover. Certora Prover
  Documentation. https://docs.certora.com/en/latest/docs/gambit/gambit.html and
  https://docs.certora.com/en/latest/docs/gambit/mutation-verifier.html (read 2026-11-15).
- [CHE26] T.-R. Chen. The Integer Alibi: Localizing Cross-Kernel Divergence in INT8-Quantized LLM Inference.
  arXiv:2608.13756, 2026 (abstract read 2026-11-15).
- [CJJYK26] L. Cooper, S. Jeong, H. Jeon, J. Young, H. Kim. Accelerating the Mitigation of LLM Inference Nondeterminism
  Across GPU Architectures. arXiv:2609.25624, 2026 (abstract read 2026-11-15).
- [CL26] Chainlink Labs. Chainlink Confidential AI Attester Demo: API Documentation (ETHGlobal New York 2026).
  https://confidential-ai-dev-preview.cldev.cloud/docs (read 2026-11-12).
- [CRR13] R. Canetti, B. Riva, G. N. Rothblum. Refereed delegation of computation. Information and Computation 226:16–36,
  2013. doi:10.1016/j.ic.2013.03.003.
- [CSYW24] KD Conway, C. So, X. Yu, K. Wong. opML: Optimistic Machine Learning on Blockchain. arXiv:2401.17555, 2024.
- [DCER25] M. De Rossi, D. Crapis, J. Ellis, E. Reppel. ERC-8004: Trustless Agents. Ethereum Improvement Proposals,
  Standards Track (ERC), draft, created 2025-08-13. https://eips.ethereum.org/EIPS/eip-8004 (read 2026-12-05).
- [DIF26] A. Karvonen, D. Reuter, R. Rinberg, L. Marks, A. Garriga-Alonso, K. Warr. DiFR: Inference Verification
  Despite Nondeterminism. arXiv:2511.20621, 2025 (read 2026-11-24).
- [EELS] ethereum/execution-specs, commit f877e85a. https://github.com/ethereum/execution-specs (read 2026-11-15).
- [EIG26] EigenCloud. Deterministic Inference Is Here: How EigenAI Makes Every AI Output Verifiable. 23 January 2026.
  https://www.eigenlabs.org/blog/deterministic-ai-inference-eigenai/ (read 2026-11-12).
- [EL25] Eigen Labs. Redistribution is Live on Mainnet. 22 July 2025.
  https://www.eigenlabs.org/blog/redistribution-is-live-on-mainnet/ (read 2026-11-14).
- [ELSM24] Eigen Labs. Introducing the EigenLayer Security Model: A Novel Approach to Operating and Securing
  Decentralized Services. 10 September 2024.
  https://www.blog.eigenlayer.xyz/introducing-the-eigenlayer-security-model (read 2026-12-11).
- [EZKL] zkonduit. ezkl. https://github.com/zkonduit/ezkl (README read 2026-11-11).
- [FP26] FlashProve authors. What is not hidden. Source revision `9e2bdd8`, read 2026-12-04.
  https://github.com/anthropics/FlashProve/blob/9e2bdd8ff5bf9c62f18263d7dac189b0400b260c/docs/what-is-not-hidden.md
- [FVTB26] T. Fossati, E. Voit, S. Trofimov, H. Birkholz. EAT Attestation Results. Internet-Draft
  draft-ietf-rats-ear-07, IETF RATS working group, 27 November 2026, work in progress.
  https://www.ietf.org/archive/id/draft-ietf-rats-ear-07.txt (read 2026-12-05).
- [GHL+26] N. Gailly, I. Hishon-Rezaizadeh, T. Liu, N. Mainardi, D. Papadopoulos, C. Papamanthou, C. Pappas,
  S. Srinivasan, Z. Youell, Y. Zhang. DeepProve: Verifiable End-to-End Large Language Model Inference. IACR ePrint
  2026/1112.
- [GHMVZ17] Y. Gilad, R. Hemo, S. Micali, G. Vlachos, N. Zeldovich. Algorand: Scaling Byzantine Agreements for
  Cryptocurrencies. SOSP 2017.
- [GZC+20] H. Gu, J. Zhang, M. Chen, T. Wei, L. Lei, F. Xie. Specification-Driven Conformance Checking for
  Virtual/Silicon Devices Using Mutation Testing. IEEE Transactions on Computers, published online 6 August 2020;
  doi:10.1109/TC.2020.2988906 (abstract read 2026-11-15).
- [HTCF26] C. Hua, T. Tsuchiya, N. Christin, G. Fanti. Holding Agents Accountable with Verifiable Agent Insurance.
  arXiv:2610.18230, 2026 (v1 read 2026-11-14).
- [IP26] Inference Proofs. FlashProve benchmark, release v1.0, Cost and Integrity sections and confidentiality
  assessment. https://www.inferenceproofs.ai/p/flashprove (read 2026-12-04).
- [JDRH26] S. Jeong, G. Dan, S. Ryu, S. Hwang. SpecTrum: Specification-Guided Differential Fuzzing for Ethereum
  Consensus Clients. arXiv:2608.17738, 2026 (abstract read 2026-11-15).
- [KGCWF18] H. Kalodner, S. Goldfeder, X. Chen, S. M. Weinberg, E. W. Felten. Arbitrum: Scalable, private smart
  contracts. USENIX Security 2018.
- [KGYMK21] S. Kim, A. Gholami, Z. Yao, M. W. Mahoney, K. Keutzer. I-BERT: Integer-only BERT Quantization. ICML 2021;
  arXiv:2101.01321.
- [Lan23] D. Landis. Incentive Non-Compatibility of Optimistic Rollups. arXiv:2312.01549, 2023 (v3 HTML read
  2026-12-11).
- [Lee25] S. Lee. Hollow Victory: How Malicious Proposers Exploit Validator Incentives in Optimistic Rollup Dispute
  Games. arXiv:2504.05094, 2025 (abstract read 2026-11-16).
- [LNL25] S. Lee, D.-H. Nguyen, D. Lee. (Im)possibility of Incentive Design for Challenge-based Blockchain Protocols.
  arXiv:2512.20864, 2025 (v2 HTML read 2026-12-11).
- [LQ+26] X. Liang, R. Qin, J. Li, B. Pan, F. lin, C. Li, S. Guan, J. Hao. On-Chain LLMs: Architectures, Applications,
  and Challenges. Preprints of the 23rd IFAC World Congress (Busan), 2026 (whole PDF read 2026-11-16).
- [LTKS15] L. Luu, J. Teutsch, R. Kulkarni, P. Saxena. Demystifying Incentives in the Consensus Computer. CCS 2015; IACR
  ePrint 2015/702.
- [LY26] Y. Lim, S. Yong. Seal, Then Sample: Sampled Layerwise Proofs for Verifiable LLM Inference from GPT-2 to 70B.
  arXiv:2609.27367, 2026 (abstract read 2026-11-15).
- [MBEJ26] M. Mouallem, L. Breidenbach, I. Eyal, A. Juels. Resilient Alerting Protocols for Blockchains.
  arXiv:2602.10892, 2026 (v5, 14 July 2026; read 2026-12-11).
- [MCE+25] M. Mirkin, H. Chen, O. Eitan, G. Granot, I. Eyal. Arbigraph: Verifiable Turing-Complete Execution Delegation.
  IACR ePrint 2025/710.
- [MER+26] B. Merbaum, M. A. Raeisi, W. Wang, C. Papamanthou, K. Sotiraki, F. Zhang. Maverick: Private and Verifiable
  LLM Inference Made Practical via Matrix–Vector Multiplication Delegation. arXiv:2609.10264 (v2, 23 November 2026);
  ePrint 2026/1955 (read 2026-11-25).
- [MF23] A. Mamageishvili, E. W. Felten. Incentive Schemes for Rollup Validators. arXiv:2308.02880, 2023.
- [NCT24] D. Nehab, G. Coutinho de Paula, A. Teixeira. Dave: a decentralized, secure, and lively fraud-proof algorithm.
  arXiv:2411.05463, 2024.
- [NVD26] NVIDIA. NVIDIA Attestation Suite documentation: NRAS, RIM Service and OCSP.
  https://docs.nvidia.com/attestation/index.html (read 2026-12-11).
- [ODP+25] J. M. Ong et al. TOPLOC: A Locality Sensitive Hashing Scheme for Trustless Verifiable Inference. ICML 2025,
  PMLR 267:47196–47211; arXiv:2501.16007.
- [OPM26] Nockchain. zkVM research page and LIMITS.md (Lean 4.35.0, tag rel5.4). https://www.nockchain.org/research/zkvm
  (read 2026-11-16; verified against the page 2026-11-17).
- [PAY+21] J. Park, S. An, D. Youn, G. Kim, S. Ryu. JEST: N+1-version Differential Testing of Both JavaScript Engines
  and Specification. arXiv:2102.07498, 2021 (abstract read 2026-11-15).
- [PCC24] Apple. Private Cloud Compute: A new frontier for AI privacy in the cloud. 10 June 2024.
  https://security.apple.com/blog/private-cloud-compute/ (read 2026-12-11).
- [QDZLZ26] J. Qin, A. Du, D. Zhang, M. Lentz, D. Zhuo. Vosti: Specifying, Implementing, and Verifying Deterministic
  LLM Inference. arXiv:2609.38981, 2026 (abstract read 2026-11-15).
- [QRCL26] X. Qi, P. Reviriego, J. Conde, S. Liu. BlockLock: Reproducible LLM Inference with Fixed Batch Geometry.
  arXiv:2611.06977, 2026 (abstract read 2026-11-15).
- [RAC+26] R. Rinberg, A. Allain, A. Chiesa, M. Christ, R. Dalal, G. Fenzi, B. Mayer, G. Weissenberg. Progress on provable
  inference for large language models (FlashProve). Anthropic, 2 November 2026.
  https://www.anthropic.com/research/provable-inference (read 2026-11-12).
- [RAC+26b] R. Rinberg, A. Allain, A. Chiesa, M. Christ, R. Dalal, G. Fenzi, B. Mayer, G. Weissenberg. FlashProve: an
  open-source library for provable inference (technical report). Anthropic, November 2026.
  https://www.anthropic.com/document/flashprove-technical-report (read 2026-11-14).
- [RFC9334] H. Birkholz, D. Thaler, M. Richardson, N. Smith, W. Pan. Remote ATtestation procedureS (RATS) Architecture.
  RFC 9334, IETF, January 2023. https://www.rfc-editor.org/rfc/rfc9334.txt (read 2026-12-05).
- [RFC9381] S. Goldberg, L. Reyzin, D. Papadopoulos, J. Včelák. Verifiable Random Functions (VRFs). RFC 9381, IRTF,
  August 2023. https://www.rfc-editor.org/rfc/rfc9381.txt (read 2026-11-12).
- [SLZ24] H. Sun, J. Li, H. Zhang. zkLLM: Zero Knowledge Proofs for Large Language Models. CCS 2024; arXiv:2404.16109.
- [SOL26] T. Solberg. Sable: A Small-Field Sumcheck Argument for Bit-Exact Inference of Large Language Models.
  arXiv:2611.14083, 2026 (abstract read 2026-11-15).
- [Son26] L. Song. FlashProve-Next: Verifiable Inference for Production LLM APIs. arXiv:2611.33741, 2026
  (v2 read 2026-12-11).
- [SRB+24] P. Sheng, R. Rana, S. Bala, H. Tyagi, P. Viswanath. Proof of Diligence: Cryptoeconomic Security for
  Rollups. arXiv:2402.07241, 2024 (v2 HTML read 2026-12-11).
- [TR17] J. Teutsch, C. Reitwießner. A scalable verification solution for blockchains. 2017; arXiv:1908.04756.
- [TSY26] B. Tsyrulnikov. Attested Inference Receipt (AIR): A COSE/CWT Profile for Confidential AI Inference.
  Internet-Draft draft-tsyrulnikov-rats-attested-inference-receipt-02 (individual submission), 5 July 2026, work in
  progress. https://www.ietf.org/archive/id/draft-tsyrulnikov-rats-attested-inference-receipt-02.txt (read 2026-12-05).
- [VER26] K. Wang, Z. Zhao, X. Song, Z. Li, L. Xia, C. Tong, B. Shi, W. Qu, E. Yang, L. Ai. VeriLLM: A Lightweight
  Framework for Publicly Verifiable Decentralized Inference. arXiv:2509.24257, 2025 (read 2026-11-24).
- [XXW26] Y. Xia, W. Xu, T. Wang. Infrastructure for Verifiable AI: Where Proof Costs Go and How Hardware Can Help.
  arXiv:2611.17042, 2026 (read 2026-12-11).
- [ZWT+24] Y. Zhang, S. Wang, S. Tan, X. Liu, C. C. Moallemi, R. A. Popa. Proof of Sampling: A Nash Equilibrium-Based
  Verification Protocol for Decentralized Systems. arXiv:2405.00295, 2024 (v3 2025).
- [ZYC+26] S. Zhao, J. Yang, Q. Chen, J. Hu, J. Zheng, G. Chen, X. Chen. CoRun: Padding is Simple and Efficient for
  Deterministic LLM Inference. arXiv:2608.14376, 2026 (abstract read 2026-11-15).

## Appendix A. Normative rules index

<!-- generated by tools/appendix_rules.py from SPEC-RULES.md sha256 e2a4fd673f56a1d5… (r26's); rule ids compared with this edition's SPEC-RULES.md sha256 f5c6dfa23401b66e…; do not edit by hand -->

In r26's release, `SPEC-RULES.md` states 113 rules by id. A conforming implementation refuses (reverts) any call that would violate one; the four properties (P) must hold over any sequence of calls, and fuzz and invariant tests check them. The seat-pool (SP) and watcher-slot (ZS) rules state what v22's payouts and slots must produce. The rules constrain transitions and their guards, and `SPEC-RULES.md` states the rest of the ABI's view surface as out of scope: a getter no rule names is not constrained here and its correctness is not claimed, so a suite that requires one particular unnamed getter tests the reference deployment rather than these rules. The table lists the rules by family and names the section of this paper that explains each family. This edition's `SPEC-RULES.md` states 116 rules: REG-5a, REG-5b and REG-10c were added after r26. This appendix is r26's: its tables do not cover a rule added since, and its anchored lines are lines of r26's release tree; 8 of the 20 contract source files differ between r26's release and this edition.

| Family | Rules | Ids | Paper section |
|---|---|---|---|
| Signatures (SIG) | 5 | SIG-1, SIG-2, SIG-3, SIG-4, SIG-5 | 2 |
| Registry (REG) | 14 | REG-1, REG-2, REG-3, REG-4, REG-5, REG-6, REG-7, REG-8, REG-9, REG-10, REG-10a, REG-10b, REG-11, REG-12 | 2 |
| Hub: request (HUB-R) | 6 | HUB-R1, HUB-R2, HUB-R3, HUB-R4, HUB-R5, HUB-R6 | 2 |
| Hub: settle (HUB-S) | 12 | HUB-S1, HUB-S2, HUB-S3, HUB-S4, HUB-S5, HUB-S6, HUB-S7, HUB-S8, HUB-S9, HUB-S10, HUB-S11, HUB-S12 | 2, 5 |
| Hub: money (HUB-M) | 5 | HUB-M1, HUB-M2, HUB-M3, HUB-M4, HUB-M5 | 5 |
| Hub: delivery (HUB-D) | 4 | HUB-D1, HUB-D2, HUB-D3, HUB-D4 | 2 |
| Hub: evidence (HUB-E) | 3 | HUB-E1, HUB-E2, HUB-E3 | 2 |
| Hub: stake (HUB-X) | 9 | HUB-X1, HUB-X2, HUB-X3, HUB-X5, HUB-X4, HUB-X6, HUB-X7, HUB-X8, HUB-X9 | 5 |
| Dispute bisection (RE) | 12 | RE-1, RE-2, RE-3, RE-4, RE-5, RE-6, RE-7, RE-8, RE-9, RE-10, RE-11, RE-12 | 4 |
| Tier 3 bound to receipts (T3) | 26 | T3-1, T3-2, T3-3, T3-4, T3-5, T3-6, T3-7, T3-8, T3-9, T3-10, T3-11, T3-12, T3-13, T3-14, T3-15, T3-16, T3-17, T3-18, T3-19, T3-20, T3-21, T3-22, T3-23, T3-24, T3-25, T3-26 | 4, 5, 6 |
| Properties (fuzz and invariants) (P) | 4 | P1, P2, P3, P4 | 7 |
| Seat pool (v22) (SP) | 6 | SP-1, SP-2, SP-3, SP-4, SP-5, SP-6 | 6 |
| Watcher slots (v22) (ZS) | 7 | ZS-1, ZS-2, ZS-3, ZS-4, ZS-5, ZS-6, ZS-7 | 6 |

### A.1 Where each rule is enforced, and what blind test reaches it

The index behind this table anchors 103 of the 113 rules to one line of r26's release tree each and refuses an anchor whose quote differs from that line; r26's release also ships that check, so `python3 mutation/check_anchors.py` re-reads every quote from that tree and exits 0 only when the index, the anchors and the tree agree. For 71 rules a mutant the blind suites killed mutates the anchored line, and the third column names one (a mutant at that line that survived is never named there); the published index gives that mutant's killing tests. The remaining 42 rules have no such mutant: 15 anchored lines that no blind mutant mutates, 17 whose mutants all survived, and 10 rules that no single line enforces, each with the reason the index records. Test names are too long for this table; `mutation/RULE-INDEX.json` in r26's release and the r23 index on the website, which differs from it only in 19 anchors, carry them, with the attack that becomes possible if the rule is absent.

| Rule | Enforced at | Killed mutant at that line |
|---|---|---|
| SIG-1 | `ReportLib.sol:91` | L02 |
| SIG-2 | `ReportLib.sol:96` | none |
| SIG-3 | `ReportLib.sol:106` | L03 |
| SIG-4 | `ReportLib.sol:44` | none |
| SIG-5 | no single line | none |
| REG-1 | `AnchorSetRegistry.sol:91` | R43 |
| REG-2 | `AnchorSetRegistry.sol:266` | R11 |
| REG-3 | `AnchorSetRegistry.sol:98` | R41 |
| REG-4 | `AnchorSetRegistry.sol:211` | R37 |
| REG-5 | `AnchorSetRegistry.sol:219` | R01 |
| REG-6 | `AnchorSetRegistry.sol:122` | none |
| REG-7 | `AnchorSetRegistry.sol:124` | R15 |
| REG-8 | no single line | none |
| REG-9 | `AnchorSetRegistry.sol:136` | R25 |
| REG-10 | `AnchorSetRegistry.sol:164` | R30 |
| REG-10a | `AnchorSetRegistry.sol:170` | R33 |
| REG-10b | `AnchorSetRegistry.sol:249` | none |
| REG-11 | `AnchorSetRegistry.sol:199` | R35 |
| REG-12 | `AnchorSetRegistry.sol:219` | R01 |
| HUB-R1 | `InferenceHub.sol:191` | H59 |
| HUB-R2 | `InferenceHub.sol:219` | H71, V11 |
| HUB-R3 | `InferenceHub.sol:221` | none |
| HUB-R4 | `InferenceHub.sol:223` | H61 |
| HUB-R5 | `InferenceHub.sol:214` | H60 |
| HUB-R6 | `InferenceHub.sol:205` | none |
| HUB-S1 | `InferenceHub.sol:289` | none |
| HUB-S2 | `InferenceHub.sol:292` | none |
| HUB-S3 | `InferenceHub.sol:336` | H05 |
| HUB-S4 | `InferenceHub.sol:340` | H07 |
| HUB-S5 | `InferenceHub.sol:352` | H14 |
| HUB-S6 | `InferenceHub.sol:362` | none |
| HUB-S7 | `InferenceHub.sol:365` | none |
| HUB-S8 | `InferenceHub.sol:381` | none |
| HUB-S9 | `InferenceHub.sol:403` | none |
| HUB-S10 | `InferenceHub.sol:409` | H34, H35 |
| HUB-S11 | `InferenceHub.sol:260` | H67 |
| HUB-S12 | `InferenceHub.sol:293` | none |
| HUB-M1 | `InferenceHub.sol:424` | H40 |
| HUB-M2 | `InferenceHub.sol:440` | H37 |
| HUB-M3 | `InferenceHub.sol:621` | none |
| HUB-M4 | `InferenceHub.sol:471` | H41, H43 |
| HUB-M5 | no single line | none |
| HUB-D1 | `InferenceHub.sol:459` | H46 |
| HUB-D2 | `InferenceHub.sol:451` | H44 |
| HUB-D3 | `InferenceHub.sol:485` | H49 |
| HUB-D4 | `InferenceHub.sol:660` | H50 |
| HUB-E1 | `InferenceHub.sol:538` | none |
| HUB-E2 | `InferenceHub.sol:522` | H51 |
| HUB-E3 | `InferenceHub.sol:583` | none |
| HUB-X1 | `AttesterBond.sol:154` | B10, S4.row4.slash_reserved |
| HUB-X2 | `AttesterBond.sol:133` | none |
| HUB-X3 | `AttesterBond.sol:314` | B12 |
| HUB-X5 | `InferenceHub.sol:590` | none |
| HUB-X4 | `AttesterBond.sol:267` | B06 |
| HUB-X6 | `AttesterBond.sol:232` | V24 |
| HUB-X7 | `AttesterBond.sol:243` | V147 |
| HUB-X8 | `AttesterBond.sol:141` | S4.bond.setreserver_after_freeze, S4.bond.setreserver_twice |
| HUB-X9 | `AttesterBond.sol:254` | S4.d11.deposit_cap_strict, S4.d11.deposit_no_cap |
| RE-1 | `DisputeBisection.sol:220` | V30 |
| RE-2 | `DisputeBisection.sol:318` | D20, D49 |
| RE-3 | `DisputeBisection.sol:350` | D17, D50 |
| RE-4 | `DisputeBisection.sol:408` | D02, D04 |
| RE-5 | `DisputeBisection.sol:429` | D10, D39 |
| RE-6 | `DisputeBisection.sol:222` | D15 |
| RE-7 | no single line | none |
| RE-8 | `DisputeBisection.sol:544` | D12 |
| RE-9 | `DisputeBisection.sol:529` | D95, D96 |
| RE-10 | `DisputeBisection.sol:516` | D16.DB.lateness_not_spent, D38 |
| RE-11 | `DisputeBisection.sol:486` | S4.rd.horizon_no_decide_turn, S4.rd.horizon_one_turn |
| RE-12 | `DisputeBisection.sol:466` | none |
| T3-1 | `ReceiptDispute.sol:280` | V40 |
| T3-2 | `InferenceHub.sol:200` | V01 |
| T3-3 | `ReceiptDispute.sol:413` | none |
| T3-4 | `ReceiptDispute.sol:866` | V54 |
| T3-5 | `ReceiptDispute.sol:562` | V22.M2.defend_skip, V68 |
| T3-6 | `DisputeBisection.sol:353` | D18 |
| T3-7 | `ReceiptDispute.sol:623` | none |
| T3-8 | `InferenceHub.sol:491` | none |
| T3-9 | `ReceiptDispute.sol:782` | none |
| T3-10 | `ReceiptDispute.sol:800` | S4.rd.claimid_no_challenger, V128, V129 |
| T3-11 | `ReceiptDispute.sol:726` | S4.rd.canfinalize_any_status, S4.row5.zero_claims_valid |
| T3-12 | `ReceiptDispute.sol:751` | none |
| T3-13 | `ReceiptDispute.sol:709` | S4.rd.close_accepts_indeterminate, S4.rd.close_accepts_valid, S4.rd.close_unknown |
| T3-14 | `ReceiptDispute.sol:893` | S4.d9.discharge_to_requester, S4.d9.discharge_to_requester_direct |
| T3-15 | no single line | none |
| T3-16 | `WatcherRegistry.sol:300` | none |
| T3-17 | `WatcherRegistry.sol:627` | none |
| T3-18 | `WatcherRegistry.sol:654` | D14.W.commit_any_sender |
| T3-19 | `WatcherRegistry.sol:768` | none |
| T3-20 | `ReceiptDispute.sol:403` | V22.M1.floor, V22.M1.guard_off, V22.M1.unbounded |
| T3-21 | `ReceiptDispute.sol:510` | V22.M2.prefix_bound |
| T3-22 | `ReceiptDispute.sol:410` | T3D.RD.deferred_root_ok, T3D.RD.eager_zero_root_ok, T3D.RD.root_rule_off |
| T3-23 | `ReceiptDispute.sol:577` | T3D.RD.outsider_binds |
| T3-24 | `WatcherRegistry.sol:582` | none |
| T3-25 | `WatcherRegistry.sol:518` | V22.S4.gas_floor |
| T3-26 | `WatcherRegistry.sol:303` | V22.S5.cmin_zero, V22.WR.zero_minimum_allowed |
| P1 | no single line | none |
| P2 | no single line | none |
| P3 | no single line | none |
| P4 | no single line | none |
| SP-1 | `WatcherRegistry.sol:761` | none |
| SP-2 | `WatcherRegistry.sol:758` | none |
| SP-3 | `WatcherRegistry.sol:764` | none |
| SP-4 | `WatcherRegistry.sol:690` | D14.W.commitment_unchecked |
| SP-5 | `WatcherRegistry.sol:753` | D14.WR.close_watch_keeps |
| SP-6 | `WatcherRegistry.sol:744` | D14.WR.close_watch_early |
| ZS-1 | `WatcherRegistry.sol:388` | V22.WR.no_first_bond_minimum |
| ZS-2 | `WatcherRegistry.sol:407` | V22.WR.no_unbond_floor |
| ZS-3 | `WatcherRegistry.sol:438` | V22.WR.withdraw_keeps_slot |
| ZS-4 | `WatcherRegistry.sol:970` | V22.WR.pick_live_holder |
| ZS-5 | `WatcherRegistry.sol:927` | none |
| ZS-6 | `WatcherRegistry.sol:949` | D14.W.sum_excludes_own_block, T3D.WR.block_narrowed |
| ZS-7 | no single line | none |

Provenance: index sha256 6c8c59336423136b4b88b382c5fd646198ddd6fe9ae4b2ba91288eb2336e529e, anchors sha256 afa9084be732b42978704d8d0e644f9936edfe032f2600867c73904e7b5fb41c.

## Appendix B. Artifact bundle

<!-- generated by tools/appendix_bundle.py from BUNDLE.json sha256 8661a01a5706a881…; do not edit by hand -->

The release tree holds the specification, the v22 contracts and tests, and their mutation receipts. The other files this paper relies on are in its artifact bundle, published with the paper. The bundle's `MANIFEST.sha256` lists its 1,107 files (45.4 MB) with their SHA-256. The manifest's own SHA-256 is

```
874adcebc1d8be11756507387164baa8db94bec1f7bb88d3188118834d383742
```

28 more files are withheld. Each holds tokenized rows of the evaluation dataset, which states no license, or weights taken or derived from the evaluated model, or is a build output. The bundle's `README.md` lists each with its SHA-256 and the public source or script that produces it.

The copy published on the website is exported from this bundle: it replaces local build paths and host names with placeholders such as &lt;lab-tmp&gt; and &lt;build-host&gt;, so `sha256sum -c MANIFEST.sha256` against that copy reports the replaced members as mismatches by design, while this manifest is kept unchanged so the hash printed above stays true. The record published beside the bundle, cif-v22-paper-r62-bundle-20261206-public.manifest.json, lists the substitution rules, the replacement and member counts, the mode normalisation and the residual scans that report no lab path, lab user or network address left.

| Directory | Contents | Files | Section |
|--------------|--------------------------------------------------------------|------|--------------|
| `game-model/` | The exhaustive model of the bisection game, its runner, results and fourteen one-rule mutants; the Foundry replay of 258 instances against the contract, with its outputs; both review rounds; and V22-GAME-DIFF.md, which records that v22's DisputeBisection.sol differs from the copy the replay ran and what the difference means for Section 4.2 | 44 | 4.2 |
| `v22/` | The v22 contracts and tests (tier 3D, the pooled seat bounty, recycled slots) as pinned for their mutation run; the full suite's output (474 tests); the 21 mutation rows, the runner, its output and its receipt | 61 | 3.3, 6.4, 6.5 |
| `t3d/` | The tier-3D contracts and tests as pinned for their band (PIN-t3dg.sha256); the band's build, tier-3D suite, full suite and mutation outputs; the receipt of its 20-row mutation subset (all killed); the band log and the build notes | 62 | 2.3, 3.3 |
| `hdr/` | The draw on two recorded Sepolia headers (21 fields, Osaka; 23 fields, Glamsterdam): the RPC responses, the encoder that rebuilds each header and checks its keccak256 against the block hash, the two header vectors, the forge test (run on a copy of the v22 split tree, whose header parser is byte-identical to the release's) and its output | 8 | 6.1 |
| `v22-design/` | The design notes and specifications behind the v22 text, and the exact-arithmetic checks of the seat pool | 11 | 3.3, 5.6, 6.2, 6.4, 6.5, 6.6 |
| `c-prime/` | C′: the preregistration, its four addenda, the integer model's specification, the results and result files; the set selection, quantizer, compiler and gate scripts | 32 | 7.4 |
| `c2/` | C″: the preregistration, its freeze and reading addenda, the results, the D1 and D2 result files and the band log; the files the freeze pinned (the Rust executor's sources, its driver and reference, the synthetic cases and the development record) | 43 | 7.5 |
| `a-prime/` | A′: the preregistration, its six addenda (with the three code diffs they approve), the results, the registered run's output, result file and band log; the pinned harness (attester, watcher, keeper, auditor, deployment, smoke tests) and the band runner. The account mnemonic and keystore password in the harness are throwaway values for a local devnet and guard nothing | 33 | 7.6 |
| `v22-s5/` | The v22 tree that all 102 delta mutation rows ran on (S5's fail-closed draw on S4's beacon and VRF variant, M1's metering bound and M2's prefix claim), pinned by the band's manifest; its full suite's output (551 tests), sizes and gas; each slice's notes, diff and mutation rows; the design notes for the fail-closed rule and for metering; the S5 review; and the twelve tests for the guards M2 copied into openPrefix, kept out of the tree, with their kill check | 107 | 3.3, 6, 7.2, 10 |
| `v22-mutation/` | The 102 delta mutation rows of v22 and the script that built them from each slice's rows; the band runner and the series runner; the three bands' receipts, outputs and logs (the first two stopped short, the third ran the last four rows); the merge script, its tests and the merged receipt; the survivor note, which argues the one surviving row equivalent at its lines, with the read-only review of it (its packet, the lead's findings sealed before it read, and its reply); and the plan, which records why v21's full row set waits | 32 | 7.2, 10 |
| `v22-indep/` | IS-RE, an independent suite for the tier-3 game written from its rules alone: the packet each writer read (task, rules, API, interfaces, helpers); the nine test files as they ran in the last run, with the game source and the build files, pinned by IS-RE-2.sha256 (its paths are the lab's absolute ones; each file is here at its path below v22/indep/); the files as first written, pinned by IS-RE.sha256 (in isre-results/orig-L2/), and the diff of the harness fixes between them with their acceptance; the slice record and the writers' replies; the three runs' outputs (the first stopped on a compile error), the first run's band log, our reading of each run's failures and an independent second reading of the last run's | 56 | 7.1, 10 |
| `r21-reviews/` | The second edition's independent review rounds of its changed text (cr1 to cr4, and r21b-a to r21b-c for the corrected printing, each with one planted error): what each reviewer was given, its reply, the lead's findings sealed before the replies arrived, and the dispositions; the reviewer calibration Section 8 reports: the planted-flaw batch, each reviewer's reply and the grades; and the outside review that found Section 5.6's false bound before release: the dispositions of each of its points and the check of its sources | 117 | 5.6, 6, 8, 9, 10 |
| `v22-s6/` | The tree every series and own row ran on, pinned by the series manifest (all six window manifests are byte-identical; s6-test-src 68aacde0 before p1 and after p7); the full suite's output (c185e6d0); the s6 gas band: the 2026-11-14 sheet and its refusal record (refused at the entry memory floor), and the 2026-11-17 sheet, its armer, its output and its run directory (contract sizes, hub and bench gas, three gas reports, and the bench records before and after the run); and v22/s6/NOTES.md | 102 | 3.3, 6, 7.2, 10 |
| `v22-series/` | The 790-row series: the rows (d9187949), the retarget table, the r2 runner pair that the part windows ran (6abffbf6 / 6e2f2868), the r4 runner pair that the 11-16/11-17 runs use (62faa84b / 3382bcbe), every part receipt with its run output, its window manifest and its band log (the 2026-11-14/15 windows p1-p7, with the partial twins of the three complete parts; p7's log is empty because its window was consumed without a run; the 2026-11-17 make-up parts 178-250, 658-740 and 740-790, and 047-074 and 074-125, which stopped at their time caps with partial receipts for rows 47:70 and 74:111; and the 2026-11-18 make-up parts 070-074 and 111-125, which ran the two gaps), the merge scripts r2 (938b415a) and r3 (the one the 2026-11-18 merge ran) with the 2026-11-16 input pin and the 2026-11-18 merge's sheet, call line and output, the merged receipt RECEIPT-v22series.json, and the three linked-file pins (all 37df0432) | 78 | 7.2 |
| `v22-own/` | V22's own 94 mutation rows (70b38d38) and their builder, with the own band's receipt, output, manifest and log (the 2026-11-22 run of the r4 runner under the r4b band script, with INDEP=0 against the release tree's main suite, one complete part for rows 0:94), its sheet, and RECEIPT-own.json, that receipt's bytes, which promote-r22.sh reads | 8 | 7.2 |
| `v22-indep6/` | The independent suite written from the rules alone: the four packets the writers read plus the G5/G6 erratum and the SPEC-RULES text the packets were cut from; every staged file as returned, each writer's reply, and every lead edit after writing; the assembled test-indep/ as run (pinned by IS8.sha256 c3b5ea6c), the IS8 gate sheet and its 2026-11-16 refusal record (refused at the 12 GiB floor); the 2026-11-17 884-row run's sheet, band log, runner output and manifest (it stopped before any mutant because the assembled suite did not compile, and wrote no receipt); the lead's four counted fix lists (IS8-FIX8.draft.json, the compile fixes FIX1-HUB4.json and FIX2-R2b.json, and the IS9 fix list FIX3.json, with the classification it follows, CLASSIFY-IS9.md, and that classification's erratum); the IS9 sheet's 2026-11-17 runs (a 19:27Z refusal at the memory floor, and the 23:27Z run that stopped in code generation on one file, its outputs under is9-r4-20261117/); the 2026-11-18 per-file compile check CC1, with its output; the IS9 sheet's 2026-11-18 runs (a 05:03Z refusal at entry, inside the hh:55-hh:03 guard, and the 07:20Z run that compiled and ran the assembled suite through forge-capped-r7.sh, its outputs under is9-r6-20261118/); the IS10 sheet, which ran the suite after the IS9 fix list, with its outputs (its level outputs keep IS9's names, is9-L<n>.out); and the 2026-11-18 rerun's sheet and band log; INDEP-SUITE.md; the 884-row run's rows and receipts; INDEP-SURVIVORS.md; the conformance variant (relax_unnamed.py, RELAX-REPORT.json, conf_subset.py, CONF-SUBSET.json, ROWS-conf.py, RECEIPT-conf.json, edits_rules_errors.py, the SPEC-RULES text the variant was relaxed against, the run sheet, the part receipt with its output and manifest, and the band log); and the spec-gap record with the ambiguity census | 206 | 7.1, 7.2, 10 |
| `r22-reviews/` | The review record of the r22 text: the PQ-0346 triage and its fixes with the paper note's F section; the p22 and r22apply review rounds (input copies, raw replies, the lead's findings, the dispositions); the d14equiv review (its input copies were not archived, so the inputs are the line ranges its DISPOSITIONS cites in s6's sources); the two conformance review rounds (input copies, briefs, lead's findings, the r3 dispositions; the raw replies were not archived); and the spec reviews: the 2026-11-14 rules and prose rounds (raw replies and dispositions), the three V22Spec replies, and the 2026-11-16 review of edits_rules_errors.py (input copies, brief, key, raw reply, dispositions) | 81 | 5.6, 6, 7, 8, 9, 10 |
| `sources/` | The RELATED-SOURCES-r22 entries, in r21's sources/ format: the related-sources file itself, and the survey and quote-check archives that verified every quote and bibliographic fact in it (the 2026-11-14 survey and its raw third-party answers, the 2026-11-15 arXiv API dumps and fetched pages, and the 2026-11-16 SOTA scan and quote-check addenda) | 14 | 9 |
| `pq0413/` | The PQ-0413 instrument's record for Section 3's ten-million-state throughput measurements: the instrument report and its addendum, the four run logs it quotes, and the stream checker that produced them. Copied byte for byte from the frozen r24 release tree (tar sha256 906456b6, 2026-11-26), whose design-v23/pq0413/ holds them; this release ships the r23 protocol bytes, so the record travels in the bundle and not in the tree | 7 | 3 |
| `engine-probe/` | The engine-probe matrix behind Section 3.5: the run's record with its eighteen-cell table, the matrix results, and the two scripts, their one absolute import path replaced so a reader can point them at any qvm checkout (CIF_QVM_DIR); the record's published-copies bullet pins their shas | 4 | 3 |
