--------------------------- MODULE AttesterBond ----------------------------
(***************************************************************************)
(* A bounded model of one attester's bond in AttesterBond.sol (r45.1)      *)
(* together with the two rules AnchorSetRegistry.sol imposes on it: every  *)
(* member of an accepted set holds at least the live free floor at         *)
(* acceptance, and a set's validity window is bounded. TLC explores every  *)
(* reachable state of the deposit / reserve / discharge / unbond /         *)
(* withdraw / hold / lock / slash machine under a small cap.               *)
(*                                                                         *)
(* The claim under test is the one Security's F1 asked for: a lock must    *)
(* keep the floor *slashable*, not merely unwithdrawable, and a generic    *)
(* slash must never eat pending or reserved stake (v20 D1).                *)
(***************************************************************************)
EXTENDS Naturals, TLC

CONSTANTS FLOOR,  (* liveFreeFloor, in whole units; the registry's per-member floor *)
          W,      (* MAX_SET_WINDOW: the longest lock a set acceptance may place  *)
          MAX,    (* CifTypes.MAX_AMOUNT, shrunk to a small cap for the search    *)
          U,      (* unbonding period, in ticks                                     *)
          H,      (* the most holds this model lets one attester carry              *)
          MaxNow  (* the modelled clock stops here                                  *)

VARIABLES bond, pending, amt, res, holds, lockedUntil, readyAt, slashed, now

vars == <<bond, pending, amt, res, holds, lockedUntil, readyAt, slashed, now>>

reserved == IF res = "live" THEN amt ELSE 0
slashable == bond - pending - reserved
governed == reserved > 0 \/ now < lockedUntil
requiredFloor == IF governed THEN FLOOR ELSE 0

Init ==
  /\ bond = 0
  /\ pending = 0
  /\ amt = 0
  /\ res = "none"
  /\ holds = 0
  /\ lockedUntil = 0
  /\ readyAt = 0
  /\ slashed = FALSE
  /\ now = 0

(* AttesterBond.deposit: the caller must be approved; the cap is checked before the pull. *)
Deposit ==
  /\ bond < MAX
  /\ \E d \in 1..(MAX - bond):
       bond' = bond + d
  /\ UNCHANGED <<pending, amt, res, holds, lockedUntil, readyAt, slashed, now>>

(* AttesterBond.reserve: one live reservation at a time, amount non-zero, and the
   free stake left behind must be at least liveFreeFloor (unconditionally, v20.1 D12). *)
Reserve ==
  /\ res = "none"
  /\ bond - pending - reserved > 0
  /\ \E a \in 1..(bond - pending - reserved):
       /\ (bond - pending - reserved) - a >= FLOOR
       /\ res' = "live"
       /\ amt' = a
  /\ UNCHANGED <<bond, pending, holds, lockedUntil, readyAt, slashed, now>>

(* AttesterBond.discharge: the reservation pays its liability out and leaves the account. *)
Discharge ==
  /\ res = "live"
  /\ bond' = bond - amt
  /\ amt' = 0
  /\ res' = "none"
  /\ UNCHANGED <<pending, holds, lockedUntil, readyAt, slashed, now>>

(* AttesterBond.releaseReservation: the reservation ends and its stake is free again. *)
ReleaseReservation ==
  /\ res = "live"
  /\ amt' = 0
  /\ res' = "none"
  /\ UNCHANGED <<bond, pending, holds, lockedUntil, readyAt, slashed, now>>

(* AttesterBond.hold: a slasher's hold blocks withdrawal until the matching release. *)
PlaceHold ==
  /\ holds < H
  /\ holds' = holds + 1
  /\ UNCHANGED <<bond, pending, amt, res, lockedUntil, readyAt, slashed, now>>

ReleaseHold ==
  /\ holds > 0
  /\ holds' = holds - 1
  /\ UNCHANGED <<bond, pending, amt, res, lockedUntil, readyAt, slashed, now>>

(* AnchorSetRegistry._lockCollateral / AttesterBond.lockUntil: a lock only extends,
   the window is bounded by MAX_SET_WINDOW, and the registry refuses a member below
   the floor at acceptance (MemberBelowFloor), which is the guard below. *)
LockUntil ==
  /\ slashable >= FLOOR
  /\ \E u \in (now + 1)..(now + W):
       /\ u > lockedUntil
       /\ lockedUntil' = u
  /\ UNCHANGED <<bond, pending, amt, res, holds, readyAt, slashed, now>>

(* AttesterBond.requestUnbond: one pending request, at most the slashable part, and
   the request must leave requiredFreeFloor free. *)
RequestUnbond ==
  /\ pending = 0
  /\ slashable > 0
  /\ \E a \in 1..slashable:
       /\ slashable - a >= requiredFloor
       /\ pending' = a
       /\ readyAt' = now + U
  /\ UNCHANGED <<bond, amt, res, holds, lockedUntil, slashed, now>>

CancelUnbond ==
  /\ pending > 0
  /\ pending' = 0
  /\ readyAt' = 0
  /\ UNCHANGED <<bond, amt, res, holds, lockedUntil, slashed, now>>

(* AttesterBond.withdraw: no live hold, past the lock, past the cooldown, and the
   payout is capped at bond - reserved, so reserved stake can never be withdrawn. *)
Withdraw ==
  /\ pending > 0
  /\ holds = 0
  /\ now >= lockedUntil
  /\ now >= readyAt
  /\ bond - reserved > 0
  /\ LET cap == bond - reserved
         amount == IF pending < cap THEN pending ELSE cap
     IN /\ bond' = bond - amount
        /\ pending' = pending - amount
        /\ readyAt' = IF pending - amount = 0 THEN 0 ELSE readyAt
  /\ UNCHANGED <<amt, res, holds, lockedUntil, slashed, now>>

(* AttesterBond.slash: takes at most the slashable part; pending is clamped only
   defensively. slashed records that a slash happened, because a slash is exactly
   what the floor is there for. *)
Slash ==
  /\ slashable > 0
  /\ \E k \in 1..MAX:
       LET taken == IF k < slashable THEN k ELSE slashable
       IN /\ bond' = bond - taken
          /\ pending' = IF pending > bond - taken THEN bond - taken ELSE pending
          /\ readyAt' = IF bond - taken = 0 THEN 0 ELSE readyAt
  /\ slashed' = TRUE
  /\ UNCHANGED <<amt, res, holds, lockedUntil, now>>

Tick ==
  /\ now < MaxNow
  /\ now' = now + 1
  /\ UNCHANGED <<bond, pending, amt, res, holds, lockedUntil, readyAt, slashed>>

Stutter ==
  /\ UNCHANGED vars

Next ==
  \/ Deposit \/ Reserve \/ Discharge \/ ReleaseReservation
  \/ PlaceHold \/ ReleaseHold \/ LockUntil
  \/ RequestUnbond \/ CancelUnbond \/ Withdraw \/ Slash
  \/ Tick \/ Stutter

Fairness == WF_vars(Next)

Spec == Init /\ [][Next]_vars /\ Fairness

(***************************************************************************)
(* Invariants.                                                             *)
(***************************************************************************)

TypeOK ==
  /\ bond \in 0..MAX
  /\ pending \in 0..MAX
  /\ amt \in 0..MAX
  /\ res \in {"none", "live"}
  /\ (res = "none") => amt = 0
  /\ holds \in 0..H
  /\ readyAt \in 0..(MaxNow + U)
  /\ slashed \in BOOLEAN
  /\ now \in 0..MaxNow

(* A slash only ever takes the slashable part, and a withdrawal only ever pays
   pending stake: neither can eat reserved money (v20 D1). *)
BondCoversPending ==
  pending + reserved <= bond

(* r45.1: while a reservation is live or a lock runs, the attester keeps at least
   the floor slashable. A slash is the one action allowed to take it, so the
   claim is stated for traces in which no slash has happened yet. *)
GovernedKeepsFloor ==
  (governed /\ ~slashed) => slashable >= FLOOR

(* AnchorSetRegistry bounds the window of an accepted set at MAX_SET_WINDOW. *)
WindowBounded ==
  lockedUntil <= now + W

(***************************************************************************)
(* The checks each configuration asks for.                                 *)
(***************************************************************************)

Safety ==
  /\ TypeOK
  /\ BondCoversPending
  /\ GovernedKeepsFloor
  /\ WindowBounded

======================================================================
