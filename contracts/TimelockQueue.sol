// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title TimelockQueue
/// @notice Queues arbitrary EVM calls and executes them after a minimum delay.
/// @dev The contract is self-contained and uses only Solidity built-ins.
contract TimelockQueue {
    /// @notice A queued call and its execution state.
    struct Call {
        address target;
        uint256 eta;
        uint256 queuedAt;
        bytes data;
        bool executed;
        bool canceled;
    }

    /// @notice Minimum allowed value for the queue delay.
    uint256 public constant MIN_MIN_DELAY = 1 minutes;
    /// @notice Maximum allowed value for the queue delay.
    uint256 public constant MAX_MIN_DELAY = 30 days;
    /// @notice Minimum allowed grace period after the ETA.
    uint256 public constant MIN_GRACE_PERIOD = 1 hours;
    /// @notice Maximum allowed grace period after the ETA.
    uint256 public constant MAX_GRACE_PERIOD = 30 days;
    /// @notice Furthest ETA that can be scheduled from the current block.
    uint256 public constant MAX_SCHEDULE_HORIZON = 365 days;

    /// @notice Address allowed to cancel calls and update timelock parameters.
    address public admin;
    /// @notice Address that may accept the admin role.
    address public pendingAdmin;
    /// @notice Minimum delay between queueing and execution.
    uint256 public minDelay;
    /// @notice Window after the ETA in which execution remains valid.
    uint256 public gracePeriod;
    /// @notice Number of calls ever queued.
    uint256 public totalQueued;
    /// @notice Number of calls ever executed.
    uint256 public totalExecuted;

    /// @dev Call records keyed by their deterministic identifier.
    mapping(bytes32 => Call) private _calls;

    /// @notice Emitted when a call is queued.
    event CallQueued(
        bytes32 indexed id,
        address indexed proposer,
        address indexed target,
        uint256 eta,
        bytes data
    );

    /// @notice Emitted when a call executes successfully.
    event CallExecuted(
        bytes32 indexed id,
        address indexed executor,
        address indexed target,
        bytes result
    );

    /// @notice Emitted when an admin cancels a queued call.
    event CallCanceled(bytes32 indexed id, address indexed admin);

    /// @notice Emitted when the minimum delay changes.
    event MinDelayUpdated(uint256 previousDelay, uint256 newDelay);

    /// @notice Emitted when the grace period changes.
    event GracePeriodUpdated(uint256 previousGrace, uint256 newGrace);

    /// @notice Emitted when an admin transfer is started.
    event AdminChangeStarted(address indexed previousAdmin, address indexed pendingAdmin);

    /// @notice Emitted when an admin transfer is accepted.
    event AdminChanged(address indexed previousAdmin, address indexed newAdmin);

    /// @notice Thrown when the caller is not the current admin.
    error NotAdmin();
    /// @notice Thrown when the caller is not the pending admin.
    error NotPendingAdmin();
    /// @notice Thrown when a required address is zero.
    error ZeroAddress();
    /// @notice Thrown when a call payload is empty.
    error EmptyData();
    /// @notice Thrown when batch array lengths do not match.
    error LengthMismatch();
    /// @notice Thrown when a delay is outside the allowed range.
    error DelayOutOfBounds(uint256 supplied, uint256 minimum, uint256 maximum);
    /// @notice Thrown when a grace period is outside the allowed range.
    error GraceOutOfBounds(uint256 supplied, uint256 minimum, uint256 maximum);
    /// @notice Thrown when an ETA is earlier than the minimum delay allows.
    error EtaTooSoon(uint256 eta, uint256 earliest);
    /// @notice Thrown when an ETA exceeds the scheduling horizon.
    error EtaTooFar(uint256 eta, uint256 latest);
    /// @notice Thrown when a call id already exists.
    error DuplicateCall(bytes32 id);
    /// @notice Thrown when a call id is unknown.
    error UnknownCall(bytes32 id);
    /// @notice Thrown when a call has already executed or been canceled.
    error CallAlreadyFinalized(bytes32 id);
    /// @notice Thrown when a call is executed before its ETA.
    error CallNotReady(uint256 eta, uint256 currentTime);
    /// @notice Thrown when a call is executed after its grace period.
    error CallExpired(uint256 eta, uint256 gracePeriod);
    /// @notice Thrown when the target call reverts.
    error CallFailed(bytes32 id, bytes reason);

    /// @dev Restricts a function to the current admin.
    modifier onlyAdmin() {
        if (msg.sender != admin) revert NotAdmin();
        _;
    }

    /// @notice Deploys a timelock with an initial admin and timing parameters.
    /// @param admin_ Initial admin address.
    /// @param minDelay_ Initial minimum delay in seconds.
    /// @param gracePeriod_ Initial grace period in seconds.
    constructor(address admin_, uint256 minDelay_, uint256 gracePeriod_) {
        if (admin_ == address(0)) revert ZeroAddress();
        _validateDelay(minDelay_);
        _validateGracePeriod(gracePeriod_);
        admin = admin_;
        minDelay = minDelay_;
        gracePeriod = gracePeriod_;
        emit AdminChanged(address(0), admin_);
    }

    /// @notice Queues a single call for execution at or after `eta`.
    /// @param target Address that will receive the call.
    /// @param data ABI-encoded calldata for the target.
    /// @param eta Earliest execution timestamp.
    /// @return id Deterministic identifier for the queued call.
    function queue(address target, bytes calldata data, uint256 eta)
        external
        returns (bytes32 id)
    {
        return _queue(target, data, eta, msg.sender);
    }

    /// @notice Queues multiple calls in one transaction.
    /// @param targets Target addresses.
    /// @param payloads ABI-encoded calldata for each target.
    /// @param etas Earliest execution timestamps.
    /// @return ids Identifiers for the queued calls.
    function queueBatch(
        address[] calldata targets,
        bytes[] calldata payloads,
        uint256[] calldata etas
    ) external returns (bytes32[] memory ids) {
        uint256 length = targets.length;
        if (payloads.length != length || etas.length != length) revert LengthMismatch();
        ids = new bytes32[](length);
        for (uint256 i = 0; i < length; ++i) {
            ids[i] = _queue(targets[i], payloads[i], etas[i], msg.sender);
        }
    }

    /// @notice Executes a call once its ETA has passed and the grace period remains.
    /// @param id Identifier returned by `queue` or `queueBatch`.
    /// @return result Return data from the target call.
    function execute(bytes32 id) external returns (bytes memory result) {
        return _execute(id, msg.sender);
    }

    /// @notice Executes multiple calls atomically.
    /// @param ids Identifiers returned by `queue` or `queueBatch`.
    /// @return results Return data for each executed call.
    function executeBatch(bytes32[] calldata ids)
        external
        returns (bytes[] memory results)
    {
        results = new bytes[](ids.length);
        for (uint256 i = 0; i < ids.length; ++i) {
            results[i] = _execute(ids[i], msg.sender);
        }
    }

    /// @notice Cancels a queued call before execution.
    /// @param id Identifier of the call to cancel.
    function cancel(bytes32 id) external onlyAdmin {
        Call storage queued = _calls[id];
        if (queued.target == address(0)) revert UnknownCall(id);
        if (queued.executed || queued.canceled) revert CallAlreadyFinalized(id);
        queued.canceled = true;
        emit CallCanceled(id, msg.sender);
    }

    /// @notice Updates the minimum delay for future calls.
    /// @param newDelay New minimum delay in seconds.
    function setMinDelay(uint256 newDelay) external onlyAdmin {
        _validateDelay(newDelay);
        uint256 previous = minDelay;
        minDelay = newDelay;
        emit MinDelayUpdated(previous, newDelay);
    }

    /// @notice Updates the grace period for future and existing calls.
    /// @param newGrace New grace period in seconds.
    function setGracePeriod(uint256 newGrace) external onlyAdmin {
        _validateGracePeriod(newGrace);
        uint256 previous = gracePeriod;
        gracePeriod = newGrace;
        emit GracePeriodUpdated(previous, newGrace);
    }

    /// @notice Starts a two-step admin transfer.
    /// @param newAdmin Address that may accept the admin role.
    function transferAdmin(address newAdmin) external onlyAdmin {
        if (newAdmin == address(0)) revert ZeroAddress();
        pendingAdmin = newAdmin;
        emit AdminChangeStarted(admin, newAdmin);
    }

    /// @notice Accepts the pending admin role.
    function acceptAdmin() external {
        if (msg.sender != pendingAdmin) revert NotPendingAdmin();
        address previous = admin;
        admin = msg.sender;
        pendingAdmin = address(0);
        emit AdminChanged(previous, msg.sender);
    }

    /// @notice Returns a queued call by identifier.
    /// @param id Identifier of the call.
    /// @return queued Copy of the call record.
    function getCall(bytes32 id) external view returns (Call memory queued) {
        if (_calls[id].target == address(0)) revert UnknownCall(id);
        return _calls[id];
    }

    /// @notice Reports whether a call can execute in the current block.
    /// @param id Identifier of the call.
    /// @return ready True when the call is within its execution window.
    function isReady(bytes32 id) external view returns (bool ready) {
        Call storage queued = _calls[id];
        if (queued.target == address(0)) return false;
        if (queued.executed || queued.canceled) return false;
        return block.timestamp >= queued.eta
            && block.timestamp <= queued.eta + gracePeriod;
    }

    /// @notice Reports whether a call has executed or been canceled.
    /// @param id Identifier of the call.
    /// @return finalized True when the call can no longer execute.
    function isFinalized(bytes32 id) external view returns (bool finalized) {
        Call storage queued = _calls[id];
        return queued.executed || queued.canceled;
    }

    /// @notice Computes the deterministic identifier for a call.
    /// @param target Address that will receive the call.
    /// @param data ABI-encoded calldata for the target.
    /// @param eta Earliest execution timestamp.
    /// @param queuedAt Timestamp when the call is queued.
    /// @param proposer Address that queues the call.
    /// @return id Deterministic call identifier.
    function callId(
        address target,
        bytes memory data,
        uint256 eta,
        uint256 queuedAt,
        address proposer
    ) public pure returns (bytes32 id) {
        return keccak256(
            abi.encode(target, keccak256(data), eta, queuedAt, proposer)
        );
    }

    /// @dev Shared queue implementation.
    function _queue(
        address target,
        bytes memory data,
        uint256 eta,
        address proposer
    ) internal returns (bytes32 id) {
        if (target == address(0)) revert ZeroAddress();
        if (data.length == 0) revert EmptyData();
        uint256 earliest = block.timestamp + minDelay;
        if (eta < earliest) revert EtaTooSoon(eta, earliest);
        uint256 latest = block.timestamp + MAX_SCHEDULE_HORIZON;
        if (eta > latest) revert EtaTooFar(eta, latest);
        id = callId(target, data, eta, block.timestamp, proposer);
        if (_calls[id].target != address(0)) revert DuplicateCall(id);
        _calls[id] = Call({
            target: target,
            eta: eta,
            queuedAt: block.timestamp,
            data: data,
            executed: false,
            canceled: false
        });
        totalQueued += 1;
        emit CallQueued(id, proposer, target, eta, data);
    }

    /// @dev Shared execute implementation.
    function _execute(bytes32 id, address executor) internal returns (bytes memory result) {
        Call storage queued = _calls[id];
        if (queued.target == address(0)) revert UnknownCall(id);
        if (queued.executed || queued.canceled) revert CallAlreadyFinalized(id);
        if (block.timestamp < queued.eta) revert CallNotReady(queued.eta, block.timestamp);
        if (block.timestamp > queued.eta + gracePeriod) {
            revert CallExpired(queued.eta, gracePeriod);
        }
        queued.executed = true;
        bytes memory payload = queued.data;
        (bool ok, bytes memory returned) = queued.target.call(payload);
        if (!ok) revert CallFailed(id, returned);
        totalExecuted += 1;
        emit CallExecuted(id, executor, queued.target, returned);
        return returned;
    }

    /// @dev Validates a minimum delay.
    function _validateDelay(uint256 value) internal pure {
        if (value < MIN_MIN_DELAY || value > MAX_MIN_DELAY) {
            revert DelayOutOfBounds(value, MIN_MIN_DELAY, MAX_MIN_DELAY);
        }
    }

    /// @dev Validates a grace period.
    function _validateGracePeriod(uint256 value) internal pure {
        if (value < MIN_GRACE_PERIOD || value > MAX_GRACE_PERIOD) {
            revert GraceOutOfBounds(value, MIN_GRACE_PERIOD, MAX_GRACE_PERIOD);
        }
    }
}
