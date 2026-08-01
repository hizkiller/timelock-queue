# Gas and storage notes

The contract keeps one `Call` record per queued identifier. The identifier is derived from the target, payload hash, ETA, queue timestamp, and proposer, so duplicate submissions from the same proposer in the same block revert instead of overwriting state.

## Storage layout

- `admin`, `pendingAdmin`, and the timing parameters occupy fixed slots.
- `totalQueued` and `totalExecuted` are monotonic counters for indexing.
- `_calls` maps `bytes32` identifiers to `Call` structs.
- A `Call` stores target, ETA, queue timestamp, payload bytes, and two status flags.
- Payload bytes are stored in full, so large calldata increases queue cost.

## Event log

`CallQueued` records the identifier, proposer, target, ETA, and payload. `CallExecuted` records the executor and return data. `CallCanceled`, `MinDelayUpdated`, `GracePeriodUpdated`, `AdminChangeStarted`, and `AdminChanged` cover administrative state changes.

## Operational notes

Queueing is permissionless. Execution is permissionless inside the ETA-to-ETA-plus-grace window. Cancellation and parameter changes require the admin. A target call that reverts causes the entire execute transaction to revert, preserving the queued record for a later attempt within the window.
