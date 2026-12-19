// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base} from "./Base.sol";
import {T3Fixture} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {Erc8004CifValidator, IErc8004ValidationRegistry} from "../src/adapters/Erc8004CifValidator.sol";

/// @dev ERC-8004's identity registry, reduced to what the validation registry and the adapter read. Written from the ERC
/// text (Draft, created 2025-08-13), not from any implementation. Here the owner sets the agent wallet alone; the ERC
/// also requires the wallet's own EIP-712 or ERC-1271 signature, which `Erc8004Ref.t.sol` exercises on the reference
/// registry.
contract MockAgentIdentity {
    uint256 public agents;
    mapping(uint256 => address) private _owners;
    mapping(uint256 => address) private _approved;
    mapping(address => mapping(address => bool)) private _operators;
    mapping(uint256 => address) private _wallets;

    function register(address owner) external returns (uint256 agentId) {
        agentId = ++agents;
        _owners[agentId] = owner;
        _wallets[agentId] = owner; // the ERC: the wallet starts as the owner's address
    }

    function ownerOf(uint256 agentId) public view returns (address owner) {
        owner = _owners[agentId];
        require(owner != address(0), "no agent");
    }

    function approve(address to, uint256 agentId) external {
        require(msg.sender == ownerOf(agentId), "not owner");
        _approved[agentId] = to;
    }

    function getApproved(uint256 agentId) external view returns (address) {
        return _approved[agentId];
    }

    function setApprovalForAll(address operator, bool approved) external {
        _operators[msg.sender][operator] = approved;
    }

    function isApprovedForAll(address owner, address operator) external view returns (bool) {
        return _operators[owner][operator];
    }

    function setAgentWallet(uint256 agentId, address wallet) external {
        require(msg.sender == ownerOf(agentId), "not owner");
        _wallets[agentId] = wallet;
    }

    function getAgentWallet(uint256 agentId) external view returns (address) {
        return _wallets[agentId];
    }

    /// @dev The ERC: a transfer clears the agent wallet.
    function transferFrom(address from, address to, uint256 agentId) external {
        require(msg.sender == from && from == ownerOf(agentId), "not owner");
        _owners[agentId] = to;
        delete _approved[agentId];
        delete _wallets[agentId];
    }
}

/// @dev ERC-8004's validation registry, written from the ERC text: the agent's owner or operator files a hash once,
/// naming a validator; only that validator responds, with 0 to 100, and may respond again. A response is stored without
/// its URI, which only the ERC's `ValidationResponse` event carries.
contract MockValidationRegistry is IErc8004ValidationRegistry {
    struct Entry {
        address validator;
        uint256 agentId;
        uint8 response;
        bytes32 responseHash;
        string tag;
        uint256 lastUpdate;
    }

    event ValidationResponse(
        address indexed validatorAddress,
        uint256 indexed agentId,
        bytes32 indexed requestHash,
        uint8 response,
        string responseURI,
        bytes32 responseHash,
        string tag
    );

    MockAgentIdentity internal immutable agentIds;
    mapping(bytes32 => Entry) internal entries;

    constructor(MockAgentIdentity agentIds_) {
        agentIds = agentIds_;
    }

    function getIdentityRegistry() external view returns (address) {
        return address(agentIds);
    }

    function validationRequest(address validator, uint256 agentId, string calldata, bytes32 requestHash) external {
        require(validator != address(0), "bad validator");
        require(entries[requestHash].validator == address(0), "exists");
        address owner = agentIds.ownerOf(agentId);
        require(
            msg.sender == owner || agentIds.isApprovedForAll(owner, msg.sender) || agentIds.getApproved(agentId) == msg.sender,
            "not authorized"
        );
        entries[requestHash] = Entry(validator, agentId, 0, bytes32(0), "", block.timestamp);
    }

    function validationResponse(
        bytes32 requestHash,
        uint8 response,
        string calldata responseURI,
        bytes32 responseHash,
        string calldata tag
    ) external {
        Entry storage e = entries[requestHash];
        require(e.validator != address(0), "unknown");
        require(msg.sender == e.validator, "not validator");
        require(response <= 100, "resp>100");
        e.response = response;
        e.responseHash = responseHash;
        e.tag = tag;
        e.lastUpdate = block.timestamp;
        emit ValidationResponse(e.validator, e.agentId, requestHash, response, responseURI, responseHash, tag);
    }

    function getValidationStatus(bytes32 requestHash)
        external
        view
        returns (address, uint256, uint8, bytes32, string memory, uint256)
    {
        Entry memory e = entries[requestHash];
        require(e.validator != address(0), "unknown");
        return (e.validator, e.agentId, e.response, e.responseHash, e.tag, e.lastUpdate);
    }
}

/// @dev What the tests call on an ERC-8004 identity registry: ERC-721 ownership and approvals, and the agent wallet.
interface IAgentIds8004 {
    function ownerOf(uint256 agentId) external view returns (address);

    function getAgentWallet(uint256 agentId) external view returns (address);

    function approve(address to, uint256 agentId) external;

    function setApprovalForAll(address operator, bool approved) external;

    function transferFrom(address from, address to, uint256 agentId) external;
}

/// @dev What the tests call on an ERC-8004 validation registry besides what the adapter calls.
interface IValidations8004 is IErc8004ValidationRegistry {
    function validationRequest(address validatorAddress, uint256 agentId, string calldata requestURI, bytes32 requestHash)
        external;
}

/// @dev The two registries and the adapter over the fixture's hub, and the calls every test makes. The registries here
/// are the mocks above; `Erc8004Ref.t.sol` runs the same tests over the reference registries by overriding the three
/// virtual functions.
abstract contract Erc8004Kit is Base {
    string internal constant ANSWER = "approve";

    IAgentIds8004 internal agentIds;
    IValidations8004 internal validations;
    Erc8004CifValidator internal adapter;

    /// @dev ERC-8004's response event, which both the mock and the reference registry emit.
    event ValidationResponse(
        address indexed validatorAddress,
        uint256 indexed agentId,
        bytes32 indexed requestHash,
        uint8 response,
        string responseURI,
        bytes32 responseHash,
        string tag
    );

    function _wire8004() internal virtual {
        MockAgentIdentity ids = new MockAgentIdentity();
        agentIds = IAgentIds8004(address(ids));
        validations = IValidations8004(address(new MockValidationRegistry(ids)));
        adapter = new Erc8004CifValidator(hub, validations);
    }

    /// @dev A new agent owned by `owner`.
    function _newAgent(address owner) internal virtual returns (uint256) {
        return MockAgentIdentity(address(agentIds)).register(owner);
    }

    /// @dev The agent's owner makes `vm.addr(walletKey)` its agent wallet. The mock skips the wallet's signature.
    function _setWallet(uint256 agentId, uint256 walletKey) internal virtual {
        vm.prank(agentIds.ownerOf(agentId));
        MockAgentIdentity(address(agentIds)).setAgentWallet(agentId, vm.addr(walletKey));
    }

    /// @dev `who` files agent `agentId`'s claim that request `id` answered `output`, naming the adapter.
    function _file(address who, uint256 agentId, bytes32 id, bytes memory output, bytes32 salt) internal returns (bytes32 h) {
        h = adapter.requestHashOf(id, keccak256(output), salt);
        vm.prank(who);
        validations.validationRequest(address(adapter), agentId, "ipfs://claim", h);
    }

    function _entry(bytes32 h) internal view returns (uint8 response, bytes32 responseHash, string memory tag, uint256 lastUpdate) {
        (,, response, responseHash, tag, lastUpdate) = validations.getValidationStatus(h);
    }

    function _expect(bytes32 h, uint8 response, bytes32 responseHash, string memory tag) internal view {
        (uint8 r, bytes32 d, string memory t,) = _entry(h);
        assertEq(r, response, "response");
        assertEq(d, responseHash, "response hash");
        assertEq(t, tag, "tag");
    }
}

/// @notice r70 design prototype: the ERC-8004 validator adapter over tiers 1 and 2.
contract Erc8004Test is Erc8004Kit {
    uint256 internal seq;
    uint256 internal constant ALICE_KEY = 0xA71CE;
    uint256 internal constant BOB_KEY = 0xB0B2;
    address internal alice = vm.addr(ALICE_KEY);
    address internal bob = vm.addr(BOB_KEY);
    uint256 internal aliceAgent;
    uint256 internal bobAgent;

    function setUp() public {
        _deployAll(true, true, 100);
        _wire8004();
        aliceAgent = _newAgent(alice);
        bobAgent = _newAgent(bob);
    }

    function _bundleOf(bytes32 id, InferenceHub.RequestParams memory p, bytes memory output, uint32 bitmap, uint256[] memory who)
        internal
        returns (ReportLib.Bundle memory)
    {
        CifTypes.Receipt memory r = _receipt(id, p, output, 400, bitmap);
        bytes memory payload = _report(r, output, _proofs());
        return _bundle(
            _raw(keccak256(abi.encode("e8004", ++seq)), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload),
            who
        );
    }

    function _bundleOf(bytes32 id, InferenceHub.RequestParams memory p, bytes memory output) internal returns (ReportLib.Bundle memory) {
        return _bundleOf(id, p, output, 1, _firstF1());
    }

    function _settle1(address who, InferenceHub.RequestParams memory p, bytes memory output) internal returns (bytes32 id) {
        id = _ask(who, p);
        hub.settle(_bundleOf(id, p, output));
    }

    function _windowed(uint64 window) internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.finalityWindow = window;
    }

    /// @notice The certified answer reads settled while the finality window is open and final once it closes. A post that
    /// writes stamps `lastUpdate`, sends no response URI and emits `Posted`, which links the registry entry to the CIF
    /// request; a post that would write the verdict the registry holds writes nothing and emits nothing, so `lastUpdate`
    /// is the time the verdict last changed.
    function test_a_certified_answer_reads_settled_then_final_and_a_repeat_post_writes_nothing() public {
        bytes32 id = _settle1(alice, _windowed(1 hours), bytes(ANSWER));
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        bytes32 digest = hub.requestOf(id).receiptDigest;
        assertTrue(digest != bytes32(0));
        vm.expectEmit(address(validations));
        emit ValidationResponse(address(adapter), aliceAgent, h, 100, "", digest, "cif-settled-t1");
        vm.expectEmit(address(adapter));
        emit Erc8004CifValidator.Posted(h, id, 100, "cif-settled-t1");
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, digest, "cif-settled-t1");
        (,,, uint256 at) = _entry(h);
        assertEq(at, block.timestamp, "a write stamps lastUpdate");
        vm.warp(block.timestamp + 1 hours - 1);
        vm.recordLogs();
        assertFalse(adapter.post(id, keccak256(bytes(ANSWER)), 0), "nothing changed");
        assertEq(vm.getRecordedLogs().length, 0, "nothing written");
        (,,, uint256 again) = _entry(h);
        assertEq(again, at, "lastUpdate is the last change");
        vm.warp(block.timestamp + 1);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, digest, "cif-final-t1");
        (,,, uint256 fin) = _entry(h);
        assertEq(fin, block.timestamp, "the change to final stamps lastUpdate");
        (uint8 response, string memory tag, bytes32 d) = adapter.verdictOf(id, keccak256(bytes(ANSWER)));
        assertEq(response, 100);
        assertEq(tag, "cif-final-t1");
        assertEq(d, digest);
    }

    /// @notice Another answer than the certified one reads 0, for any agent: a 0 credits nobody.
    function test_another_answer_reads_mismatch_for_any_agent() public {
        bytes32 id = _settle1(alice, _params(), bytes(ANSWER));
        bytes32 h = _file(bob, bobAgent, id, bytes("reject"), 0);
        assertTrue(adapter.post(id, keccak256(bytes("reject")), 0));
        _expect(h, 0, hub.requestOf(id).receiptDigest, "cif-mismatch-t1");
    }

    /// @notice A sealed answer's commitment is the enclave's, and the chain cannot open it: no verdict.
    function test_a_sealed_answer_has_no_verdict() public {
        InferenceHub.RequestParams memory p = _params();
        p.revealOutput = false;
        bytes32 id = _settle1(alice, p, "");
        _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.OutputSealed.selector, id));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
    }

    /// @notice An open request has no verdict through its deadline's last second, when a receipt can still settle it.
    /// After that it reads 0 (`expired`), before and after `refund`.
    function test_an_open_request_is_undecided_through_its_deadline_and_then_reads_expired() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(alice, p);
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        vm.warp(p.deadline);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.Undecided.selector, id));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
        vm.warp(p.deadline + 1);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 0, bytes32(0), "cif-expired-t1");
        hub.refund(id);
        assertFalse(adapter.post(id, keccak256(bytes(ANSWER)), 0), "refund changes nothing the entry says");
    }

    /// @notice The deadline's last second still settles, which is why the adapter waits through it.
    function test_the_deadline_second_still_settles() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(alice, p);
        vm.warp(p.deadline);
        hub.settle(_bundleOf(id, p, bytes(ANSWER)));
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, hub.requestOf(id).receiptDigest, "cif-final-t1");
    }

    function test_an_unknown_request_has_no_verdict() public {
        bytes32 id = keccak256("no such request");
        _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.UnknownRequest.selector, id));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
    }

    function test_a_request_voided_by_equivocation_evidence_reads_voided() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(alice, p);
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        hub.reportEquivocation(_bundleOf(id, p, bytes(ANSWER)), _bundleOf(id, p, bytes("reject")));
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Voided));
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 0, bytes32(0), "cif-voided-t1");
    }

    /// @notice Equivocation evidence undoes finality, and a 0 needs no binding, so the entry follows the hub down even
    /// after the agent has changed hands.
    function test_evidence_after_finality_brings_a_final_entry_down() public {
        InferenceHub.RequestParams memory p = _windowed(10 minutes);
        bytes32 id = _ask(alice, p);
        ReportLib.Bundle memory a = _bundleOf(id, p, bytes(ANSWER));
        ReportLib.Bundle memory b = _bundleOf(id, p, bytes("reject"));
        hub.settle(a);
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        bytes32 digest = hub.requestOf(id).receiptDigest;
        vm.warp(block.timestamp + 10 minutes);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, digest, "cif-final-t1");
        vm.prank(alice);
        agentIds.transferFrom(alice, bob, aliceAgent);
        hub.reportEquivocation(a, b);
        assertFalse(hub.isFinal(id));
        vm.expectEmit(address(adapter));
        emit Erc8004CifValidator.Posted(h, id, 0, "cif-tainted-t1");
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 0, digest, "cif-tainted-t1");
    }

    /// @notice A first 100 credits the agent with the request, so it is posted only when the requester is the agent's
    /// owner or verified wallet. ERC-721 approvals are the owner's word alone and do not count.
    function test_a_first_positive_verdict_needs_the_agents_own_request() public {
        bytes32 id = _settle1(alice, _params(), bytes(ANSWER));
        bytes32 h = _file(bob, bobAgent, id, bytes(ANSWER), 0);
        bytes memory refused = abi.encodeWithSelector(Erc8004CifValidator.NotAgentsRequest.selector, bobAgent, alice);
        vm.expectRevert(refused);
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
        vm.startPrank(bob);
        agentIds.setApprovalForAll(alice, true);
        agentIds.approve(alice, bobAgent);
        vm.stopPrank();
        vm.expectRevert(refused);
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
        _setWallet(bobAgent, ALICE_KEY); // the reference registry also checks alice's own signature
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, hub.requestOf(id).receiptDigest, "cif-final-t1");
    }

    /// @notice Once an entry holds 100 it follows the hub whoever holds the agent: the soft verdict becomes final after a
    /// transfer, and no other entry gains anything from it.
    function test_an_entry_holding_100_stays_current_after_the_agent_changes_hands() public {
        bytes32 id = _settle1(alice, _windowed(1 hours), bytes(ANSWER));
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        vm.prank(alice);
        agentIds.transferFrom(alice, bob, aliceAgent);
        vm.warp(block.timestamp + 1 hours);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, hub.requestOf(id).receiptDigest, "cif-final-t1");
        _file(bob, bobAgent, id, bytes(ANSWER), bytes32(uint256(2)));
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotAgentsRequest.selector, bobAgent, alice));
        adapter.post(id, keccak256(bytes(ANSWER)), bytes32(uint256(2)));
    }

    /// @notice The agent's owner is credited with its own requests wherever the agent wallet points: ERC-8004 clears the
    /// wallet when the agent changes hands.
    function test_a_new_owner_is_credited_with_its_own_requests() public {
        vm.prank(alice);
        agentIds.transferFrom(alice, bob, aliceAgent);
        assertEq(agentIds.getAgentWallet(aliceAgent), address(0));
        bytes32 id = _settle1(bob, _params(), bytes(ANSWER));
        bytes32 h = _file(bob, aliceAgent, id, bytes(ANSWER), 0);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, hub.requestOf(id).receiptDigest, "cif-final-t1");
    }

    /// @notice A hash is filed once. Filing another agent's hash first gains the filer nothing, since a first 100 needs a
    /// request of the entry's own agent, and the agent files again under another salt.
    function test_a_squatted_hash_gains_nothing_and_another_salt_recovers() public {
        bytes32 id = _settle1(alice, _params(), bytes(ANSWER));
        bytes32 h = _file(bob, bobAgent, id, bytes(ANSWER), 0);
        vm.expectRevert(bytes("exists"));
        vm.prank(alice);
        validations.validationRequest(address(adapter), aliceAgent, "ipfs://claim", h);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotAgentsRequest.selector, bobAgent, alice));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
        bytes32 h1 = _file(alice, aliceAgent, id, bytes(ANSWER), bytes32(uint256(1)));
        assertTrue(h1 != h);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), bytes32(uint256(1))));
        _expect(h1, 100, hub.requestOf(id).receiptDigest, "cif-final-t1");
    }

    /// @notice The adapter answers only entries that name it.
    function test_only_an_entry_naming_this_adapter_is_answered() public {
        bytes32 id = _settle1(alice, _params(), bytes(ANSWER));
        bytes32 h = adapter.requestHashOf(id, keccak256(bytes(ANSWER)), 0);
        vm.prank(alice);
        validations.validationRequest(address(0xBEEF), aliceAgent, "ipfs://claim", h);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotThisValidator.selector, address(0xBEEF)));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
        vm.expectRevert(bytes("unknown"));
        adapter.post(id, keccak256(bytes(ANSWER)), bytes32(uint256(7)));
    }

    /// @notice The request hash binds the chain, the hub, the request, the claimed answer and the salt.
    function test_the_request_hash_binds_every_input() public {
        bytes32 id = keccak256("r");
        bytes32 o = keccak256("o");
        bytes32 h = adapter.requestHashOf(id, o, 0);
        assertEq(h, keccak256(abi.encode(keccak256("cif15/erc8004-request"), block.chainid, address(hub), id, o, bytes32(0))));
        assertTrue(adapter.requestHashOf(keccak256("r2"), o, 0) != h);
        assertTrue(adapter.requestHashOf(id, keccak256("o2"), 0) != h);
        assertTrue(adapter.requestHashOf(id, o, bytes32(uint256(1))) != h);
        vm.chainId(block.chainid + 1);
        assertTrue(adapter.requestHashOf(id, o, 0) != h);
    }

    /// @notice The tag names the tier the request asked for.
    function test_the_tag_names_the_requested_tier() public {
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 2;
        bytes32 id = _ask(alice, p);
        hub.settle(_bundleOf(id, p, bytes(ANSWER), 0x7, _firstT()));
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 100, hub.requestOf(id).receiptDigest, "cif-final-t2");
    }

    /// @dev A sealed report: the receipt binds the enclave's commitment to `committed`, and the report carries no output.
    function _sealedBundleOf(bytes32 id, InferenceHub.RequestParams memory p, bytes memory committed)
        internal
        returns (ReportLib.Bundle memory)
    {
        CifTypes.Receipt memory r = _receipt(id, p, committed, 400, 1);
        bytes memory payload = _report(r, "", _proofs());
        return _bundle(
            _raw(keccak256(abi.encode("e8004", ++seq)), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload),
            _firstF1()
        );
    }

    /// @notice Taint comes before the sealed check: a sealed answer has no verdict while it stands, and reads 0 once the
    /// hub tainted it, since no opening could make it 100.
    function test_a_sealed_answer_reads_tainted_once_tainted() public {
        InferenceHub.RequestParams memory p = _params();
        p.revealOutput = false;
        bytes32 id = _ask(alice, p);
        ReportLib.Bundle memory a = _sealedBundleOf(id, p, bytes(ANSWER));
        ReportLib.Bundle memory b = _sealedBundleOf(id, p, bytes("reject"));
        hub.settle(a);
        bytes32 h = _file(alice, aliceAgent, id, bytes(ANSWER), 0);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.OutputSealed.selector, id));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
        hub.reportEquivocation(a, b);
        assertTrue(hub.requestOf(id).tainted);
        assertTrue(adapter.post(id, keccak256(bytes(ANSWER)), 0));
        _expect(h, 0, hub.requestOf(id).receiptDigest, "cif-tainted-t1");
    }

    /// @notice The validator check comes first: an entry naming another validator is refused as such whatever the hub
    /// says about the request, so the call tells its caller nothing about the request.
    function test_an_entry_naming_another_validator_is_refused_before_the_hub_is_read() public {
        bytes32 id = _ask(alice, _params());
        bytes32 h = adapter.requestHashOf(id, keccak256(bytes(ANSWER)), 0);
        vm.prank(alice);
        validations.validationRequest(address(0xBEEF), aliceAgent, "ipfs://claim", h);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotThisValidator.selector, address(0xBEEF)));
        adapter.post(id, keccak256(bytes(ANSWER)), 0);
    }

    /// @notice The hub and the registry are fixed for good, so an address without code is refused at construction.
    function test_the_adapter_refuses_a_hub_or_registry_without_code() public {
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotAContract.selector, address(0xBEEF)));
        new Erc8004CifValidator(InferenceHub(address(0xBEEF)), validations);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.NotAContract.selector, address(0xBEEF)));
        new Erc8004CifValidator(hub, IErc8004ValidationRegistry(address(0xBEEF)));
    }
}

/// @notice r70 design prototype: the ERC-8004 validator adapter over tier 3, whose dispute game can disprove a receipt
/// or close it with no winner.
contract Erc8004T3Test is T3Fixture, Erc8004Kit {
    uint256 internal agent;

    function _afterSetUp() internal override {
        _wire8004();
        agent = _newAgent(requester);
    }

    function test_tier3_reads_settled_in_its_window_and_final_after_it() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 h = _file(requester, agent, c.id, c.output, 0);
        bytes32 digest = hub.requestOf(c.id).receiptDigest;
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 100, digest, "cif-settled-t3");
        vm.warp(hub.requestOf(c.id).settledAt + WINDOW);
        assertTrue(hub.isFinal(c.id));
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 100, digest, "cif-final-t3");
        vm.warp(t3.tStarOf(c.id));
        assertFalse(adapter.post(c.id, keccak256(c.output), 0), "a final receipt stays final at its horizon");
    }

    function test_tier3_a_receipt_its_game_disproves_reads_tainted() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 h = _file(requester, agent, c.id, c.output, 0);
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 100, hub.requestOf(c.id).receiptDigest, "cif-settled-t3");
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 0, hub.requestOf(c.id).receiptDigest, "cif-tainted-t3");
    }

    /// @notice A live claim keeps the verdict soft until the horizon T*; the receipt then closes INDETERMINATE and reads 0.
    function test_tier3_a_receipt_closed_indeterminate_reads_zero() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 h = _file(requester, agent, c.id, c.output, 0);
        _defend(_challenge(c, _trace(_corrupt(c.truth.st, 3))), c.receipt);
        vm.warp(t3.tStarOf(c.id) - 1);
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 100, hub.requestOf(c.id).receiptDigest, "cif-settled-t3");
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        vm.expectEmit(address(adapter));
        emit Erc8004CifValidator.Posted(h, c.id, 0, "cif-indeterminate-t3");
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 0, hub.requestOf(c.id).receiptDigest, "cif-indeterminate-t3");
    }

    /// @notice From its horizon T* a receipt that is not final never will be, so it reads 0 before anyone calls `close`;
    /// the close then changes nothing the entry says.
    function test_tier3_from_its_horizon_a_receipt_that_cannot_be_final_reads_zero_before_close() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 h = _file(requester, agent, c.id, c.output, 0);
        bytes32 digest = hub.requestOf(c.id).receiptDigest;
        _defend(_challenge(c, _trace(_corrupt(c.truth.st, 3))), c.receipt);
        vm.warp(t3.tStarOf(c.id) - 1);
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 100, digest, "cif-settled-t3");
        vm.warp(t3.tStarOf(c.id));
        assertEq(t3.statusOf(c.id), t3.STATUS_LIVE());
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 0, digest, "cif-indeterminate-t3");
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        assertFalse(adapter.post(c.id, keccak256(c.output), 0), "close changes nothing the entry says");
    }

    /// @notice The tier-3 end comes before the sealed check: a sealed receipt has no verdict while it may still be final,
    /// and reads 0 from its horizon once it cannot be.
    function test_tier3_a_sealed_receipt_that_cannot_be_final_reads_zero_from_its_horizon() public {
        Ctx memory c;
        c.p = _t3Params();
        c.p.revealOutput = false;
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, c.receipt.st[STEPS]);
        bytes memory opened = c.output;
        c.output = ""; // a sealed report carries no output; the receipt still commits to the final state
        _settleT3(c);
        c.output = opened;
        bytes32 h = _file(requester, agent, c.id, opened, 0);
        vm.expectRevert(abi.encodeWithSelector(Erc8004CifValidator.OutputSealed.selector, c.id));
        adapter.post(c.id, keccak256(opened), 0);
        _defend(_challenge(c, _trace(_corrupt(c.truth.st, 3))), c.receipt);
        vm.warp(t3.tStarOf(c.id));
        assertTrue(adapter.post(c.id, keccak256(opened), 0));
        _expect(h, 0, hub.requestOf(c.id).receiptDigest, "cif-indeterminate-t3");
    }

    /// @notice Taint first: a live receipt whose request the hub tainted on equivocation evidence reads tainted, and still
    /// does after it closes INDETERMINATE at T*, so a repeat post writes nothing.
    function test_tier3_a_tainted_receipt_closed_indeterminate_still_reads_tainted() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 h = _file(requester, agent, c.id, c.output, 0);
        bytes32 digest = hub.requestOf(c.id).receiptDigest;
        // a copy: `other = c.r` would alias the receipt's memory
        CifTypes.Receipt memory other = abi.decode(abi.encode(c.r), (CifTypes.Receipt));
        other.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        hub.reportEquivocation(
            _signedWf(_report(c.r, c.output, _proofs()), _firstF1()),
            _signedWf(_report(other, bytes("answer: 42"), _proofs()), _firstF1())
        );
        assertTrue(hub.requestOf(c.id).tainted);
        assertTrue(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 0, digest, "cif-tainted-t3");
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        assertFalse(adapter.post(c.id, keccak256(c.output), 0));
        _expect(h, 0, digest, "cif-tainted-t3");
    }
}
