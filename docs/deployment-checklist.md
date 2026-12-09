# Deployment checklist

- Compile the contract with `solc` 0.8.20 or newer and confirm both the `.bin` and `.abi` outputs are produced.
- Choose an admin address that is controlled by a multisig or another reviewed governance process.
- Set `minDelay` within the contract bounds: at least one minute and at most thirty days.
- Set `gracePeriod` within the contract bounds: at least one hour and at most thirty days.
- Deploy with `TimelockQueue(admin, minDelay, gracePeriod)`.
- Verify that `admin`, `minDelay`, and `gracePeriod` match the intended configuration.
- Confirm that `pendingAdmin` is zero after deployment.
- Queue a harmless call and confirm that `CallQueued` is emitted with the expected identifier.
- Confirm that execution before `eta` reverts with `CallNotReady`.
- Execute the queued call after the ETA and confirm that `CallExecuted` is emitted.
- Confirm that execution after `eta + gracePeriod` reverts with `CallExpired`.
- Test cancellation with a second queued call and confirm that `CallCanceled` is emitted.
- Index `CallQueued`, `CallExecuted`, and `CallCanceled` by identifier.
- Watch for `AdminChangeStarted` and `AdminChanged` events during admin transfers.
- Record the deployment block for event backfills.
- Keep the compiler version and optimizer settings with the deployment record.
