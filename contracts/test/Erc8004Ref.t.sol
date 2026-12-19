// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {IERC5267} from "@openzeppelin/contracts/interfaces/IERC5267.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {ERC1967Proxy} from "erc8004-ref/ERC1967Proxy.sol";
import {MinimalUUPS} from "erc8004-ref/MinimalUUPS.sol";
import {IdentityRegistryUpgradeable} from "erc8004-ref/IdentityRegistryUpgradeable.sol";
import {ValidationRegistryUpgradeable} from "erc8004-ref/ValidationRegistryUpgradeable.sol";
import {Erc8004CifValidator} from "../src/adapters/Erc8004CifValidator.sol";
import {Erc8004Kit, Erc8004Test, Erc8004T3Test, IAgentIds8004, IValidations8004} from "./Erc8004.t.sol";

/// @dev The adapter's tests over the ERC-8004 reference registries (erc-8004/erc-8004-contracts at b9e466c2, built on
/// OpenZeppelin 5.4.0; `lib/erc8004-contracts-b9e466c2/SOURCE.txt`), deployed the way the reference deploys them: an
/// ERC-1967 proxy over `MinimalUUPS`, which its hard-coded owner upgrades to the registry, calling `initialize`.
abstract contract Erc8004RefWiring is Erc8004Kit {
    /// @dev The owner `MinimalUUPS.initialize` sets.
    address internal constant REF_OWNER = 0x547289319C3e6aedB179C0b8e8aF0B5ACd062603;

    function _wire8004() internal virtual override {
        MinimalUUPS minimal = new MinimalUUPS();
        address idsImpl = address(new IdentityRegistryUpgradeable());
        address valImpl = address(new ValidationRegistryUpgradeable());
        address ids = address(new ERC1967Proxy(address(minimal), abi.encodeCall(MinimalUUPS.initialize, (address(0)))));
        address val = address(new ERC1967Proxy(address(minimal), abi.encodeCall(MinimalUUPS.initialize, (ids))));
        // the implementations exist first: a prank applies to the next call, and a `new` in the arguments would take it
        vm.prank(REF_OWNER);
        UUPSUpgradeable(ids).upgradeToAndCall(idsImpl, abi.encodeCall(IdentityRegistryUpgradeable.initialize, ()));
        vm.prank(REF_OWNER);
        UUPSUpgradeable(val).upgradeToAndCall(valImpl, abi.encodeCall(ValidationRegistryUpgradeable.initialize, (ids)));
        agentIds = IAgentIds8004(ids);
        validations = IValidations8004(val);
        adapter = new Erc8004CifValidator(hub, validations);
    }

    /// @dev The reference mints to the caller and numbers agents from 0.
    function _newAgent(address owner) internal virtual override returns (uint256 agentId) {
        vm.prank(owner);
        agentId = IdentityRegistryUpgradeable(address(agentIds)).register();
    }

    /// @dev The owner submits the wallet's EIP-712 signature over (agentId, newWallet, owner, deadline).
    function _setWallet(uint256 agentId, uint256 walletKey) internal virtual override {
        _setWalletSignedBy(agentId, vm.addr(walletKey), walletKey);
    }

    function _setWalletSignedBy(uint256 agentId, address wallet, uint256 signerKey) internal {
        address owner = agentIds.ownerOf(agentId);
        uint256 deadline = block.timestamp + 5 minutes;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("AgentWalletSet(uint256 agentId,address newWallet,address owner,uint256 deadline)"),
                agentId,
                wallet,
                owner,
                deadline
            )
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, keccak256(abi.encodePacked(hex"1901", _domainSeparator(), structHash)));
        vm.prank(owner);
        IdentityRegistryUpgradeable(address(agentIds)).setAgentWallet(agentId, wallet, deadline, abi.encodePacked(r, s, v));
    }

    function _domainSeparator() private view returns (bytes32) {
        (, string memory name, string memory version, uint256 chainId, address verifyingContract,,) =
            IERC5267(address(agentIds)).eip712Domain();
        return keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes(name)),
                keccak256(bytes(version)),
                chainId,
                verifyingContract
            )
        );
    }
}

/// @notice The tier-1 and tier-2 tests over the reference registries, and what the reference adds: an approved address
/// may file, and the agent wallet needs the wallet's signature.
contract Erc8004RefTest is Erc8004Test, Erc8004RefWiring {
    function _wire8004() internal override(Erc8004Kit, Erc8004RefWiring) {
        Erc8004RefWiring._wire8004();
    }

    function _newAgent(address owner) internal override(Erc8004Kit, Erc8004RefWiring) returns (uint256) {
        return Erc8004RefWiring._newAgent(owner);
    }

    function _setWallet(uint256 agentId, uint256 walletKey) internal override(Erc8004Kit, Erc8004RefWiring) {
        Erc8004RefWiring._setWallet(agentId, walletKey);
    }

    /// @notice The reference lets an ERC-721 approved address file for the agent. Filing credits nothing: the first 100
    /// still needs the agent's own request, while a 0 reaches the entry. Agent 0 is an agent like any other.
    function test_ref_an_approved_address_may_file_and_gains_nothing() public {
        assertEq(aliceAgent, 0);
        bytes32 id = _settle1(alice, _params(), bytes(ANSWER));
        vm.prank(bob);
        agentIds.approve(alice, bobAgent);
        bytes32 h = _file(alice, bobAgent, id, bytes(ANSWER), 0);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotAgentsRequest.selector, bobAgent, alice));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
        bytes32 h2 = _file(alice, bobAgent, id, bytes("reject"), 0);
        assertTrue(adapter.post(id, keccak256(bytes("reject")), 0));
        _expect(h2, 0, hub.requestOf(id).receiptDigest, "cif-mismatch-t1");
        (,, uint8 response,, string memory tag,) = validations.getValidationStatus(h);
        assertEq(response, 0);
        assertEq(tag, "");
    }

    /// @notice The binding rests on the wallet's consent: the reference refuses a wallet the owner names with its own
    /// signature instead of the wallet's, so the owner cannot be credited with the named address's requests.
    function test_ref_a_wallet_needs_its_own_signature() public {
        bytes32 id = _settle1(alice, _params(), bytes(ANSWER));
        _file(bob, bobAgent, id, bytes(ANSWER), 0);
        vm.expectRevert(bytes("invalid wallet sig"));
        this.setWalletSignedBy(bobAgent, alice, BOB_KEY);
        assertEq(agentIds.getAgentWallet(bobAgent), bob);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotAgentsRequest.selector, bobAgent, alice));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
    }

    /// @dev External so that `vm.expectRevert` applies to this whole call, whose last step is the registry's check.
    function setWalletSignedBy(uint256 agentId, address wallet, uint256 signerKey) external {
        _setWalletSignedBy(agentId, wallet, signerKey);
    }
}

/// @notice The tier-3 tests over the reference registries.
contract Erc8004RefT3Test is Erc8004T3Test, Erc8004RefWiring {
    function _wire8004() internal override(Erc8004Kit, Erc8004RefWiring) {
        Erc8004RefWiring._wire8004();
    }

    function _newAgent(address owner) internal override(Erc8004Kit, Erc8004RefWiring) returns (uint256) {
        return Erc8004RefWiring._newAgent(owner);
    }

    function _setWallet(uint256 agentId, uint256 walletKey) internal override(Erc8004Kit, Erc8004RefWiring) {
        Erc8004RefWiring._setWallet(agentId, walletKey);
    }
}
