# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

SSV-Mini is a Kurtosis-based development environment for running local SSV (Secret Shared Validators) networks. It provides a complete testnet environment with Ethereum blockchain, SSV nodes, smart contracts, and monitoring tools for SSV protocol development and testing.

## Essential Commands

```bash
make help              # Show all available commands
make prepare           # Clone SSV repo + build Docker image (first time)
make run               # Start the testnet
make reset             # Clean + restart from genesis
make show              # Show running services and ports
make logs              # Tail ssv-node-0 logs (SERVICE=ssv-node-1 for others)
make clean             # Remove all enclaves
make restart-ssv-nodes # Rebuild and restart SSV nodes only
make generate-keys     # Regenerate static operator keys + keyshares
```

### ssv-mini CLI (from SSV repo)

```bash
# Install (from ssv-mini repo):
ln -sf "$(pwd)/scripts/ssv-mini" ~/bin/ssv-mini

# Usage (from SSV repo directory):
ssv-mini              # Create testnet or push code to running one
ssv-mini start        # Force start a new testnet
ssv-mini restart      # Rebuild SSV image and restart nodes only (~30s)
ssv-mini stop         # Stop the testnet
ssv-mini logs [N]     # Tail SSV node N logs
```

### Docker Image Prerequisites

```bash
# Automated (recommended):
make prepare                         # SSV only (default: stage branch)
SSV_COMMIT=main make prepare         # SSV from specific branch
make prepare-all                     # SSV + Anchor + Monitor

# Manual:
cd ../ssv && docker build --load -t node/ssv .
cd ../anchor && docker build --load -f Dockerfile.devnet -t node/anchor .
```

### Configuration

Image pins and shared chain constants (genesis mnemonic, validator owner, SSV contract addresses) live in `constants.env`, the single source of truth that the Starlark package (`utils/constants.star`), the Makefile and the scripts all read. Bump an image there once and every network picks it up.

Network configuration is controlled via `params.yaml`:
- `nodes.ssv.count` / `nodes.anchor.count`: Node counts
- `use_static_keys`: Use pre-computed keys (default: true, ~40s faster)
- `pre_register_validators`: Bulk-register the full static keyshare set on-chain at bring-up under the deployer's owner (default: false; needed for per-validator fork-transition coverage, aetheria#141 A2). Registering the FULL set is incompatible with the executor's validator-registering suites (`(event)`/`(ptc)`/`(proposer)`/`(p2p)`) on the same enclave — both register the same pubkeys → `ValidatorAlreadyExists`. To share one enclave, partition the pool with `pre_register_count` below
- `pre_register_count`: Split the pool when `pre_register_validators` is true — register only cohort P, the first N indices of the aetheria seed [`SSV_SEED_START_INDEX`, +`SSV_MANAGED_VALIDATOR_COUNT`) of `utils/constants.star`, and leave the rest for the executor to register as cohort D, so pre-registration and a validator-registering suite share one enclave (aetheria#176). 0 (default) registers the full set; a positive count must be < the pool size so D is non-empty. Only a CONTIGUOUS prefix is nonce-safe (the sharesData nonce sequence is 0-based; ssvlabs/ssv-mini#36). Bring-up publishes the actual N, the P/D pubkeys and the registration context (owner, operatorIds, SSVNetwork address) as the `pre-registered.json` enclave artifact (`kurtosis files download <enclave> pre-registered.json`), so the executor reads them instead of re-declaring them (ssvlabs/ssv-mini#53)
- `unsafe_skip_validator_layout_guard`: Bypass main.star's validator-layout guard so a **standalone** base-chain liveness probe can run VCs past the seed start (Gloas devnet stall investigation, ssvlabs/ssv-mini#38). Default false. Safe **only** when nothing adopts the seed: `pre_register_validators: false` (true is rejected in code) and no executor validator-registering suite, or the extra VCs overlap the seed → double-sign → slashing. See `params-gloas.yaml` for the full contract
- `use_recorded_txs`: Replay the pre-signed SSV deployment + operator (+ validator, with `pre_register_validators`) txs from `static/recorded/txs.json` instead of running hardhat and the ethers scripts live, then start the SSV nodes as soon as those events clear the 8-block follow distance (instead of the fixed block 16). Removes ~7 min of per-receipt waits. Static keys and the full keyshare set only, with a pool of at most 50 validators (one `register-validators.cjs` batch: later batches pass a block-number-dependent cluster snapshot that would revert on replay, so `record-txs.sh` refuses them). The recording isn't committed: `make run` records it first (`scripts/record-txs.sh --if-stale`: the same deployer image and scripts against anvil in a container, ~2 min) and re-records only when an input changes (deployer Dockerfile, registration scripts, static keys/keyshares, pinned addresses). Running `kurtosis run` directly with this flag needs `scripts/record-txs.sh` run first
- `epoch_aligned_genesis` (requires `use_recorded_txs`): Put genesis in the past (negative ethereum-package `genesis_delay`) so the SSV nodes come up just before epoch 1 — an SSV node can't attest in epoch 0 (`attestation data source >= target`). Budget in `contract/recorded.star`
- `params-fast.yaml`: both of the above plus pre-registration, no dora, no monitor — the quickest standalone e2e bring-up. It answers "does the cluster attest", it doesn't replace the default run: registrations always arrive through history sync (never live event sync), the nodes never see genesis or a full epoch 0, there's no dora or E2M, and aetheria's validator-registering suites revert on it (`ValidatorAlreadyExists`). Time a params file end to end with `scripts/bench-kurtosis.sh <params-file>`
- `boole_epoch`: Boole fork activation epoch
- `ssv_glamsterdam_epoch` (gloas params): the SSV Glamsterdam fork (share proof of possession + gossip message id v2) — an epoch, `gloas` for the Gloas fork epoch, or null (unscheduled, the default). Scheduled, it renders `ChainID` and `Forks.Glamsterdam` into the SSV node config, and from the fork on the nodes accept only registrations whose shares carry proofs of possession (on a devnet, ssv's `scripts/sharepop-devnet` writes them with the operator keys in `static/keys`). Leave it null on a mixed SSV+Anchor committee: Anchor's Gloas build has no share PoP
- `network.network_params.fulu_fork_epoch`: Fulu activation epoch (default 0 = at genesis; set a small epoch >0 to test the Electra→Fulu transition)
- `monitor.enabled`: Enable monitoring stack
- `images.*`: per-network overrides of the service images pinned in `constants.env`; a participant's `el_image` / `cl_image` likewise overrides the constants.env default for its client type

Make-level overrides (substituted into a generated copy of `PARAMS_FILE`, sources untouched):
- `GLOAS_FORK_EPOCH=N`: retune the ePBS fork epoch (gloas params only)
- `BOOLE_FORK_EPOCH=N`: retune the SSV Boole fork epoch (boole and gloas params; gloas keeps Boole dormant unless set)
- `SSV_GLAMSTERDAM_FORK_EPOCH=N|gloas|off`: schedule the SSV Glamsterdam fork (gloas params only; unscheduled unless set)
- `PRE_REGISTER_VALIDATORS=true|false`: toggle the flag above without editing the file
- `PRE_REGISTER_COUNT=N`: partition the pool (cohort P = first N keyshares), leaving D for a registering suite — the aetheria#176 split (requires `PRE_REGISTER_VALIDATORS=true`; validated at plan time)

```bash
make reset PARAMS_FILE=params-gloas.yaml GLOAS_FORK_EPOCH=4 PRE_REGISTER_VALIDATORS=true
```

## Architecture

### Startup Pipeline (5 steps)

1. **Ethereum Network**: EL (geth) + CL (lighthouse) + validators via ethereum-package
2. **Contract Deployment**: SSV contracts deployed via Hardhat (ssv-network v2.0.0)
3. **Key Preparation**: Static keys loaded (or generated dynamically if `use_static_keys: false`)
4. **Registration**: Operators + validators registered on-chain
5. **SSV Nodes**: All nodes started in parallel via `plan.add_services()`

### Module Structure

- `main.star`: Orchestration entrypoint — coordinates all 5 steps
- `nodes/ssv/`: SSV node config template + service config
- `nodes/anchor/`: Anchor node startup (parallel for nodes 1+)
- `contract/`: `deployer.star` (deploy contracts), `interactions.star` (register operators/validators)
- `generators/`: `operator-keygen.star`, `validator-keygen.star`, `keysplit.star`
- `blockchain/`: `blocks.star` — block/epoch wait helpers
- `monitor/`: PostgreSQL + Redis + monitor daemon/API
- `utils/`: Constants (parsed from `constants.env`), image helpers
- `constants.env`: Image pins + shared chain constants, read by Starlark, the Makefile and the scripts
- `static/`: Pre-computed operator keys + keyshares (committed to repo)
- `scripts/`: `ssv-mini` CLI, `generate-static-keys.sh`, shell helpers

### Key Dependencies

- SSV nodes need their registry events 8+ blocks deep before starting (event syncer follow distance; a node with nothing to sync exits). Without `use_recorded_txs` this is the fixed wait for EL block 16
- Contract deployment needs EL at block 1+
- Static keys assume 4 operators and the aetheria seed [`SSV_SEED_START_INDEX`, +`SSV_MANAGED_VALIDATOR_COUNT`) of `utils/constants.star` ([64, 74) by default); scale with `SSV_VALIDATOR_COUNT=N ./scripts/generate-static-keys.sh` (regenerate the aetheria seed to the same N). Keep N < `CL_VALIDATOR_START`/2 so the SSV pool stays < 1/3 of the set; past that, raise `CL_VALIDATOR_START` and the params' `validator_count*count` with it
- Changing operator/validator counts requires `use_static_keys: false` or `make generate-keys`

## Hive Simulator (experimental)

`hive/` runs the same devnet as a [hive](https://github.com/ethereum/hive) simulator: SSV nodes up ~15s after
start (vs ~3 min with `params-fast.yaml`), pass/fail per test. Use it for repeatable e2e checks and scenarios
(faults, restarts, mixed versions); use Kurtosis for a devnet you inspect by hand with scout, dora or e2m.
How it works, writing tests and the comparison: `hive/README.md`.

```bash
SSV_IMAGE=node/ssv:my-branch hive/run.sh   # needs Go + Docker
```

The simulator renders `nodes/ssv/config.yml.tmpl` from its own copy of `node.star`'s template data (`ssvConfigData`
in `hive/simulators/ssv/ssv.go`), so a field added to the template needs a value there too, or hive fails as the SSV
nodes start. `cd hive/simulators/ssv && go test ./...` checks, and CI (`.github/workflows/ci.yml`) runs it on every PR.

## Health Checks

```bash
# Beacon chain sync status
curl -s http://127.0.0.1:33001/eth/v1/node/syncing | jq .

# Current slot
curl -s http://127.0.0.1:33001/eth/v1/beacon/headers/head | jq '.data.header.message.slot'

# Validator count
curl -s http://127.0.0.1:33001/eth/v1/beacon/states/head/validators | jq '.data | length'

# EL block number (port from `make show`)
curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"eth_blockNumber","params":[],"id":1}' \
  http://127.0.0.1:<el-rpc-port> | jq -r '.result'
```

## Development Notes

- Starlark files: 4-space indent, snake_case functions, UPPER_SNAKE_CASE constants
- All `plan.*` calls should include a `description` parameter for readable progress output
- Network ID: `3151908`
- SSV nodes use mDNS discovery (local) or discv5 (with ENR bootnodes)
- Default: 4-operator clusters with Byzantine fault tolerance
- `tail -f /dev/null` for idle service entrypoints (not `sleep 99999`)

## Troubleshooting

- **Kurtosis version mismatch**: `brew upgrade kurtosis-tech/tap/kurtosis-cli && kurtosis engine restart`
- **Docker not running**: Start Docker Desktop / OrbStack first
- **Stale enclave**: `make clean && make run`
- **Resource constraints**: Docker needs 8+ CPUs, 16GB+ RAM recommended
