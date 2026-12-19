# CIF v15 related work and gap analysis (as of 2026-10-31; Section 3 updated 2026-11-03 for v18; rows dated 2026-12-05 added for r70)

Tag key. `[V]`: I re-opened the primary page or paper abstract in this session and the quoted fact is on it.
`[C]`: taken from a research child's notes or a search snippet and not re-opened by me; treat as a lead, not a citation.
`[S]`: v15's own measured statement (simulated fixtures; see `VERIFICATION.md`). `[spec]`: speculation or design, not built.

Scope: what exists for convincing a smart contract that a particular model produced a particular output, and where CIF v15
sits among it. This is a landscape and gap analysis, not a benchmark; none of the systems below was run by us.

## 1. The four families of "proof of inference"

| Family | What the verifier checks | Trust root | Confidential weights? | Cost shape |
| --- | --- | --- | --- | --- |
| Validity proof (zkML) | A succinct proof that the committed model computed the output | cryptography only (plus setup) | Yes if weights stay in the circuit | prover cost scales with constraints; verification cheap |
| Refereed / optimistic (opML, Verde, spML, OTR tier 2) | Nothing unless challenged; then one disputed step | at least one honest challenger, plus a liveness window | No (the referee must re-run a step) | near-native execution; challenge window delays finality |
| Hardware attestation (TEE) | A vendor-signed quote naming the code and, for GPU CC, the device | CPU and GPU vendor roots; physical assurance | Yes (weights decrypted only inside) | near-native execution; verification is signature checks |
| Statistical / reputational (Bittensor, Hyperbolic spML sampling) | A score, or a sampled recomputation outcome | stake and subjective scoring | No | cheap; weak per-query guarantee |

CIF v15 is a hardware-attestation design with a quorum-signed receipt on top (Section 5). It does not compete with zkML on
the strength of the guarantee. What it targets is the served floating-point execution of a confidential model at native
cost, under TEE and quorum assumptions. Since November 2026 a validity proof also hides the weights of a 400B-parameter
model (FlashProve, Section 2), for an exact integer version of the model under greedy decoding, checking one token per
1,024-token window, with a proof ready in about a minute or, batched, about five minutes; a reply served in floating
point can depart from what such a proof covers.

**Audits of a served model (rows dated 2026-12-05).** These ask, from what an endpoint returns, whether it serves the
model it claims (KBF, API-TAIL, SVIP) or still serves the same one (Log Probability Tracking); SVIP needs the provider to
return more than text. None binds an answer to a model for a third party; each verdict is a statistic for the auditor
who ran it.

- `[V]` KBF (arXiv 2605.29524 v3) probes "stable factual recall near the knowledge boundary". "Across 16 production
  endpoints, KBF detects all 155 economically relevant substitutions without rejecting any of the 16 same-reference
  controls"; it "reaches 95% TPR at a substitution rate as low as 15% in mixed-routing simulations"; "Field audits flag 7
  of 28 endpoints across six platforms as statistically inconsistent with their references". Cost: "After reference
  enrollment, even [a frontier endpoint] costs only approximately \$0.67 per online audit at the recorded API prices".
- `[V]` API-TAIL (arXiv 2610.36801 v2) targets partial substitution, "quietly routing a fraction of user requests to a
  cheaper substitute model". Honest providers change the output distribution too ("temperature scaling, sampling
  truncation, repetition and presence penalties, and default system prompts"), so it tests "against a composite null of
  legitimate configurations rather than a single reference". The abstract gives no rates.
- `[V]` SVIP (arXiv 2410.22307 v3) needs the provider's cooperation: its protocol "requires the computing provider to
  return both the generated text and processed hidden representations from LLMs". A proxy task trained on those
  representations, "effectively transforming them into a unique model identifier", lets users check the provider; a
  separate secret mechanism "further strengthens its security". It reports "false negative rates below 5% and false
  positive rates below 3%, while requiring less than 0.01 seconds per prompt query for verification".
- `[V]` Log Probability Tracking (arXiv 2512.03816 v2, ICLR 2026) monitors drift, not identity: users "expect the served
  model to remain consistent over time", and a test on "the average value of each token logprob, requesting only a
  single token of output" detects "changes as small as one step of fine-tuning", "1,000x cheaper" than existing methods.

Bearing on CIF `[I]`: API-TAIL's composite null shows that decoding parameters nothing binds are themselves a source of
drift. CIF binds the parameters (`paramsDigest`, HUB-S9) and the model (`modelRoot`, HUB-S6) into every receipt, so the
question these audits answer statistically is, in CIF, a field check. An audit like KBF stays useful against a CIF
deployment as an outside check of its attestation leg.

## 2. Validity proofs (zkML): where they stand

- `[V]` NanoZK (arXiv 2603.18046) abstract: layerwise zero-knowledge proofs; sub-circuit proofs of 3.5 to 3.7 KB, about 83 KB
  at 12 layers; about 22 ms verification; an MLP sub-circuit takes about 6.3 s to prove (about 43 s including setup). Privacy
  scope in the abstract: it hides weights and activations from the verifier, not the prompt from the prover. An earlier
  child note quoted "6.9 KB per layer, 52x EZKL"; those figures belong to an earlier version and are **not** used here.
- `[V]` DeepProve (Lagrange, GitHub README), on a 24-core / 504 GB CPU server: GPT-2 at 512 tokens, 7.6 min prove, 1.3 s verify,
  10.7 MiB proof; Gemma 3 at 512 tokens, 19 min, 4.3 s, 27 MiB. These are vendor-reported figures.
- `[C]` zkGPT: about 101 KB proof, under 25 s for GPT-2; zkLLM: 13B parameters in about 15 min with a proof under 200 KB;
  JSTprove (arXiv 2510.21024): convolutional networks only (GEMM, Conv2D, ReLU, MaxPool), no transformer; the EZKL benchmark
  post (January 2024) covers classical models only.
- `[C]` Ritual "lightweight proofs of inference" (arXiv 2603.19025): Merkle-committed trace with sampled neuron checks; milliseconds;
  explicitly not zero-knowledge and with a deliberately weak notion ("other-model soundness").
- `[V]` TensorCommitments (arXiv 2602.12630 v3), "a tensor-native proof-of-inference scheme", lets a client check an
  inference "without rerunning the LLM": it "binds the LLM inference to a commitment, an irreversible tag that breaks
  under tampering, organized in our multivariate Terkle Trees". "For LLaMA2, TC adds only 0.97% prover and 0.12% verifier
  time over inference while improving robustness to tailored attacks by up to 48% over the best prior work requiring a
  verifier GPU."
- `[V]` FlashProve (technical report and page, November 2026; repository `anthropics/FlashProve`, Apache-2.0, which
  describes itself as "A research prototype for zero-knowledge proofs of AI inference. Not maintained."): proofs for
  Llama 4 Maverick (400B parameters, 128 experts) "using the publicly available 4-bit weights (converted to the integer
  model)". "Each request is a window of 1,024 tokens, and each proof checks one token, the one following the prompt: it
  certifies that this token is the committed model's greedy choice." The verifier "learns nothing about the weights, the
  intermediate values of the computation, or which experts ran at every layer". Measured on one H100 with 24 CPU cores:
  an offline phase of about 39 minutes that leaves "2.15 GB of files"; a batch of 24 requests in about 223 seconds, "110
  tokens per second" counting all 1,024 tokens of each window, while "an individual request waits about five minutes";
  one at a time, "a proof is ready in 58 seconds, but the prover only manages 17.6 tokens per second"; proofs of 18.78 MB,
  checked in 17 seconds on 24 threads (21 on one); a one-time client download of "6.24 MB in all" (commitment, offline
  proof and one link; the page's "~6.5 MB" names the commitment); per GPU, "about 72 times longer (66 to 77 across runs)
  than simply running the prefill" and "about 94 times longer than vLLM's prefill at the highest load we tried". Its
  limits, in its own words: "zero knowledge is formally proved when requests are proved one at a time, and not yet when
  they are proved together in a batch"; contexts "of up to 1,024 tokens"; "Tensor parallelism and multi-GPU proving, as
  used in serving, are not currently supported"; side channels are "out of scope for this release"; the commitment "is
  good for about 16 million requests, after which the provider has to commit again"; "A reply from a floating-point
  implementation, or sampled decoding, could depart at some position and no longer exactly match the computation
  proved"; and proving comes after serving, so it "does not prevent users from being served incorrect responses, it only
  ensures tampering will be detected".

Reading: proofs of GPT-2-scale inference take seconds to minutes and kilobytes to MiB, and since FlashProve a proof
covers one checked token of a 400B-parameter model with its weights hidden, in 58 seconds when requests are proved one at
a time. A proof of a
whole multi-thousand-token reply as served in floating point was not found in the sources read. On-chain verification
of such proofs is a separate cost: a child's secondary source reports roughly 200k to 600k gas per
proof `[C]`; v14 measured 442,858 gas to verify the nearest proof it priced (a v13 certificate check, not an inference proof)
and about 7.5 hours of proving for it `[S, v14]`. FlashProve's proofs, 18.78 MB each and 17 to 21 seconds to check on a
CPU, are far beyond what a contract can verify, and the report neither provides nor measures a succinct wrapper for one
`[I]`.

**Consequence for v15.** zkML is the right long-term target for the evidence leg and is why T4 exists as a design tier. The
v15 consumer surface (`resultOf`, `isFinal`, `taintedOf` and the `onCertifiedInference` callback) names no evidence
scheme, so a proof-backed scheme could stand behind it without changing consumer code; v15 does not implement the
earlier consumer-interface draft's `evidenceScheme()` (SPEC §11.1).

## 3. Optimistic and refereed designs

- `[V]` OTR (arXiv 2512.20176) abstract: combines H100 confidential-computing attestation for provisional finality, optimistic
  fraud proofs, and stochastic ZK spot-checks; "Proof of Efficient Attribution". Its results come from simulations; the paper is
  a design with simulated evaluation, not a deployment.
- `[V]` opML (KD Conway et al., arXiv 2401.17555, HTML v2 read 2026-11-03, kept as `upstream/opml-arxiv-2401.17555v2.html`):
  "The dispute game will bisect a dispute down to a single instruction, and resolve the disputed one-step instruction using
  on-chain FPVM"; "we adopts MIPS as the fraud proof VM", which "can only support at most 4 GB memory"; determinism from
  "the fixed-point arithmetic and the software-based floating point libraries". Its multi-phase game bisects first over
  large instructions, then over VM micro-instructions, with a zero-knowledge circuit for the hand-off between phases.
  AnyTrust (one honest challenger suffices) `[C]`.
- `[V]` Gensyn Verde (Arun, St. Arnaud, Titov, Wilcox, Kolobaric, Brinkmann, Ersoy, Fielding, Bonneau; arXiv 2502.19405, HTML
  v1 read 2026-11-03, kept as `upstream/verde-arxiv-2502.19405.html`, sha256 `c3937d22eb8223d2…`): refereed delegation "with
  a guarantee of obtaining the correct result if at least one of them is honest". A dispute narrows "in two phases: the
  first narrows it down to a single training or inference step, and the second narrows it down to a single operator in
  the graph". Phase 1 is not a bisection: "we eschew the binary search of Canetti et al., as the number of checkpoint
  commitments is so low (N < 100) it is more efficient in practice to send all of them in a single round", then the parties
  re-run the diverging segment with finer checkpoints. RepOps "controls the order of floating point operators across
  hardware setups"; it "currently supports FP32, as that had the most widespread IEEE-754 compliance support", one GPU
  per setup (model parallelism is future work), with an overhead "around 200%" for matrix multiplication at small sizes
  and "300%" for end-to-end DistilBERT training "on certain setups". Its referee re-runs the one operator itself; nothing
  in the sections read puts the referee on chain `[I]`.
- `[V]` TAO (arXiv 2510.16028 v4) accepts outputs "within principled operator-level acceptance regions rather than
  requiring bitwise equality". A discrepancy triggers "a Merkle-anchored, threshold-guided dispute game that recursively
  partitions the computation graph until one operator remains, where adjudication reduces to a lightweight
  theoretical-bound check or a small honest-majority vote against empirical thresholds", with "a contract layer
  currently deployed on Ethereum Holesky testnet" and "negligible overhead (0.3% on Qwen3-8B)". It is the closest design
  to tier 3, and the difference is the referent `[I]`: TAO keeps floating-point kernels and pays with a tolerance and, at
  the leaf, sometimes a vote; tier 3 fixes an integer program, so the leaf is an exact one-step re-execution with no
  vote, and pays with scale (disputes measured up to 2,099,813 steps, SPEC §8.4).
- Gensyn REE (documentation at v0.8.0, read 2026-12-05). What the pages say is `[V]`; the guarantees themselves are
  `[C]`. A pipeline "that produces bitwise-identical results regardless of which hardware it runs on", whose RepOp
  kernels "guarantee bitwise-identical outputs across different hardware, parallelism configurations, and run orders";
  "REE includes proprietary components that are downloaded from Gensyn servers". A receipt's `receipt_hash` is a "Hash
  over commit_hash, config_hash, prompt_hash, tools_hash, parameters_hash, and tokens_hash": the device fields are
  informational ("Neither of these are part of the receipt_hash"), and the `ree_version` field is not in that list
  although "Receipts from earlier REE versions may not re-verify with v0.8.0". A check either recomputes the receipt's
  own hashes or "will re-execute the full inference pipeline" and compare the output. "REE guarantees reproducibility of
  computation, not the correctness of inputs or the correctness of the outputs"; the receipt names no signer, and
  neither page describes a quorum, a stake or a settlement.
- `[C]` Hyperbolic proof of sampling: sampled recomputation with stake; requires deterministic `f`.
- `[C]` Thinking Machines, "Defeating Nondeterminism in LLM Inference": the observed nondeterminism is missing batch
  invariance, not floating-point races alone; kernels are not invariant across hardware or versions.
- `[V]` Since then (read 2026-12-05): Yuan et al. (arXiv 2506.09501 v2) measure that "under bfloat16 precision with
  greedy decoding, a reasoning model like DeepSeek-R1-Distill-Qwen-7B can exhibit up to 9% variation in accuracy and
  9,000 tokens difference in response length due to differences in GPU count, type, and evaluation batch size"; Zhang
  et al. (arXiv 2511.17826 v2) give kernels with "bit-wise identical results regardless of TP size", integrated into
  vLLM; vLLM's batch invariance, "currently in beta", "ensures that the output of a model is deterministic and
  independent of the batch size or the order of requests in a batch" on "NVIDIA GPUs with compute capability 8.0 or
  higher" and "AMD Instinct GPUs (gfx90a, gfx942, gfx950)". None of the three claims equal outputs across GPU models
  `[I]`.

Common constraint: any scheme that compares two executions needs pinned numerics. CIF T2 inherits the same requirement
(`SPEC.md` §9, assumption 5) and states it as a runtime-class admission rule rather than a proof. Since r70 the
assumption names what the rows above show it needs: deterministic decoding, outputs that do not depend on batch
composition or on the parallel layout, and invariance across device models when a quorum mixes them. Nothing on chain
checks it, and a runtime class that lacks it costs liveness, not safety: members that disagree sign no common output
and the request is refunded at its deadline.

T3 would be exact encrypted execution plus bisection and is limited to public models, because a referee that re-executes a step
must see it. Since 2026-11-01 the *game* has a reference (`DisputeBisection.sol`, SPEC §8.1): two committed trace roots halve an
interval until one transition is left, a one-step verifier decides, and the loser forfeits a bond. Since r4 (2026-11-02) every
state either side reveals is proven against its own root, which keeps the invariant "same state at `lo`, different states at
`hi`"; from it, a side holding the true trace wins against any reveal strategy, which the tests fuzz with a tree holding two
states per index `[S]`. That is the shape of refereed delegation (Canetti, Riva and Rothblum, "Practical delegation of
computation using multiple servers", CCS 2011, doi 10.1145/2046707.2046759) `[C]` and of the opML and Gensyn bisections listed
above `[C]`, and it inherits their requirement: the verifier is the trust root, so a real T3 needs a validity proof or a referee
quorum for the single step. The r3 version revealed bare digests, and a faulty respondent could steer it to a step both traces
agreed on; a review found it and r4 fixed it, a reminder that a bisection is only as sound as the binding of each move to the
committed trace. Since v17 (2026-11-02) the game is bound to receipts (SPEC §8.2) `[S]`: a tier-3 receipt commits to its trace, every
term of a claim except the challenger's own root is derived from the receipt and its request, and a lost game taints the
receipt before it can become final and slashes the executor's stake, the shape of an optimistic rollup's fault proof applied to
one inference. What is still missing is most of what the name promises: an execution engine, a trace producer, encrypted
execution, a real trace specification, and payment for defenders. Its cost is measured `[S]`: about 5.5 million gas over 67
transactions for a game over 4,294,967,295 steps, and about 1.6 million over 12 for a whole tier-3 dispute over 8 steps
through the hub, on a local test chain.

Since v18 (2026-11-03) T3 has a real trace specification, QVM v1 (SPEC §8.3, `qvm/QVM-SPEC.md`) `[S]`. It is a
four-instruction machine whose instructions are the operations of int8 inference in TensorFlow Lite's convention: `DOT`
(32 int8 pairs into one of 8 int32 lanes, with wrap-around), `REQUANT` (gemmlowp's saturating doubling high multiply,
its rounding shift, an output zero point and a clamp), `COPY` and `HALT`. Its arithmetic is specified exactly and pinned to
the upstream code (`QVM-SOURCES.md`). It follows the integer scheme of Jacob et al. ("Quantization and Training of Neural
Networks for Efficient Integer-Arithmetic-Only Inference", CVPR 2018, arXiv 1712.05877) `[C]` as TensorFlow Lite's kernels
implement it, not the paper's prose. Two differences from opML `[V]`:

- **The one-step verifier is the ML operation, not a general-purpose VM instruction.** opML compiles an ML engine to MIPS
  and bisects to one MIPS instruction, so its arithmetic is whatever the engine's fixed-point and softfloat code does.
  QVM's step is one dot product over a 32-byte word or one requantization, whose exact result the specification defines
  and a contract written from it decides. A 64-32-10 digit classifier runs in 89 instructions (8 COPY, 74 DOT, 6 REQUANT,
  1 HALT), a trace of 89 steps rather than millions of VM steps, so the game has one phase, no hand-off between phases and
  no zero-knowledge proof. A whole dispute over it costs about 4.1 million gas in 20 transactions on a local test chain
  `[S]`.
- **What it gives up.** opML runs any program the MIPS toolchain compiles; QVM v1 runs only fully connected int8 layers with
  ReLU: no loops, softmax, normalization or attention. Its instruction set must grow before it can run a transformer, for
  example toward the integer-only GELU, softmax and LayerNorm of I-BERT (Kim et al., ICML 2021, arXiv 2101.01321) `[C]`,
  and each new instruction needs an exact specification and its own on-chain verifier.

Verde `[V]` reaches agreement on floating point by fixing the order of operations (RepOps, FP32 only and one GPU per setup
in the 2025 paper; Gensyn's REE documentation now claims more, above)
and narrows a dispute to one operator of the model's graph, which its referee re-runs. QVM avoids floating point
altogether: the int8 model is the deterministic object, and quantization is the price. For the digit classifier that price
is measured `[S]`: 95.3% of the 1,797 test digits are right in int8, against 95.1% for the float model it came from. What is
still missing from T3 after v18: an engine on real hardware whose int8 kernels are shown to match the specification bit for
bit, encrypted execution, transformer operations, and payment for defenders.

v18.1 (2026-11-03) adds the last of these `[S]`: a receipt that stands pays its attester a share of the failed
challenger's bond (below the whole bond, so a self-challenge through another address still costs the rest), and settling
a tier-3 receipt locks the attester's whole bond until the receipt's challenge window closes, so stake cannot leave
between settlement and a challenge (SPEC §8.2). opML states the principle in prose `[V]`: "Both the server (submitter)
and the verifier (challenger) need to stake in the system, and providing a incorrect result will lead to loss of the
stake", and "the honest node can get a corresponding reward". Verde leaves it open `[V]`: "incentives are needed to
compensate trainers both for running the original computation and for interacting with the referee to detect dishonest
behavior". CIF's version is a contract with tests and mutants; its rate and its effect on behaviour are not studied.

## 4. Hardware attestation and what recent attacks changed

- `[C]` NVIDIA NRAS validates GPU evidence against reference integrity manifests (RIMs) and returns a signed Entity Attestation
  Token (JWT, `x-nvidia-overall-att-result`, per-device claims in the V3 multi-GPU format). Remote verification depends on NVIDIA
  cloud services for RIM and OCSP collateral; a local verifier removes the API call but not the collateral dependency.
- `[V]` Intel Trust Authority composite attestation (docs page dated 2026-06-16): the client collects TDX evidence and GPU evidence;
  Trust Authority verifies the CPU quote and forwards the GPU evidence to NRAS; one JWT carries both. The page states that a GPU
  alone is not a complete confidential-computing solution and that the CPU TEE establishes trust in the GPU. Multi-GPU batches
  take up to 8 GPUs. If NRAS is slow or down the composite attestation fails or the verifier nonce can expire.
- `[V]` Automata on-chain DCAP verification (README, main branch): full Intel DCAP quote verification on EVM costs about 4 to 5 M gas
  (about 4 M with the RIP-7212 precompile); SNARK-wrapped alternatives cost 522k (RISC Zero Groth16), 493k (SP1 Groth16), 569k
  (SP1 Plonk) gas, with proving under 1 min, 30 s and 2 min respectively. The README lists a Trail of Bits audit of v1.0
  (February 2025) and an OpenZeppelin audit of a dependent verifier (October 2025) which found a timestamp-validity issue in the
  PCCS router, fixed in v1.1.
- `[V]` RFC 9334 (RATS architecture, Informational, January 2023): Attester, Verifier, Relying Party, Endorser, Reference
  Value Provider and their owners; passport and background-check models; freshness by explicit timekeeping, nonces or
  epoch IDs. RFC 9711 (Entity Attestation Token, Standards Track, April 2025). `[C]` RFC 9943 (SCITT) for a transparency
  log of signed statements. CIF's mapping (SPEC §11.3): the CRE appraisal workflow, run identically by every DON
  node, is the Verifier, a replicated one whose Attestation Result (the receipt) counts only under f+1 roster
  signatures; the hub, then the consumer, is the Relying Party. The flow fits neither reference model: the Attester never
  talks to the Relying Party, which never sees Evidence. Freshness is explicit time (`executedAt`, bounded by the anchor
  window, block time and `maxReceiptAge`) plus an epoch-like anchor sequence bounded by `maxAnchorLag`; the request id is
  unique but predictable, so it is not a RATS nonce.
- `[V]` TEE.fail (IEEE S&P 2026, tee.fail): a DDR5 bus interposer, buildable for under about 1,000 USD by the authors' account, extracts
  attestation signing keys from Intel TDX/SGX (the provisioning certification key) and SEV-SNP with Ciphertext Hiding by exploiting
  deterministic memory encryption. The authors publish a forged TDX quote that Intel's DCAP QVL accepts at the top trust level
  ("UpToDate"). They also show that NVIDIA GPU attestation reports are **not bound to the identity of a specific CVM**, so a report
  can be borrowed from a device the attacker does not control. Intel and AMD treat interposer attacks as out of scope; the stated
  mitigation is physical server assurance. The authors report no known in-the-wild exploitation.
- `[C]` Battering RAM and WireTap: related DDR4 interposer attacks.

**What this changes in the v15 argument.** (1) The hardware assumption is not "the vendor root is unbroken" alone but "the vendor
root is unbroken *and the machine is where its operator says it is*"; quotes are cryptographically indistinguishable from
genuine ones once a key is extracted. (2) A single operator's attestation is therefore weak evidence against a physically capable
operator, which is the reason T2 (k executors) and quorum appraisal exist, and why operator identity, location and independence
belong in the anchor set rather than in prose. (3) The GPU report must be bound to the CPU quote and to the request by a
hash chain inside the attested report data; an evidence schema that admits a GPU token without that binding is vulnerable to the
borrowing attack above. v15 specifies the appraisal as a pure function and fixes the *shape* of the check in the anchor tables; it
does **not** parse real NRAS or DCAP evidence (fixtures only), so (3) is a requirement on the first real appraisal implementation, not a result.

## 5. Confidential-AI networks: what a contract can verify

All rows are `[C]` (research child, unverified by me) except where stated; they are positioning, not benchmarks.

| Network | Trust root | What reaches a contract |
| --- | --- | --- |
| Ritual (Ritual Chain) | TEE attestation, optional zk or optimistic paths | async precompiles; executor identity gated by an on-chain registry; result tied to the triggering request |
| Phala (dstack) | TDX plus NVIDIA GPU CC | signed per-response receipts binding request hash, response hash and attested workload |
| Oasis ROFL | TEE on Oasis nodes | Sapphire contracts can verify ROFL transaction origin |
| Marlin Oyster | AWS Nitro attestation | attestation document checked in Solidity, or via a zk proof of the check |
| Atoma | TDX, SEV-SNP, NVIDIA CC | attestation reports and key-management records |
| 0G Compute | TeeML (model in TEE) or TeeTLS (broker proof of provider TLS) | TEE-signed responses and routing proofs |
| Gensyn Verde | refereed delegation | commitments, then one re-run operation |
| Inference Labs (JSTprove) | SNARK | GKR/sumcheck proof; CNN-class models today |
| Hyperbolic (spML) | economic equilibrium | arbitration only on challenge |
| Bittensor | stake and validator scoring | a score, not a proof |

The row all of these share: on chain, the artifact is a **signature check, a hash commitment, or one disputed step**. None of
the sources read puts a full multi-thousand-token generation under a validity proof on chain.

## 6. Chainlink-adjacent material

- `[V]` Chainlink Confidential Compute whitepaper and the `chainlink-confidential-compute` README (read in an earlier session):
  describe enclave-hosted workflow execution; the product was invite-only when read. v15 does **not** depend on it (open item V15-O5).
- `[V]` CRE consumer-contract documentation and the real `KeystoneForwarder` source, pinned at chainlink-evm commit
  `b6427ea1f4847d640abdf24dbd6c6f01d7799d59`: v15's Mode F runs the real forwarder in tests (`onReport(metadata, report)`, exact
  64-byte metadata decoding, `f+1` signatures over a 31-signer cap).
- `[C]` CRE quotas (run 5 min; return 100 KB; EVM report 50 KB; HTTP response 250 KB) and Functions deprecation (shutdown 2026-06-30).
  Re-check before building; `SPEC.md` §7.3 carries the same tag.
- Positioning: Chainlink's own material describes a DON that *executes* confidential workloads. CIF v15 is a different split: the DON
  **appraises** evidence and signs a receipt, while GPU operators run the model. That avoids shipping weights or prompts through DON
  quotas, at the price of a hardware-attestation trust leg that the DON cannot itself verify physically.

## 7. ERC-8004 and other standards

- `[V]` ERC-8004 ("Trustless Agents") is a Standards Track **Draft** created 2025-08-13. Its Validation Registry exposes
  `validationRequest(validatorAddress, agentId, requestURI, requestHash)` and `validationResponse(requestHash, response 0..100,
  responseURI, responseHash, tag)`; the response may be sent repeatedly ("soft finality", "hard finality"). Incentives and slashing are out of its scope.
- **Fit (r70 prototype) `[S]`.** A validator adapter exists (`src/adapters/Erc8004CifValidator.sol`, SPEC §11.2). An
  agent files `requestHash = keccak256(domain, chainid, hub, requestId, outputHash, salt)` naming the adapter, and
  anyone's `post` writes the hub's current verdict, tagged `cif-<state>-t<tier>`: 100 when the state is `settled` or
  `final`; 0 when it is `expired`, `voided`, `tainted`, `mismatch` or, at tier 3, `indeterminate`. The response hash is
  the receipt digest, zero when there is none. Nothing is written while the request is open, or for a sealed answer that
  is neither tainted nor past the tier-3 horizon. A first 100 needs the CIF request to have come from the agent's owner
  or agent wallet. Its tests run over registries written from the ERC text and over the ERC's reference registries;
  nothing is deployed.
- `[V]` RATS documents that now describe inference: draft-ietf-rats-ear-07 (Attestation Results, working-group draft,
  expires 31 May 2027); RFC 10013 (EAT Measured Component, Standards Track, July 2026); and
  draft-tsyrulnikov-rats-attested-inference-receipt-02 (AIR, individual draft, expires 6 January 2027), an enclave-signed
  receipt for one inference whose verifier "generally cannot recompute the response to confirm the configuration was
  actually applied". The IANA Named Information Hash Algorithm Registry (updated 2025-10-14) has no keccak-256 entry, so
  an EAR view of a CIF receipt could not carry its digests as registered ones; SPEC §11.3 keeps such a view as a
  design.
- The project's own earlier draft, "Verifiable inference requests (executor-neutral)" (2026-09-27), was written for the
  v12 market; v15 does not implement its market interface (SPEC §11.1). An IETF draft on model-lifecycle attestation
  exists at `-00` (February 2026) `[C]`.

## 8. Gap analysis: what v15 adds, what it does not

| Question a consuming DAO asks | Closest prior art | v15 |
| --- | --- | --- |
| Which exact model produced this output? | enclave measurement (TEE networks); circuit commitment (zkML); audits of a served model answer it statistically (Section 1) | leaf `modelRoot` in a quorum-published anchor set; consumer pins it `[S]` |
| Can I check it in a contract without trusting the relayer? | on-chain DCAP (4 to 5 M gas) or zk-wrapped (about 0.5 M) | one forwarder report: `f+1` signatures over the receipt, at about 531k gas to settle (no callback; v17) `[S]` |
| What if the oracle committee equivocates? | slashing in staked networks | detection: two conflicting signed receipts void or taint the request, registry freezes `[S]`; since v16 also slashing of the keys in both quorums `[S]` |
| What stops replay across chains or deployments? | ad hoc | chain id, hub address and anchor digest in every signed digest `[S]` |
| What if the TEE is broken? | nothing (single-operator quotes) | k-executor tier T2 and a finality window; the root assumption is stated, not removed |
| Can operators be penalised? | Bittensor, Hyperbolic, Gensyn `[C]` | **Partly.** A bond contract slashes the provably double-signing keys, and since v17 the executor of a tier-3 receipt that loses a dispute, capped, not per receipt; no insurance claim (V16-O1, V16-O3) |
| Is it proven end to end on real hardware? | Phala, Atoma, Ritual operate real stacks | **No.** Fixtures only (V15-O2) |
| Can an agent registry read the verdict? | ERC-8004 validators (the ERC names re-execution, zkML and TEE oracles) | an adapter writes the hub's verdict into an ERC-8004 validation registry; tested over the reference registries, not deployed (r70) `[S]` |

The distinctive combination, to the extent the sources read show it: (a) an anchor set that pins model, runtime class, operator
roster and verifier identities under one Merkle-committed digest that consumers can pin; (b) the real CRE forwarder as the
authenticity path, with an equivalent direct-relay mode for chains without CRE; (c) equivocation as a first-class, on-chain,
fail-closed event; (d) a consumer surface that names no evidence scheme, and since r70 an ERC-8004 validator over it. Each of these is a reference design with
tests; none has run against real attestation evidence or a live DON.

## 9. Speculation (labelled)

- `[spec]` A zk proof that "the appraisal workflow accepted this evidence" (T4) would remove the quorum from the validity claim but
  not the hardware; the nearest priced proof was hours of proving, so this is research, not a product feature.
- `[spec]` Anchoring model identity in a transparency log (SCITT receipts) alongside the on-chain anchor set would let a
  consumer verify supply-chain history of a model release without trusting the registry publisher alone.
- `[spec]` Mixing a validity proof for a small *routing or guard* model with TEE execution for the large model is plausible for
  cases where a DAO needs a cryptographic proof only for the decision-critical part (for example, a classifier gating a treasury action).

## 10. Economic enforcement: what v16 borrows and what it does not (added 2026-11-01)

The v16 addition is a bond-and-slash layer, and it is deliberately smaller than the staking literature it borrows from.

- `[V]` Casper the Friendly Finality Gadget (Buterin and Griffith, arXiv:1710.09437, https://arxiv.org/abs/1710.09437) states the
  two conditions whose joint violation is a slashable offence — surround votes and double votes — over a validator's own signed
  messages, and shows a proof-of-stake finality layer over a proof-of-work chain. Its structure is the closest prior art for what
  v16 does: the offence is defined over cryptographic messages, not over an opinion about output quality.
- `[V]` The Ethereum proof-of-stake documentation (https://ethereum.org/en/developers/docs/consensus-mechanisms/pos/rewards-and-penalties/)
  describes the carrot-and-stick split a live network needs: proposers are rewarded for *including* evidence of others' misbehaviour,
  and penalties are sized to the effective balance. v16 has no proposer and pays the reporter only the seized stake's route, so it
  has the offence but not the two-sided incentive.
- `[C]` Staked inference networks (Bittensor, Hyperbolic, Gensyn, as named in section 8) are reported to slash for contested work;
  we did not run or read their slashing implementations, so their conditions, evidence and payout rules are not compared here.

What v16 does **not** borrow, and should not be described as having:

1. **No equivocation-proof finality.** Slashing here does not make a receipt final; a tainted request stays tainted and the consumer
   interface must treat `final_` as false. Casper's slashing secures a *finality* gadget because the cost of breaking finality is
   the loss of the whole stake; a single tainted inference has no such global state to protect.
2. **No two-sided incentive.** The reporter is not rewarded with a share that a proposer would earn; it receives the stake only when
   it is itself the requester, and a self-report burns the stake instead of paying it.
3. **No per-message stake.** Casper slashes a validator's whole bond once, for one proven offence; a receipt-level product would want
   stake tracked per settled receipt so that the bond cannot be exhausted by one large job and leave later jobs uninsured (V16-O1).
4. **No long-range or weak-subjectivity handling.** Nothing here addresses a signer that equivocates across two divergent chain
   histories; the receipt binds chain id, hub address and anchor digest, which limits replay, not long-range attacks.

The honest summary for a reader deciding whether to build on it: v16 turns detection into a cost, it does not turn it into an
insurance market, and the gap to a live staked inference network is the incentive design in point 2 and the per-message accounting
in point 3, not the contract that moves the tokens.
