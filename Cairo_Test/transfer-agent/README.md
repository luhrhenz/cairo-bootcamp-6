# Composable Autonomous Transfer Agent

A multi-step autonomous agent that runs a conditional transfer workflow on Starknet.

## What It Does

Each polling cycle executes this pipeline:

```
Step 1 — fetch_balance       → read token balance from chain
Step 2 — validate_condition  → check balance > threshold AND balance >= transfer amount
Step 3 — execute_transfer    → send tokens to recipient (skipped if condition not met)
Step 4 — post_transfer_hook  → call downstream function / agent after a successful transfer
Step 5 — alert_check         → fire an alert if balance drops below the alert threshold
```

Every step is logged with status (`ok` | `skipped` | `error` | `alert`) and structured data.

## Setup

```bash
cd examples/transfer-agent
npm install
cp .env.example .env
# Edit .env with your credentials and transfer parameters
```

### Required `.env` fields

| Variable | Description |
|---|---|
| `STARKNET_RPC_URL` | Starknet RPC endpoint |
| `STARKNET_ACCOUNT_ADDRESS` | Your agent wallet address |
| `STARKNET_PRIVATE_KEY` | Private key (keep secret) |
| `TRANSFER_RECIPIENT` | Address to send tokens to |

### Optional `.env` fields

| Variable | Default | Description |
|---|---|---|
| `TRANSFER_TOKEN` | `STRK` | Token to operate on (`ETH`, `STRK`, `USDC`, `USDT`) |
| `TRANSFER_THRESHOLD` | `1.0` | Minimum balance required to trigger a transfer |
| `TRANSFER_AMOUNT` | `0.5` | Amount to transfer when conditions are met |
| `ALERT_THRESHOLD` | `0.2` | Balance level that triggers an alert |
| `POLL_INTERVAL_MS` | `30000` | How often to run the workflow (ms) |

## Run

```bash
# Production
npm start

# Development (hot reload)
npm run dev
```

## Sample Output

```
============================================================
  Composable Transfer Agent — starting
============================================================
  Account : 0xabc...
  Token   : STRK
  Threshold: 1.0 STRK
  Transfer : 0.5 STRK
  Alert at : 0.2 STRK
  Interval : 30s
============================================================

── Run #1 [run-1-1716200000000] ──────────────────────
  ✅ [fetch_balance] Balance fetched successfully
       token: STRK
       balance: 2.5
  ✅ [alert_check] Balance 2.500000 STRK is above alert threshold
  ✅ [validate_condition] Condition met: balance 2.5 > threshold 1
  ✅ [execute_transfer] Transfer executed successfully
       txHash: 0x123...
       amount: 0.5
       recipient: 0xdef...
  ✅ [post_transfer_hook] Downstream action completed
       action: balance_recheck
       newBalance: 2.0
  📋 Summary: Transfer complete. tx=0x123...
  ⏱  2026-05-20T10:00:00.000Z → 2026-05-20T10:00:05.123Z
```

## Extending the Agent

### Plug in a different downstream action (Step 4)

Replace `downstreamAction()` in `index.ts` with any of:

```typescript
// A2A task dispatch
import { StarknetA2AAdapter } from "@starknet-agentic/a2a";
const task = await adapter.createTaskFromTransaction(txHash, "Transfer confirmed — rebalance portfolio");

// Contract invocation
await account.execute({ contractAddress, entrypoint: "on_transfer", calldata });

// HTTP webhook
await fetch(process.env.WEBHOOK_URL!, {
  method: "POST",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ txHash, amount: CONFIG.TRANSFER_AMOUNT }),
});

// Another agent
await secondaryAgent.handleTransferEvent(txHash);
```

### Plug in a real alert channel (Step 5)

Replace `dispatchAlert()` in `index.ts`:

```typescript
// Slack
await fetch(process.env.SLACK_WEBHOOK_URL!, {
  method: "POST",
  body: JSON.stringify({ text: `Balance alert: ${balance} ${CONFIG.TRANSFER_TOKEN}` }),
});

// PagerDuty, email, SMS — same pattern
```

### Multi-token monitoring

Instantiate multiple agents with different `TRANSFER_TOKEN` values, or extend
`fetchBalance()` to use `starknet_get_balances` (batch RPC) for a portfolio view.

## Architecture

```
TransferAgent
  └── executeWorkflow()          ← orchestrator, runs every POLL_INTERVAL_MS
        ├── fetchBalance()       ← starknet.js ERC-20 balance_of call
        ├── checkAlert()         ← fires dispatchAlert() when below threshold
        ├── validateCondition()  ← pure logic, no network calls
        ├── executeTransfer()    ← account.execute() → transfer entrypoint
        └── onPostTransfer()     ← calls downstreamAction() (swap it out freely)
```

This follows the starknet-agentic layer model:

```
Agent Loop (this file)
  → Starknet SDK (starknet.js v9)
    → Starknet L2
```
