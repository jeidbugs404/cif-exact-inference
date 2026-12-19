// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/// @dev The spec's error-code table (SPEC.md 4.4). The numbers are normative: the hub must revert with
/// exactly these codes, and this independent suite pins them without importing the hub's own table.
uint8 constant REQ_K_OVER_ROSTER = 1;
uint8 constant REQ_TIER = 2;
uint8 constant REQ_RUNTIME_CLASS = 3;
uint8 constant REQ_FINALITY_WINDOW = 4;
uint8 constant REQ_K = 5;
uint8 constant REQ_EMPTY_COMMITMENT = 6;
uint8 constant REQ_PRICE = 7;
uint8 constant REQ_DEADLINE = 8;
uint8 constant REQ_CALLBACK_GAS = 9;

uint8 constant REC_KIND = 1;
uint8 constant REC_DEPLOYMENT = 2;
uint8 constant REC_ANCHOR_DIGEST = 3;
uint8 constant REC_ANCHOR_LAG = 4;
uint8 constant REC_OUTSIDE_ANCHOR_WINDOW = 5;
uint8 constant REC_IN_THE_FUTURE = 6;
uint8 constant REC_TOO_OLD = 7;
uint8 constant REC_WORKFLOW_NOT_LISTED = 8;
uint8 constant REC_WORKFLOW_PROOF = 9;
uint8 constant REC_MODEL_ROOT = 10;
uint8 constant REC_MANIFEST_DIGEST = 11;
uint8 constant REC_MODEL_PROOF = 12;
uint8 constant REC_RUNTIME_CLASS = 13;
uint8 constant REC_RUNTIME_CLASS_NOT_ASKED = 14;
uint8 constant REC_RUNTIME_CLASS_NOT_ADMITTED = 15;
uint8 constant REC_RUNTIME_PROOF = 16;
uint8 constant REC_TIER = 17;
uint8 constant REC_ATTESTER_OUTSIDE_ROSTER = 18;
uint8 constant REC_T1_ONE_ATTESTER = 19;
uint8 constant REC_T3_ONE_ATTESTER = 20;
uint8 constant REC_TOO_FEW_ATTESTERS = 21;
uint8 constant REC_QUERY_COMMITMENT = 22;
uint8 constant REC_RECIPIENTS = 23;
uint8 constant REC_PARAMETERS = 24;
uint8 constant REC_UNITS_OVER_CAP = 25;
uint8 constant REC_OUTPUT_TOO_LONG = 26;
uint8 constant REC_OUTPUT_COMMITMENT = 27;
uint8 constant REC_UNREQUESTED_OUTPUT = 28;
uint8 constant REC_T3_NO_PAYEES = 29;
uint8 constant REC_PAYEES_DIGEST = 30;
uint8 constant REC_PAYEES_SHAPE = 31;
uint8 constant REC_PAYEES_ADDRESS = 32;
uint8 constant REC_PAYEES_SUM = 33;
