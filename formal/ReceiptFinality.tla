---------------------------- MODULE ReceiptFinality ----------------------------
\* An abstract model of the receipt lifecycle in InferenceHub.sol at hub sha
\* 8e99b4fc, with ReceiptDispute.canFinalize/onFinal and reportEquivocation.
\* Modeled: Open -> Settled|Voided; equivocation voids an open request or
\* taints+un-finalizes a settled one (v21 D15a: on tier 3 only a common signer
\* taints); a tier-3 challenge opens only while the book is live and until
\* settledAt+W, resolves for or against the operator, and may outlast the
\* window; finalize flips the book to final so no challenge can open after it.
\* Not modeled: signatures, quorum arithmetic, escrow arithmetic (one `paid`
\* counter stands in), callbacks, gas, registry/anchor rules.
EXTENDS Naturals, TLC

CONSTANTS W,          \* finality window, in ticks (hub: p.finalityWindow)
          Tier,       \* "T1" or "T3" (T2 has T1's finality rules)
          MaxTime,    \* bound on time for finite-state checking
          AllowChallenges, \* FALSE: no challenge opens, for the crisp liveness run
          AllowTaint      \* FALSE: no evidence arrives, for the crisp liveness run

VARIABLES status, settledAt, finalized, tainted, now, book, liveCh, watched, paid, commonSigner

vars == <<status, settledAt, finalized, tainted, now, book, liveCh, watched, paid, commonSigner>>
Statuses == {"open", "settled", "voided"}
\* none: no dispute book (tier 1/2); live: settled, challengeable until readyAt;
\* valid: a challenge resolved for the operator; invalid: closed against it;
\* final: onFinal ran, so the dispute contract refuses any later challenge
Books == {"none", "live", "valid", "invalid", "final"}

Init == status = "open" /\ settledAt = 0 /\ finalized = FALSE /\ tainted = FALSE
        /\ now = 0 /\ book = "none" /\ liveCh = 0 /\ watched = FALSE /\ paid = 0
        /\ commonSigner = FALSE

Tick == now < MaxTime /\ now' = now + 1
        /\ UNCHANGED <<status, settledAt, finalized, tainted, book, liveCh, watched, paid, commonSigner>>

\* A quorum receipt settles an open request (_finish). Tier 3 opens the dispute book.
\* commonSigner is the evidence outcome the world may later reveal.
Settle == status = "open"
          /\ status' = "settled" /\ settledAt' = now
          /\ book' = (IF Tier = "T3" THEN "live" ELSE "none")
          /\ commonSigner' \in BOOLEAN
          /\ UNCHANGED <<finalized, tainted, now, liveCh, watched, paid>>

\* refund(): expiry returns the escrow; only an open request can expire.
Refund == status = "open" /\ now > 0
          /\ status' = "voided" /\ paid' = paid + 1
          /\ UNCHANGED <<settledAt, finalized, tainted, now, book, liveCh, watched, commonSigner>>

\* reportEquivocation() on an open request: voided and refunded.
VoidOnEquivocation == status = "open" /\ now > 0
          /\ status' = "voided" /\ paid' = paid + 1
          /\ UNCHANGED <<settledAt, finalized, tainted, now, book, liveCh, watched, commonSigner>>

\* reportEquivocation() on a settled request: tainted and un-finalized. v21 D15a: disjoint quorums
\* (commonSigner = FALSE) do not taint a tier-3 request, whose own game decides the answer.
Taint == AllowTaint /\ status = "settled" /\ ~tainted /\ (commonSigner \/ Tier /= "T3")
          /\ tainted' = TRUE /\ finalized' = FALSE
          /\ UNCHANGED <<status, settledAt, now, book, liveCh, watched, paid, commonSigner>>

\* A tier-3 challenge may open only while the book is live, until readyAt.
OpenChallenge == AllowChallenges /\ Tier = "T3" /\ status = "settled" /\ book = "live"
                 /\ now <= settledAt + W /\ liveCh < 2   \* two challengers are enough to check the guards
                 /\ liveCh' = liveCh + 1
                 /\ UNCHANGED <<status, settledAt, finalized, tainted, now, book, watched, paid, commonSigner>>

\* A challenge resolves in the operator's favour once no challenge is live.
ResolveValid == liveCh > 0
                /\ liveCh' = liveCh - 1
                /\ book' = (IF liveCh' = 0 THEN "valid" ELSE book)
                /\ UNCHANGED <<status, settledAt, finalized, tainted, now, watched, paid, commonSigner>>

\* ... or closes the receipt as INVALID for good.
ResolveInvalid == liveCh > 0
                /\ liveCh' = liveCh - 1
                /\ book' = "invalid"
                /\ UNCHANGED <<status, settledAt, finalized, tainted, now, watched, paid, commonSigner>>

\* The watcher finishes its watch (v22 S5, _watched).
Watch == Tier = "T3" /\ status = "settled" /\ ~watched
          /\ watched' = TRUE
          /\ UNCHANGED <<status, settledAt, finalized, tainted, now, book, liveCh, paid, commonSigner>>

\* ReceiptDispute.canFinalize, as the hub calls it from finalize().
CanFinalize == book = "valid" \/ (book = "live" /\ liveCh = 0 /\ watched)

\* finalize(): settled, untainted, window closed, no live challenge, usable book;
\* for tier 3 it also runs onFinal, which closes the book for good.
Finalize == status = "settled" /\ ~finalized /\ ~tainted
            /\ now >= settledAt + W
            /\ (Tier = "T1" \/ CanFinalize)
            /\ finalized' = TRUE /\ paid' = paid + 1
            /\ book' = (IF Tier = "T3" THEN "final" ELSE book)
            /\ UNCHANGED <<status, settledAt, tainted, now, liveCh, watched, commonSigner>>

\* At the time bound the model stutters, so a bounded run has no deadlock states.
Stutter == now = MaxTime /\ UNCHANGED vars

Next == Stutter \/ Tick \/ Settle \/ Refund \/ VoidOnEquivocation \/ Taint
        \/ OpenChallenge \/ ResolveValid \/ ResolveInvalid \/ Watch \/ Finalize

Spec == Init /\ [][Next]_vars /\ WF_vars(Tick) /\ WF_vars(Finalize)

\* Safety.
NoEarlyFinality == finalized =>
    /\ status = "settled"
    /\ ~tainted
    /\ now >= settledAt + W
    /\ liveCh = 0
    /\ (Tier = "T1" \/ book \in {"valid", "final"} \/ (book = "live" /\ watched))
TaintRevokesFinality == tainted => ~finalized
PaidAtMostOnce == paid <= 1
VoidedNeverFinal == (status = "voided") => ~finalized

\* Liveness, no-challenge run (AllowChallenges = FALSE): a settled, untainted
\* receipt whose window has closed with a usable book is eventually final.
FairFinalize == (status = "settled" /\ ~tainted /\ now >= settledAt + W
                 /\ liveCh = 0 /\ (Tier = "T1" \/ CanFinalize)) ~> finalized

\* Liveness with adversarial challenges: no silent stall. Once the window has
\* closed with no live challenge and the watch is done, the receipt finalizes
\* or the world decides it (evidence taints, a verdict closes the book) or a
\* new challenge is live; it cannot simply sit there.
ProgressOrDecision == (status = "settled" /\ now >= settledAt + W
                       /\ liveCh = 0 /\ (Tier = "T1" \/ watched))
                      ~> (finalized \/ tainted \/ book = "invalid" \/ liveCh > 0)

=============================================================================
