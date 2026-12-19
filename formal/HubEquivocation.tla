--------------------------- MODULE HubEquivocation ----------------------------
(***************************************************************************)
(* A bounded model of InferenceHub.reportEquivocation's money routing, the  *)
(* rule r51 fixed in InferenceHub.sol:551. One request's escrow E sits with *)
(* the hub; one signer holds free stake F that a decisive pair takes whole, *)
(* split into a burn of BURN and an unburned share paid to a beneficiary.   *)
(*                                                                          *)
(* The beneficiary depends only on the status the request had when the      *)
(* decisive report lands:                                                   *)
(*   settled  -> the requester (it paid for an answer now untrustworthy)    *)
(*   open     -> the finder (the report voids and refunds the request)      *)
(*   voided   -> the finder (the requester was refunded on the first,       *)
(*               disjoint report, so paying it again would pay twice)       *)
(*                                                                          *)
(* FINDER_ON_VOIDED = FALSE is the pre-r51 rule, kept as a model mutant:    *)
(* the voided arm then pays the requester again.                            *)
(***************************************************************************)
EXTENDS Naturals, TLC

CONSTANTS E,               (* the request's escrow, in whole units                     *)
          F,               (* one signer's free stake, taken whole by a decisive pair  *)
          BURN,            (* equivocationBurnBps applied: the burned part of F        *)
          FINDER_ON_VOIDED (* TRUE is r51's rule; FALSE is the pre-r51 routing        *)

VARIABLES status, escrowHeld, refunded, requesterGot, finderGot, burned,
          bondFree, deposits, offencePaid, decisiveOnVoided, openDecisive,
          tainted, finalized

vars == <<status, escrowHeld, refunded, requesterGot, finderGot, burned,
          bondFree, deposits, offencePaid, decisiveOnVoided, openDecisive,
          tainted, finalized>>

Init ==
  /\ status = "none"
  /\ escrowHeld = E
  /\ refunded = 0
  /\ requesterGot = 0
  /\ finderGot = 0
  /\ burned = 0
  /\ bondFree = F
  /\ deposits = 0
  /\ offencePaid = FALSE
  /\ decisiveOnVoided = FALSE
  /\ openDecisive = FALSE
  /\ tainted = FALSE
  /\ finalized = FALSE

(* InferenceHub.request: the escrow was paid to the hub (Init holds it); the
   request becomes open. *)
Request ==
  /\ status = "none"
  /\ status' = "open"
  /\ UNCHANGED <<escrowHeld, refunded, requesterGot, finderGot, burned, bondFree, deposits,
                 offencePaid, decisiveOnVoided, openDecisive, tainted, finalized>>

(* InferenceHub.settle: the request consumed; the receipt may become final. *)
Settle ==
  /\ status = "open"
  /\ status' = "settled"
  /\ finalized' = TRUE
  /\ UNCHANGED <<escrowHeld, refunded, requesterGot, finderGot, burned, bondFree,
                 deposits, offencePaid, decisiveOnVoided, openDecisive, tainted>>

(* reportEquivocation with disjoint quorums on an open request: voided, refunded
   in full, no individual signer proven (v21 D15a keeps a settled tier-3 request
   out of this model's taint arm). *)
VoidDisjoint ==
  /\ status = "open"
  /\ status' = "voided"
  /\ refunded' = refunded + E
  /\ escrowHeld' = 0
  /\ UNCHANGED <<requesterGot, finderGot, burned, bondFree, deposits, offencePaid,
                 decisiveOnVoided, openDecisive, tainted, finalized>>

(* reportEquivocation with disjoint quorums on a settled request: taint, and no
   record may say finalized while the result is untrustworthy. *)
TaintDisjoint ==
  /\ status = "settled"
  /\ tainted' = TRUE
  /\ finalized' = FALSE
  /\ UNCHANGED <<status, escrowHeld, refunded, requesterGot, finderGot, burned,
                 bondFree, deposits, offencePaid, decisiveOnVoided, openDecisive>>

(* AnchorSetRegistry / AttesterBond.deposit: the signer refills its free stake. *)
Deposit ==
  /\ bondFree = 0
  /\ bondFree' = F
  /\ deposits' = deposits + F
  /\ UNCHANGED <<status, escrowHeld, refunded, requesterGot, finderGot, burned,
                 offencePaid, decisiveOnVoided, openDecisive, tainted, finalized>>

(* InferenceHub.reportEquivocation with a pair naming one common signer: the
   offence is claimed once (AttesterBond.claimOffence), the free stake is slashed
   whole, BURN burns, and the rest goes to Beneficiary(status). *)
Beneficiary(s) == IF s = "settled" THEN "requester"
                  ELSE IF s = "voided" THEN (IF FINDER_ON_VOIDED THEN "finder" ELSE "requester")
                  ELSE "finder"

Decisive ==
  /\ status \in {"open", "settled", "voided"}
  /\ bondFree > 0
  /\ ~offencePaid
  /\ LET taken    == bondFree
         burnPart == IF BURN < taken THEN BURN ELSE taken
         payPart  == taken - burnPart
         who      == Beneficiary(status)
         opens    == status = "open"
     IN /\ bondFree' = bondFree - taken
        /\ burned' = burned + burnPart
        /\ finderGot' = finderGot + IF who = "finder" THEN payPart ELSE 0
        /\ requesterGot' = requesterGot + IF who = "requester" THEN payPart ELSE 0
        /\ escrowHeld' = IF opens THEN 0 ELSE escrowHeld
        /\ refunded' = IF opens THEN refunded + E ELSE refunded
        /\ status' = IF opens THEN "voided" ELSE status
        /\ tainted' = IF status = "settled" THEN TRUE ELSE tainted
        /\ finalized' = IF status = "settled" THEN FALSE ELSE finalized
        /\ decisiveOnVoided' = IF status = "voided" THEN TRUE ELSE decisiveOnVoided
        /\ openDecisive' = IF opens THEN TRUE ELSE openDecisive
        /\ offencePaid' = TRUE
  /\ UNCHANGED <<deposits>>

Stutter ==
  /\ UNCHANGED vars

Next ==
  \/ Request \/ Settle \/ VoidDisjoint \/ TaintDisjoint \/ Deposit \/ Decisive \/ Stutter

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Invariants.                                                             *)
(***************************************************************************)

TypeOK ==
  /\ status \in {"none", "open", "settled", "voided"}
  /\ escrowHeld \in 0..E
  /\ refunded \in 0..E
  /\ requesterGot \in 0..E
  /\ finderGot \in 0..(F * 2)
  /\ burned \in 0..(F * 2)
  /\ bondFree \in 0..F
  /\ deposits \in 0..(F * 2)
  /\ offencePaid \in BOOLEAN
  /\ decisiveOnVoided \in BOOLEAN
  /\ openDecisive \in BOOLEAN
  /\ tainted \in BOOLEAN
  /\ finalized \in BOOLEAN

(* No money appears or disappears: what the hub held, refunded, credited, paid
   out, burned and what the signer still has equals escrow plus deposits. *)
MoneyConserved ==
  escrowHeld + refunded + requesterGot + finderGot + burned + bondFree = E + F + deposits

(* A requester is made whole at most once per request: the refund plus any
   slashed share never exceeds the escrow it paid. *)
RequesterWholeOnce ==
  refunded + requesterGot <= E

(* r51: a voided request was refunded in full by the report that voided it. *)
VoidedRefundedOnce ==
  status = "voided" => refunded = E

(* r51: a decisive pair on a voided request pays the finder the unburned share,
   and pays the already-refunded requester nothing. *)
VoidedDecisivePaysFinder ==
  decisiveOnVoided => finderGot = F - BURN /\ requesterGot = 0

(* The settled rule r51 kept: the requester that paid for the answer is paid. *)
SettledDecisivePaysRequester ==
  (status = "settled" /\ offencePaid) => requesterGot = F - BURN /\ finderGot = 0

(* The open rule r51 kept: the report voids and refunds, and the finder is paid. *)
OpenDecisivePaysFinder ==
  openDecisive => finderGot = F - BURN

(* The hub clears `finalized` the moment it taints a settled request. *)
TaintedNotFinal ==
  tainted => ~finalized

(* AttesterBond.claimOffence records the offence once, so the same fault's slash
   is taken once however often the signer re-deposits. *)
OffencePaidOnce ==
  offencePaid => burned = (IF BURN < F THEN BURN ELSE F)

Safety ==
  /\ TypeOK
  /\ MoneyConserved
  /\ RequesterWholeOnce
  /\ VoidedRefundedOnce
  /\ VoidedDecisivePaysFinder
  /\ SettledDecisivePaysRequester
  /\ OpenDecisivePaysFinder
  /\ TaintedNotFinal
  /\ OffencePaidOnce

=============================================================================
