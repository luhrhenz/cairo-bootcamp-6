/**
 * Composable Autonomous Transfer Agent
 *
 * A multi-step agent workflow that:
 *  1. Fetches wallet balance
 *  2. Validates transfer conditions (balance > threshold)
 *  3. Executes a token transfer when conditions are met
 *  4. Calls a downstream agent / function after a successful transfer
 *  5. Logs every execution step with structured output
 *  6. Triggers alerts when balance drops below a configurable threshold
 *
 * Architecture follows the starknet-agentic layer model:
 *   Agent Loop → Starknet SDK (starknet.js) → Starknet L2
 *
 * Run:
 *   cp .env.example .env   # fill in your credentials
 *   npm start
 */

import dotenv from "dotenv";
import { fileURLToPath } from "url";
import { dirname, join } from "path";
import {
  Account,
  RpcProvider,
  Contract,
  CallData,
  cairo,
  uint256,
} from "starknet";

// ---------------------------------------------------------------------------
// Bootstrap
// ---------------------------------------------------------------------------

const __dirname = dirname(fileURLToPath(import.meta.url));
dotenv.config({ path: join(__dirname, ".env") });

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

const CONFIG = {
  RPC_URL:
    process.env.STARKNET_RPC_URL ||
    "https://starknet-mainnet.public.blastapi.io",
  ACCOUNT_ADDRESS: process.env.STARKNET_ACCOUNT_ADDRESS!,
  PRIVATE_KEY: process.env.STARKNET_PRIVATE_KEY!,

  // Transfer settings
  TRANSFER_TOKEN: (process.env.TRANSFER_TOKEN || "STRK") as TokenSymbol,
  TRANSFER_THRESHOLD: parseFloat(process.env.TRANSFER_THRESHOLD || "1.0"),
  TRANSFER_AMOUNT: process.env.TRANSFER_AMOUNT || "0.5",
  TRANSFER_RECIPIENT: process.env.TRANSFER_RECIPIENT || "",

  // Alert threshold — fire an alert when balance drops below this
  ALERT_THRESHOLD: parseFloat(process.env.ALERT_THRESHOLD || "0.2"),

  // Polling interval
  POLL_INTERVAL_MS: parseInt(process.env.POLL_INTERVAL_MS || "30000", 10),
};

// ---------------------------------------------------------------------------
// Token registry
// ---------------------------------------------------------------------------

type TokenSymbol = "ETH" | "STRK" | "USDC" | "USDT";

const TOKEN_ADDRESSES: Record<TokenSymbol, string> = {
  ETH: "0x049d36570d4e46f48e99674bd3fcc84644ddd6b96f7c741b1562b82f9e004dc7",
  STRK: "0x04718f5a0fc34cc1af16a1cdee98ffb20c31f5cd61d6ab07201858f4287c938d",
  USDC: "0x053c91253bc9682c04929ca02ed00b3e423f6710d2ee7e0d5ebb06f3ecf368a8",
  USDT: "0x068f5c6a61780768455de69077e07e89787839bf8166decfbf92b645209c0fb8",
};

const TOKEN_DECIMALS: Record<TokenSymbol, number> = {
  ETH: 18,
  STRK: 18,
  USDC: 6,
  USDT: 6,
};

// Minimal ERC-20 ABI (Cairo 1 style)
const ERC20_ABI = [
  {
    type: "interface",
    name: "openzeppelin::token::erc20::interface::IERC20",
    items: [
      {
        type: "function",
        name: "balance_of",
        inputs: [
          {
            name: "account",
            type: "core::starknet::contract_address::ContractAddress",
          },
        ],
        outputs: [{ type: "core::integer::u256" }],
        state_mutability: "view",
      },
      {
        type: "function",
        name: "transfer",
        inputs: [
          {
            name: "recipient",
            type: "core::starknet::contract_address::ContractAddress",
          },
          { name: "amount", type: "core::integer::u256" },
        ],
        outputs: [{ type: "core::bool" }],
        state_mutability: "external",
      },
    ],
  },
];

// ---------------------------------------------------------------------------
// Execution log types
// ---------------------------------------------------------------------------

type StepStatus = "ok" | "skipped" | "error" | "alert";

interface StepResult {
  step: string;
  status: StepStatus;
  detail: string;
  data?: Record<string, unknown>;
  timestamp: string;
}

interface ExecutionLog {
  runId: string;
  startedAt: string;
  steps: StepResult[];
  completedAt?: string;
  summary?: string;
}

// ---------------------------------------------------------------------------
// TransferAgent
// ---------------------------------------------------------------------------

class TransferAgent {
  private provider: RpcProvider;
  private account: Account;
  private isRunning = false;
  private runCount = 0;

  constructor() {
    this.provider = new RpcProvider({ nodeUrl: CONFIG.RPC_URL });
    this.account = new Account({
      provider: this.provider,
      address: CONFIG.ACCOUNT_ADDRESS,
      signer: CONFIG.PRIVATE_KEY,
    });
  }

  // -------------------------------------------------------------------------
  // Public API
  // -------------------------------------------------------------------------

  async start(): Promise<void> {
    console.log("=".repeat(60));
    console.log("  Composable Transfer Agent — starting");
    console.log("=".repeat(60));
    console.log(`  Account : ${this.account.address}`);
    console.log(`  Token   : ${CONFIG.TRANSFER_TOKEN}`);
    console.log(`  Threshold: ${CONFIG.TRANSFER_THRESHOLD} ${CONFIG.TRANSFER_TOKEN}`);
    console.log(`  Transfer : ${CONFIG.TRANSFER_AMOUNT} ${CONFIG.TRANSFER_TOKEN}`);
    console.log(`  Alert at : ${CONFIG.ALERT_THRESHOLD} ${CONFIG.TRANSFER_TOKEN}`);
    console.log(`  Interval : ${CONFIG.POLL_INTERVAL_MS / 1000}s`);
    console.log("=".repeat(60) + "\n");

    this.isRunning = true;
    await this.runLoop();
  }

  stop(): void {
    this.isRunning = false;
    console.log("\nAgent stopped. Total runs:", this.runCount);
  }

  // -------------------------------------------------------------------------
  // Main loop
  // -------------------------------------------------------------------------

  private async runLoop(): Promise<void> {
    while (this.isRunning) {
      this.runCount++;
      const log = await this.executeWorkflow();
      this.printLog(log);
      await this.sleep(CONFIG.POLL_INTERVAL_MS);
    }
  }

  // -------------------------------------------------------------------------
  // Step 1 — Fetch wallet balance
  // -------------------------------------------------------------------------

  private async fetchBalance(log: ExecutionLog): Promise<number | null> {
    const step = "fetch_balance";
    try {
      const tokenAddress = TOKEN_ADDRESSES[CONFIG.TRANSFER_TOKEN];
      const decimals = TOKEN_DECIMALS[CONFIG.TRANSFER_TOKEN];

      const contract = new Contract({
        abi: ERC20_ABI,
        address: tokenAddress,
        providerOrAccount: this.provider,
      });

      const raw = await contract.balance_of(this.account.address);
      // starknet.js v8 with Cairo 1 ABI returns u256 as bigint
      const rawBigInt: bigint =
        typeof raw === "bigint" ? raw : BigInt(raw.toString());
      const balance = Number(rawBigInt) / 10 ** decimals;

      log.steps.push({
        step,
        status: "ok",
        detail: `Balance fetched successfully`,
        data: {
          token: CONFIG.TRANSFER_TOKEN,
          balance,
          rawWei: rawBigInt.toString(),
        },
        timestamp: new Date().toISOString(),
      });

      return balance;
    } catch (err) {
      log.steps.push({
        step,
        status: "error",
        detail: `Failed to fetch balance: ${(err as Error).message}`,
        timestamp: new Date().toISOString(),
      });
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // Step 2 — Validate transfer condition
  // -------------------------------------------------------------------------

  private validateCondition(
    balance: number,
    log: ExecutionLog
  ): boolean {
    const step = "validate_condition";
    const transferAmount = parseFloat(CONFIG.TRANSFER_AMOUNT);
    const meetsThreshold = balance > CONFIG.TRANSFER_THRESHOLD;
    const hasSufficientFunds = balance >= transferAmount;
    const valid = meetsThreshold && hasSufficientFunds;

    log.steps.push({
      step,
      status: valid ? "ok" : "skipped",
      detail: valid
        ? `Condition met: balance ${balance} > threshold ${CONFIG.TRANSFER_THRESHOLD}`
        : `Condition not met: balance ${balance} (threshold ${CONFIG.TRANSFER_THRESHOLD}, need ${transferAmount})`,
      data: {
        balance,
        threshold: CONFIG.TRANSFER_THRESHOLD,
        transferAmount,
        meetsThreshold,
        hasSufficientFunds,
      },
      timestamp: new Date().toISOString(),
    });

    return valid;
  }

  // -------------------------------------------------------------------------
  // Step 3 — Execute transfer
  // -------------------------------------------------------------------------

  private async executeTransfer(
    log: ExecutionLog
  ): Promise<string | null> {
    const step = "execute_transfer";

    if (!CONFIG.TRANSFER_RECIPIENT) {
      log.steps.push({
        step,
        status: "error",
        detail: "TRANSFER_RECIPIENT is not configured",
        timestamp: new Date().toISOString(),
      });
      return null;
    }

    try {
      const tokenAddress = TOKEN_ADDRESSES[CONFIG.TRANSFER_TOKEN];
      const decimals = TOKEN_DECIMALS[CONFIG.TRANSFER_TOKEN];
      const amountFloat = parseFloat(CONFIG.TRANSFER_AMOUNT);
      const amountWei = BigInt(Math.floor(amountFloat * 10 ** decimals));

      // Build the transfer calldata
      const calldata = CallData.compile({
        recipient: CONFIG.TRANSFER_RECIPIENT,
        amount: cairo.uint256(amountWei),
      });

      const { transaction_hash } = await this.account.execute({
        contractAddress: tokenAddress,
        entrypoint: "transfer",
        calldata,
      });

      // Wait for acceptance
      await this.provider.waitForTransaction(transaction_hash);

      log.steps.push({
        step,
        status: "ok",
        detail: `Transfer executed successfully`,
        data: {
          txHash: transaction_hash,
          token: CONFIG.TRANSFER_TOKEN,
          amount: CONFIG.TRANSFER_AMOUNT,
          recipient: CONFIG.TRANSFER_RECIPIENT,
        },
        timestamp: new Date().toISOString(),
      });

      return transaction_hash;
    } catch (err) {
      log.steps.push({
        step,
        status: "error",
        detail: `Transfer failed: ${(err as Error).message}`,
        timestamp: new Date().toISOString(),
      });
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // Step 4 — Post-transfer downstream call
  //
  // This is the "call another function or agent" step.
  // Replace / extend onPostTransfer() to chain into another agent,
  // invoke a contract, or trigger an A2A task.
  // -------------------------------------------------------------------------

  private async onPostTransfer(
    txHash: string,
    log: ExecutionLog
  ): Promise<void> {
    const step = "post_transfer_hook";
    try {
      const result = await this.downstreamAction(txHash);
      log.steps.push({
        step,
        status: "ok",
        detail: "Downstream action completed",
        data: { txHash, ...result },
        timestamp: new Date().toISOString(),
      });
    } catch (err) {
      log.steps.push({
        step,
        status: "error",
        detail: `Downstream action failed: ${(err as Error).message}`,
        timestamp: new Date().toISOString(),
      });
    }
  }

  /**
   * Downstream action stub.
   *
   * Swap this out for:
   *  - An A2A task dispatch:  adapter.createTaskFromTransaction(txHash, prompt)
   *  - A contract invocation: account.execute({ contractAddress, entrypoint, calldata })
   *  - An HTTP webhook:       fetch(WEBHOOK_URL, { method: "POST", body: JSON.stringify({txHash}) })
   *  - Another agent call:    secondaryAgent.handleTransferEvent(txHash)
   */
  private async downstreamAction(
    txHash: string
  ): Promise<Record<string, unknown>> {
    // Default: re-fetch balance to confirm the new state
    const tokenAddress = TOKEN_ADDRESSES[CONFIG.TRANSFER_TOKEN];
    const decimals = TOKEN_DECIMALS[CONFIG.TRANSFER_TOKEN];

    const contract = new Contract({
      abi: ERC20_ABI,
      address: tokenAddress,
      providerOrAccount: this.provider,
    });

    const raw = await contract.balance_of(this.account.address);
    const rawBigInt: bigint =
      typeof raw === "bigint" ? raw : BigInt(raw.toString());
    const newBalance = Number(rawBigInt) / 10 ** decimals;

    return {
      action: "balance_recheck",
      newBalance,
      confirmedTx: txHash,
    };
  }

  // -------------------------------------------------------------------------
  // Step 5 — Alert check
  // -------------------------------------------------------------------------

  private checkAlert(balance: number, log: ExecutionLog): void {
    const step = "alert_check";
    const triggered = balance < CONFIG.ALERT_THRESHOLD;

    log.steps.push({
      step,
      status: triggered ? "alert" : "ok",
      detail: triggered
        ? `ALERT: Balance ${balance.toFixed(6)} ${CONFIG.TRANSFER_TOKEN} is below alert threshold ${CONFIG.ALERT_THRESHOLD}`
        : `Balance ${balance.toFixed(6)} ${CONFIG.TRANSFER_TOKEN} is above alert threshold`,
      data: {
        balance,
        alertThreshold: CONFIG.ALERT_THRESHOLD,
        triggered,
      },
      timestamp: new Date().toISOString(),
    });

    if (triggered) {
      // In production: send to PagerDuty, Slack, email, or an A2A alert agent
      this.dispatchAlert(balance);
    }
  }

  /**
   * Alert dispatch stub.
   *
   * Replace with your preferred notification channel:
   *  - Slack webhook
   *  - PagerDuty event
   *  - Email via SendGrid
   *  - A2A alert agent task
   */
  private dispatchAlert(balance: number): void {
    const msg =
      `[ALERT] ${new Date().toISOString()} | ` +
      `${CONFIG.TRANSFER_TOKEN} balance ${balance.toFixed(6)} ` +
      `dropped below threshold ${CONFIG.ALERT_THRESHOLD}`;
    console.error("\n" + "!".repeat(60));
    console.error(msg);
    console.error("!".repeat(60) + "\n");
    // TODO: replace console.error with your notification integration
  }

  // -------------------------------------------------------------------------
  // Orchestrator — wires all steps together
  // -------------------------------------------------------------------------

  private async executeWorkflow(): Promise<ExecutionLog> {
    const log: ExecutionLog = {
      runId: `run-${this.runCount}-${Date.now()}`,
      startedAt: new Date().toISOString(),
      steps: [],
    };

    // Step 1: fetch balance
    const balance = await this.fetchBalance(log);
    if (balance === null) {
      log.completedAt = new Date().toISOString();
      log.summary = "Aborted: could not fetch balance";
      return log;
    }

    // Step 5 (alert) runs regardless of transfer outcome
    this.checkAlert(balance, log);

    // Step 2: validate condition
    const conditionMet = this.validateCondition(balance, log);
    if (!conditionMet) {
      log.completedAt = new Date().toISOString();
      log.summary = "Skipped: transfer condition not met";
      return log;
    }

    // Step 3: execute transfer
    const txHash = await this.executeTransfer(log);
    if (!txHash) {
      log.completedAt = new Date().toISOString();
      log.summary = "Failed: transfer did not complete";
      return log;
    }

    // Step 4: downstream hook
    await this.onPostTransfer(txHash, log);

    log.completedAt = new Date().toISOString();
    log.summary = `Transfer complete. tx=${txHash}`;
    return log;
  }

  // -------------------------------------------------------------------------
  // Logging
  // -------------------------------------------------------------------------

  private printLog(log: ExecutionLog): void {
    const icons: Record<StepStatus, string> = {
      ok: "✅",
      skipped: "⏭️ ",
      error: "❌",
      alert: "🚨",
    };

    console.log(`\n── Run #${this.runCount} [${log.runId}] ──────────────────────`);
    for (const s of log.steps) {
      console.log(`  ${icons[s.status]} [${s.step}] ${s.detail}`);
      if (s.data) {
        for (const [k, v] of Object.entries(s.data)) {
          console.log(`       ${k}: ${v}`);
        }
      }
    }
    console.log(`  📋 Summary: ${log.summary}`);
    console.log(`  ⏱  ${log.startedAt} → ${log.completedAt}`);
  }

  // -------------------------------------------------------------------------
  // Utilities
  // -------------------------------------------------------------------------

  private sleep(ms: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

async function main(): Promise<void> {
  if (!CONFIG.ACCOUNT_ADDRESS || !CONFIG.PRIVATE_KEY) {
    console.error("❌  Missing required environment variables.");
    console.error("    Set STARKNET_ACCOUNT_ADDRESS and STARKNET_PRIVATE_KEY in .env");
    process.exit(1);
  }

  const agent = new TransferAgent();

  process.on("SIGINT", () => {
    agent.stop();
    process.exit(0);
  });

  await agent.start();
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main().catch((err) => {
    console.error("Fatal:", err);
    process.exit(1);
  });
}

export { TransferAgent };
export type { ExecutionLog, StepResult };
