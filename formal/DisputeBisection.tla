----------------------- MODULE DisputeBisection -----------------------
(* Timing and settlement of one claim of DisputeBisection.sol (v22), on the
   same sandboxed TLC as ReceiptFinality.tla.

   What is modelled: the clock, the two per-side overtime reserves, the guards
   that say who may move when, the ordinary/hard deadlines of the contract's
   `_spend`/`_hard`, `decide`, `forfeit`, and the four settlement payouts.

   What is NOT modelled, and why: the bisection's content (which side's step
   the verifier accepts, which states a root holds). The contract's argument
   for that is the Dispute.t.sol fuzzer over roots holding both states; this
   model is about the claim's clock and its money, which the fuzzer does not
   check. `Decide` therefore lets a side win nondeterministically, exactly as
   the verifier may answer either way, and the invariants below say nothing
   about which side deserves to win.

   `len` is the length of the disputed interval `hi - lo`. The configurations
   use transition counts that are powers of two, where each pair of reveals
   halves `len` exactly and `Rounds = ceil(log2(STEPS))` matches the
   contract's `maxDuration` loop.

   Claims checked (all four safety configurations, one liveness one):
     DeadlinesBounded      every live claim's hard deadline lies at most
                           maxDuration(STEPS) after its opening; this is
                           maxDuration's own claim (PQ-0294 C2)
     NoLateDecision        a claim decided by `decide` was decided no later
                           than its converged hard deadline
     ForfeitAfterDeadline  every timeout fired strictly after the hard
                           deadline of the move it punished
     OnceSettled           a claim settles at most once
     NoWinnerRefund        the converged timeout refunds both bonds and names
                           no winner
     PotConserved          at settlement the contract pays out exactly the pot
                           it took in (one bond for an unanswered claim, two
                           otherwise)
     EventuallySettled     under a fair clock and a fair forfeit, every claim
                           settles (liveness)
   *)
EXTENDS Naturals

CONSTANTS STEPS,      (* transitions in the trace; 1, 2, 4, 8 or 16 *)
          A,          (* answerWindow *)
          T,          (* turnWindow *)
          DC,         (* decisionWindow *)
          RC,         (* challengerOvertime *)
          RR,         (* respondentOvertime *)
          MaxNow      (* the model's clock bound; must exceed MaxDuration *)

ASSUME StepsIsPowerOfTwo == STEPS \in {1, 2, 4, 8, 16}
ASSUME WindowsPositive == A \in Nat /\ T \in Nat /\ DC \in Nat /\ T > 0 /\ DC > 0
ASSUME ReservesNatural == RC \in Nat /\ RR \in Nat

(* The contract loops v = 1, 2, 4, ... < steps, counting ceil(log2(steps)) rounds;
   STEPS is one of 1, 2, 4, 8, 16 (ASSUME above), so the count is this case split.
   TLA+ operators do not recurse, so no Pow2 helper. *)
Rounds == IF STEPS = 1 THEN 0
          ELSE IF STEPS = 2 THEN 1
          ELSE IF STEPS = 4 THEN 2
          ELSE IF STEPS = 8 THEN 3
          ELSE 4

MaxDuration == A + 2 * Rounds * T + DC + RC + RR

ASSUME ClockBound == MaxNow > MaxDuration
ASSUME MaxNowNatural == MaxNow \in Nat

Parties == {"challenger", "respondent"}
Winners == {"none"} \cup Parties
Causes == {"none", "step", "answerTimeout", "respondentTimeout",
           "challengerTimeout", "noDecision"}
Stages == {"opened", "bisecting", "settled"}

VARIABLES stage, len, turn, deadline, rC, rR, now, t0,
          winner, cause, settlements, settledAt, settledHard, paidC, paidR

vars == <<stage, len, turn, deadline, rC, rR, now, t0,
          winner, cause, settlements, settledAt, settledHard, paidC, paidR>>

TypeOK ==
  /\ stage \in Stages
  /\ len \in 1..STEPS
  /\ turn \in Parties
  /\ deadline \in 0..MaxNow
  /\ now \in 0..MaxNow
  /\ t0 \in 0..MaxNow
  /\ rC \in 0..RC
  /\ rR \in 0..RR
  /\ winner \in Winners
  /\ cause \in Causes
  /\ settlements \in 0..1
  /\ settledAt \in 0..MaxNow
  /\ settledHard \in 0..(MaxNow + RC + RR)
  /\ paidC \in 0..2
  /\ paidR \in 0..2

Live == stage # "settled"

(* _hard: the last second at which the current move is accepted. *)
hard ==
  IF stage = "bisecting" /\ len = 1
  THEN deadline + (IF rR > rC THEN rR ELSE rC)
  ELSE deadline + (IF turn = "respondent" THEN rR ELSE rC)

(* _spend: what a move at `now` leaves of `reserve`. *)
remaining(reserve) == IF now > deadline THEN reserve - (now - deadline) ELSE reserve

Init ==
  /\ stage = "opened"
  /\ len = STEPS
  /\ turn = "respondent"
  /\ deadline = A
  /\ rC = RC
  /\ rR = RR
  /\ now = 0
  /\ t0 = 0
  /\ winner = "none"
  /\ cause = "none"
  /\ settlements = 0
  /\ settledAt = 0
  /\ settledHard = 0
  /\ paidC = 0
  /\ paidR = 0

Tick ==
  /\ Live
  /\ now < MaxNow
  /\ now' = now + 1
  /\ UNCHANGED <<stage, len, turn, deadline, rC, rR, t0,
                 winner, cause, settlements, settledAt, settledHard, paidC, paidR>>

Answer ==
  /\ stage = "opened"
  /\ now <= deadline + rR
  /\ stage' = "bisecting"
  /\ rR' = remaining(rR)
  /\ deadline' = now + (IF STEPS = 1 THEN DC ELSE T)
  /\ turn' = "respondent"
  /\ UNCHANGED <<len, rC, now, t0, winner, cause, settlements, settledAt,
                 settledHard, paidC, paidR>>

RevealRespondent ==
  /\ stage = "bisecting"
  /\ turn = "respondent"
  /\ len >= 2
  /\ now <= deadline + rR
  /\ turn' = "challenger"
  /\ rR' = remaining(rR)
  /\ deadline' = now + T
  /\ UNCHANGED <<stage, len, rC, now, t0, winner, cause, settlements,
                 settledAt, settledHard, paidC, paidR>>

RevealChallenger ==
  /\ stage = "bisecting"
  /\ turn = "challenger"
  /\ len >= 2
  /\ now <= deadline + rC
  /\ len' = len \div 2
  /\ rC' = remaining(rC)
  /\ turn' = "respondent"
  /\ deadline' = now + (IF len \div 2 = 1 THEN DC ELSE T)
  /\ UNCHANGED <<stage, rR, now, t0, winner, cause, settlements, settledAt,
                 settledHard, paidC, paidR>>

Decide ==
  /\ stage = "bisecting"
  /\ len = 1
  /\ now <= hard
  /\ stage' = "settled"
  /\ settlements' = settlements + 1
  /\ settledAt' = now
  /\ settledHard' = hard
  /\ cause' = "step"
  /\ \/ /\ winner' = "challenger" /\ paidC' = 2 /\ paidR' = 0
     \/ /\ winner' = "respondent" /\ paidC' = 0 /\ paidR' = 2
  /\ UNCHANGED <<len, turn, deadline, rC, rR, now, t0>>

Forfeit ==
  /\ Live
  /\ now > hard
  /\ stage' = "settled"
  /\ settlements' = settlements + 1
  /\ settledAt' = now
  /\ settledHard' = hard
  /\ \/ /\ stage = "opened"
        /\ winner' = "challenger" /\ cause' = "answerTimeout"
        /\ paidC' = 1 /\ paidR' = 0
     \/ /\ stage = "bisecting" /\ len = 1
        /\ winner' = "none" /\ cause' = "noDecision"
        /\ paidC' = 1 /\ paidR' = 1
     \/ /\ stage = "bisecting" /\ len > 1 /\ turn = "respondent"
        /\ winner' = "challenger" /\ cause' = "respondentTimeout"
        /\ paidC' = 2 /\ paidR' = 0
     \/ /\ stage = "bisecting" /\ len > 1 /\ turn = "challenger"
        /\ winner' = "respondent" /\ cause' = "challengerTimeout"
        /\ paidC' = 0 /\ paidR' = 2
  /\ UNCHANGED <<len, turn, deadline, rC, rR, now, t0>>

(* A settled claim is terminal on purpose; it stutters so that TLC still reports a
   deadlock for a live state in which no move is enabled. *)
Stutter == stage = "settled" /\ UNCHANGED vars

Next == Tick \/ Answer \/ RevealRespondent \/ RevealChallenger \/ Decide \/ Forfeit \/ Stutter

Spec == Init /\ [][Next]_vars /\ WF_vars(Tick) /\ WF_vars(Forfeit)

(* ---- safety ---------------------------------------------------------------------------------------------------- *)

DeadlinesBounded == Live => hard <= t0 + MaxDuration

NoLateDecision == cause = "step" => settledAt <= settledHard

ForfeitAfterDeadline ==
  /\ stage = "settled"
  /\ cause \in {"answerTimeout", "respondentTimeout", "challengerTimeout", "noDecision"}
  => settledAt > settledHard

OnceSettled == settlements <= 1

NoWinnerRefund == cause = "noDecision" => winner = "none"

PotConserved ==
  stage = "settled"
  => paidC + paidR = (IF cause = "answerTimeout" THEN 1 ELSE 2)

SettledHasCause == (stage = "settled") <=> (cause # "none")

(* ---- liveness -------------------------------------------------------------------------------------------------- *)

EventuallySettled == Live ~> stage = "settled"

=============================================================================
