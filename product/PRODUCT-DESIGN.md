# CIF Hub: product design

Status: design document, 2026-10-31. Companion to `SPEC.md`. Three kinds of sentence appear and are labelled:
**[built]** exists in `contracts/` and was exercised against simulated fixtures; **[design]** is a concrete design that follows
from the spec but has no code; **[speculation]** is a guess about users, prices or markets, offered for argument. Nothing here
is a deployed service, a price list or a commitment.

## 1. One-sentence product

A settlement and verification layer that lets any smart contract buy **one inference from a named confidential model**, and
receive the answer with an on-chain record of which weights and which measured stack produced it, who vouched for it, and
how long that vouching can still be contradicted. **[built]** as a reference; **[design]** as a service.

## 2. Who needs it, and the one question each asks

| Persona | The question they put to a model | Why weights must stay confidential | Why a plain oracle is not enough |
| --- | --- | --- | --- |
| DAO treasury | "Is this payment compliant with our written policy?" (`TreasuryGuard`) **[built example]** | the policy model or its fine-tune is the DAO's or a vendor's IP | the DAO must be able to show *which* model approved a spend, not just that someone said yes |
| Lending / risk protocol | "What is the risk tier of this borrower or collateral basket?" **[speculation]** | a proprietary risk model is the product | users and governance need evidence the published model, not a cheaper stand-in, produced the tier |
| Insurer / claims pool | "Does this claim match the policy terms?" **[speculation]** | adjudication model is a competitive asset | disputes need a record that the same model judged all claims |
| Prediction market | "Did event X happen, per these sources?" **[speculation]** | usually public models | needs a pinned model and parameters so the resolver cannot be swapped after the fact |
| Model owner | "Let others pay to query my model without me shipping weights" | the whole point | needs a way to prove, to buyers, that only the real model answered |
| Agent platform (ERC-8004 style) | "Attest that agent X's work was done by model M" **[design]** | agent operators' prompts and models | registries store scores and hashes but not proofs; this supplies the validator |

The shared shape: a value-moving or reputation-moving contract needs an answer it can later defend. The protocol sells
**defensibility**, not intelligence.

## 3. The product menu (tiers as SKUs)

| SKU | What the buyer gets | Assurance | Latency, order of magnitude **[speculation]** | Status |
| --- | --- | --- | --- | --- |
| **Attested** (T1) | one executor in a GPU TEE; the oracle quorum appraised its evidence and signed | hardware attestation plus f+1 quorum | seconds to a minute of oracle time plus the model's own generation time | **[built]** |
| **Corroborated** (T2) | k executors with matching outputs (deterministic decoding required) | as T1, plus k independent enclaves agreeing | like T1, bounded by the slowest of k | **[built]** |
| **Audited** (T1/T2 plus finality window) | any of the above, not final until the window passes with no equivocation evidence | adds a detection window against a quorum that signs two answers | the window, minutes to days, chosen by the buyer | **[built]** (`finalityWindow`, `finalize`) |
| **Proven appraisal** (T4) | the quorum is replaced by a zero-knowledge proof that the appraisal accepted the evidence | removes the oracle-quorum assumption (not the hardware one) | proving time of the appraisal circuit: unmeasured | **[design]**, no code |
| **Re-executable** (T3) | optimistic fraud proofs by bisection over a deterministic runtime, public models only | economic: one honest challenger | the challenge window | **[built] reference**: the game (v16) bound to receipts (v17), so a lost dispute taints the receipt and slashes its executor; an exact trace specification for small int8 networks (QVM v1, v18: fully connected layers and ReLU, no transformer operations); traces come from an interpreter of the specification, no engine on real hardware; since v18.1 an attester whose receipt stands is paid a share of the failed challenger's bond, and settling locks its stake until the window closes; a defender other than the attester is unpaid, and the share is not yet sized against a defense's cost |

Buyers choose per request: `tier`, `k`, `maxAnchorLag`, `finalityWindow`, `deadline`, `callbackGas`. The contract refuses a
receipt that does not match every one of them.

## 4. What is sold and what it costs

Revenue lines **[design]**, with every number a **[speculation]** for discussion:

* **Inference price** (`unitPrice` per billable unit, normally per generated token): set by model owners and operators, paid
  from the buyer's escrow, split to the attesting operators. The contract charges for units actually executed and refunds the
  rest. **[built]**
* **Protocol fee** (`feeBps`, capped at 10% in code, to a treasury address): the only protocol revenue. **[built]** A reasonable
  opening point is a few percent; a low-single-digit figure keeps it below the buyer's gas and the oracle layer's own fee.
  **[speculation]**
* **Oracle appraisal cost**: the DON is paid for running the appraisal workflow. In this reference it is folded into the payout
  to roster members (Section 9 of the spec explains the limit). A real deployment would meter it separately. **[design]**
* **Gas**: measured on the v17 reference build, `request` about 338k gas and `settle` about 531k (no callback) to about 823k (with a
  recording consumer) on an L1-style EVM; a whole tier-3 dispute over an 8-step trace about 1.6 million in 12 transactions. On an L2 the cost is dominated by calldata; the receipt plus three Merkle proofs is a
  few KB. **[built, measured in a local EVM]**

Illustration **[speculation]**: a treasury check that needs 200 generated tokens at a price of one-thousandth of a dollar per
token is twenty cents of inference, plus a few percent protocol fee, plus gas. At that scale gas on an L1 can exceed the
inference price; the product is therefore an L2 / app-chain product first, unless a consumer is moving enough value that
gas is noise.

## 5. Service levels a buyer can write into the request

All of these are **on-chain parameters**, not promises: `deadline` (receipts after it are refused and the escrow is
refundable), `maxAnchorLag` (how many anchor-set updates old the governing set may be, 0 for "only the current set"),
`finalityWindow` (seconds before the result is final), `maxUnits` (spend cap), `runtimeClass` (pin a specific measured stack),
`paramsDigest` (pin sampling parameters). The party that fails its side loses time, not money: an unanswered request refunds
in full; a conflicting pair of signed receipts voids or taints the request. **[built]**

What is not guaranteed: that any operator is online, or that the oracle quorum meets a latency target. Liveness is a
commercial matter between the roster and its customers. **[design gap]**

## 6. How a developer meets it **[design]**

* **Solidity**: a small base contract `CifConsumer` that implements the five mandatory checks of spec 5.3 and exposes
  `_onAnswer(requestId, output, final_)`. `TreasuryGuard` is the hand-written form of what it would be. **[built as example]**
* **TypeScript client**: builds `RequestParams`, commits and salts a query, encrypts it to the enclave keys listed for the model,
  submits, watches `InferenceSettled`/`InferenceFinal`, decrypts a sealed answer. **[design]**
* **CRE workflow templates**: the anchor workflow and the appraisal workflow of spec 7 as templates with a fake-enclave mode so a
  team can run the whole loop locally before touching a GPU. Chainlink's own confidential-compute repository ships a fake-enclave
  mode for the same reason. **[design]**
* **Local loop**: `anvil` plus the real pinned `KeystoneForwarder` plus a signer set stands in for the DON: this is what the
  repository's tests already do. **[built]**
* **Test vectors**: byte-exact vectors for every digest and report (`vectors/`, `ref/`) so a TypeScript or Rust implementation can
  be checked against the Solidity without running it. **[built in part; see VERIFICATION.md]**

## 7. Fit with the surrounding ecosystem

* **Chainlink CRE**: the appraisal workflow is a CRE workflow; the forwarder is Chainlink's; the DON's reporting format is used
  byte for byte. The product depends on CRE's quotas and on how its confidential-compute offering evolves; at the time read it
  was invite-only and Nitro-only, so a Chainlink-native deployment may use operator-run GPU enclaves with the DON appraising
  their evidence. (Research notes in `research/`; `[C]` where not re-read.)
* **ERC-8004 (Trustless Agents, Draft)** **[V: Validation Registry text re-read]**: its Validation Registry lets a *validator contract*
  answer `validationResponse(requestHash, response 0 to 100, responseURI, responseHash, tag)` and explicitly allows repeated
  responses for "soft finality" and "hard finality". The hub's settlement and finality map onto those two responses. A
  prototype adapter (`src/adapters/Erc8004CifValidator.sol`, r70) is the registered validator: anyone may call its `post`,
  which copies the hub's current verdict on a filed claim (100 `cif-settled-t<k>`, then `cif-final-t<k>`; 0 when the
  request expired, was voided or tainted, certified another output, or reached its tier-3 horizon without finality). It
  reads the hub's views, not its events, so no keeper has to replay logs. Its tests run over the ERC's reference
  registries; nothing is deployed. **[design]**
* **TEE gateways (Phala, Atoma, 0G, Oasis ROFL, Marlin)**: they provide attested execution and signed receipts at the
  application layer; none of the documents read describes an on-chain quorum appraisal against a model registry with consumer
  callbacks. They are potential operators, not competitors. **[speculation]**
* **Ritual**: builds verification into its own chain (TEE-based delegated execution through precompiles, chain id 784 per the
  research pass). A consumer already on Ritual does not need this; a consumer on any other chain might. **[C]**
* **zkML systems (zkLLM, DeepProve, NanoZK, JSTprove)**: strongest assurance, today limited to GPT-2 to roughly 13B-parameter
  scale with proving times from tens of seconds to many minutes and proofs from kilobytes to tens of MiB (`research/RELATED-WORK.md`).
  They are the way T4 gets built, not an alternative to the TEE path at LLM scale in 2026. **[V/C as marked there]**

## 8. Go-to-market **[speculation]**

1. **Design partners on one chain**: two or three DAOs with treasuries large enough that a compliance model is worth a few
   dollars per decision, and one model owner willing to register a leaf. The deliverable is the `TreasuryGuard` pattern, a
   testnet deployment with fake enclaves and a CRE simulation, and a clear statement of what is attested.
2. **Real enclave, one model**: one operator running one open-weight model in an H100/H200 confidential-computing enclave, with the
   appraisal workflow checking its evidence. First real measurement of evidence size, appraisal time and cost.
3. **A roster with stake**: *built in v16, still not a market.* `AttesterBond` holds an ERC-20 stake per key, and evidence that a
   key signed two conflicting receipts or anchor sets seizes that key's whole slashable balance. The limits are structural, not
   temporary: the stake is capped and not tracked per receipt, money an owner has requested to withdraw is not covered, and an
   anchor set published through the forwarder stores no signer bitmap, so registry equivocation there slashes nobody. Until the
   stake is sized against fees earned and an insurance-style claim exists, the product is a *reference with detection and a
   deterrent*, and should be sold as such.
4. **ERC-8004 validator (prototype adapter, r70) and a CCIP leg** for agent platforms and multi-chain DAOs.
5. **T4 as the default, not an upsell.** The design makes the proof the primary tier (Section 8.5) and T1/T2 the fallback: a
   consumer that can wait for a proof gets the quorum out of its trust base. What it costs is proving time and, for private
   weights, an enclave; both must be priced before either is promised. This edition's evidence is a Rust core and one
   prove/wrap run, not a market, and it is not a deployed verifier.

## 9. Risks, honestly

| Risk | Consequence | Mitigation in the design | Residual |
| --- | --- | --- | --- |
| A TEE or GPU-attestation break | an attested enclave can answer with any weights | T2 (k independent enclaves), admitted-runtime tables, finality window, revocation by anchor set | the assumption remains; recent interposer and physical attacks on memory encryption make "k enclaves from k operators in k data centers" a purchase decision, not a nicety |
| Non-determinism | T2 agreement fails for honest operators | runtime class admits only deterministic decoding stacks (batch-invariant kernels, fixed seeds) | GPU/driver/kernel changes need a new runtime class; the survey literature is explicit that bit-exactness across hardware is unresolved |
| The oracle roster colludes (more than f) | forged receipts | detection and tainting; consumer pins anchor digests; Mode D lets a consumer run its own roster | f+1 signatures do not give uniqueness; prevention needs 2f+1 or T4 |
| Anchor-set capture | a bad model leaf admits a cheaper model | the leaf owner key and manifest version are in the leaf; consumers pin `modelRoot` and `anchorDigest` | governance of the anchor set is the soft underbelly; Mode F delegates part of it to Chainlink |
| Confidential-compute availability | no GPU enclaves to rent at a given price | operators are replaceable rows | H100/H200 CC supply and price are outside the protocol **[speculation]** |
| Platform dependence | CRE quotas, beta status, pricing change | direct mode needs only a signing roster | a Chainlink-native product cannot outrun CRE's roadmap |
| Regulatory and licensing | model licences may forbid hosting or resale | the leaf records the owner key and manifest | not analysed here; the owner must decide per model |
| Stake is a deterrent, not insurance | a tainted answer can cost a consumer more than the bond pays | v16 slashes the provably double-signing keys in both quorums, capped and not per receipt; two honest quorums can be disjoint and cost nobody anything | a consumer who acted on a later-tainted result has no claim; pricing that risk is a product decision, not a contract fix |

## 10. What would change the plan

* A measured appraisal cost in CRE that is far above the reference's assumptions (evidence bundles larger than the 250 KB HTTP
  response limit would need splitting or content-addressed fetch).
* A real GPU attestation chain whose appraisal cannot be made a pure function (clock, revocation lists fetched live).
* Evidence that consumers want sealed answers more than public ones, which shifts value to the encryption client and the
  recipient-key registry.
* A published break of a deployed TEE family (the response is a runtime-class revocation published as a new anchor set, which
  the contracts already support).
