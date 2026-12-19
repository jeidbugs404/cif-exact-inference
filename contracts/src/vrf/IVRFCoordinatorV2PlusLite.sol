// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;

import {VRFV2PlusClient} from "./VRFV2PlusClient.sol";

/// @title The three VRF v2.5 coordinator functions the registry uses, and nothing else.
/// @dev The registry does not inherit `VRFConsumerBaseV2Plus`: that base's owner-settable `setCoordinator` would let
/// the deployer point fulfilment at any address. Here the coordinator is fixed once by `setBeacon`. The struct is the
/// pinned `VRFV2PlusClient.RandomWordsRequest`; selectors are `requestRandomWords((bytes32,uint256,uint16,uint32,
/// uint32,bytes))` 0x9b1c385e, `createSubscription()` 0xa21a23e4 and `addConsumer(uint256,address)` 0xbec4c08c.
interface IVRFCoordinatorV2PlusLite {
    function requestRandomWords(VRFV2PlusClient.RandomWordsRequest calldata req) external returns (uint256 requestId);

    function createSubscription() external returns (uint256 subId);

    function addConsumer(uint256 subId, address consumer) external;
}
