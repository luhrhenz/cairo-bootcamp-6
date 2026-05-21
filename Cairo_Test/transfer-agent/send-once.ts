/**
 * One-shot transfer script
 * Runs the workflow once and exits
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
} from "starknet";

const __dirname = dirname(fileURLToPath(import.meta.url));
dotenv.config({ path: join(__dirname, ".env") });

const CONFIG = {
  RPC_URL: process.env.STARKNET_RPC_URL!,
  ACCOUNT_ADDRESS: process.env.STARKNET_ACCOUNT_ADDRESS!,
  PRIVATE_KEY: process.env.STARKNET_PRIVATE_KEY!,
  TRANSFER_TOKEN: process.env.TRANSFER_TOKEN || "STRK",
  TRANSFER_AMOUNT: process.env.TRANSFER_AMOUNT || "10",
  TRANSFER_RECIPIENT: process.env.TRANSFER_RECIPIENT!,
};

const TOKEN_ADDRESSES: Record<string, string> = {
  ETH: "0x049d36570d4e46f48e99674bd3fcc84644ddd6b96f7c741b1562b82f9e004dc7",
  STRK: "0x04718f5a0fc34cc1af16a1cdee98ffb20c31f5cd61d6ab07201858f4287c938d",
  USDC: "0x053c91253bc9682c04929ca02ed00b3e423f6710d2ee7e0d5ebb06f3ecf368a8",
  USDT: "0x068f5c6a61780768455de69077e07e89787839bf8166decfbf92b645209c0fb8",
};

const TOKEN_DECIMALS: Record<string, number> = {
  ETH: 18,
  STRK: 18,
  USDC: 6,
  USDT: 6,
};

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

async function main() {
  console.log("=".repeat(60));
  console.log("  One-Shot Transfer");
  console.log("=".repeat(60));
  console.log(`  From     : ${CONFIG.ACCOUNT_ADDRESS}`);
  console.log(`  To       : ${CONFIG.TRANSFER_RECIPIENT}`);
  console.log(`  Amount   : ${CONFIG.TRANSFER_AMOUNT} ${CONFIG.TRANSFER_TOKEN}`);
  console.log(`  RPC      : ${CONFIG.RPC_URL}`);
  console.log("=".repeat(60) + "\n");

  const provider = new RpcProvider({ nodeUrl: CONFIG.RPC_URL });
  const account = new Account({
    provider,
    address: CONFIG.ACCOUNT_ADDRESS,
    signer: CONFIG.PRIVATE_KEY,
  });

  // Check balance
  console.log("📊 Checking balance...");
  const tokenAddress = TOKEN_ADDRESSES[CONFIG.TRANSFER_TOKEN];
  const decimals = TOKEN_DECIMALS[CONFIG.TRANSFER_TOKEN];

  const contract = new Contract({
    abi: ERC20_ABI,
    address: tokenAddress,
    providerOrAccount: provider,
  });

  const raw = await contract.balance_of(account.address);
  const rawBigInt: bigint = typeof raw === "bigint" ? raw : BigInt(raw.toString());
  const balance = Number(rawBigInt) / 10 ** decimals;

  console.log(`   Balance: ${balance.toFixed(6)} ${CONFIG.TRANSFER_TOKEN}\n`);

  const transferAmount = parseFloat(CONFIG.TRANSFER_AMOUNT);
  if (balance < transferAmount) {
    console.error(`❌ Insufficient balance. Need ${transferAmount}, have ${balance}`);
    process.exit(1);
  }

  // Execute transfer
  console.log("🚀 Executing transfer...");
  const amountWei = BigInt(Math.floor(transferAmount * 10 ** decimals));

  const calldata = CallData.compile({
    recipient: CONFIG.TRANSFER_RECIPIENT,
    amount: cairo.uint256(amountWei),
  });

  const { transaction_hash } = await account.execute({
    contractAddress: tokenAddress,
    entrypoint: "transfer",
    calldata,
  });

  console.log(`   Transaction submitted: ${transaction_hash}`);
  console.log("   Waiting for acceptance...");

  await provider.waitForTransaction(transaction_hash);

  console.log(`\n✅ Transfer complete!`);
  console.log(`   TX: ${transaction_hash}`);
  console.log(`   Amount: ${CONFIG.TRANSFER_AMOUNT} ${CONFIG.TRANSFER_TOKEN}`);
  console.log(`   To: ${CONFIG.TRANSFER_RECIPIENT}`);
}

main().catch((err) => {
  console.error("\n❌ Error:", err.message);
  process.exit(1);
});
