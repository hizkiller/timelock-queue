# timelock-queue

A minimal timelock queue for EVM chains. Calls are committed with a target, payload, and earliest execution time; execution is permitted only inside the configured delay and grace window. The contract records queue, execution, cancellation, and administrative events for off-chain indexing.

Build the standalone contract with the Solidity compiler:

```sh
./scripts/compile.sh
```

Source: https://github.com/hizkiller/timelock-queue
