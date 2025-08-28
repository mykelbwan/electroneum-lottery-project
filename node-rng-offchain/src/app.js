require("@dotenvx/dotenvx").config();
const { JsonRpcProvider, Wallet, Contract } = require("ethers");
const { randomBytes, createHash } = require("crypto");
const rngAbi = require("./rngAbi.json");

const { ETN_RPC_URL, PRIVATE_KEY, RNG_CONTRACT_ADDRESS } = process.env;

// Connect provider & wallet
const provider = new JsonRpcProvider(ETN_RPC_URL);
const wallet = new Wallet(PRIVATE_KEY, provider);

// Connect to deployed RNG contract
const rng = new Contract(RNG_CONTRACT_ADDRESS, rngAbi, wallet);

/**
 * Off-chain RNG service for Electroneum Lottery
 *
 * Flow:
 *  1. RNG contract emits RandomNumberRequested(lotteryId, seed, block)
 *  2. This service listens for the event
 *  3. It generates a secure random 256-bit number (using crypto)
 *  4. It sends fulfillRandomness() back to the contract
 *
 * If this service is DOWN:
 *  - The lottery will fallback to on-chain randomness
 *    after `fallbackDelay` blocks (configured in RNG contract).
 */
async function listenForRequests() {
  rng.on("RandomNumberRequested", async (lotteryId, seed, requestBlock) => {
    console.log(
      `Randomness requested for 
      lotteryId=${lotteryId.toString()} 
      (seed=${seed.toString()}) 
      (blockTime=${requestBlock})`
    );

    try {
      // Generate raw randomness
      const randomBuf = randomBytes(32);

      // Mix it with the seed for uniqueness
      const mixed = createHash("sha256")
        .update(seed.toString())
        .update(randomBuf)
        .digest("hex");

      // Generate 256-bit random number
      const rand = BigInt("0x" + mixed);

      console.log(`⚡ Generated off-chain randomness: ${rand}`);

      // Submit to RNG contract
      const tx = await rng.fulfillRandomness(lotteryId, rand);
      await tx.wait();

      console.log(
        `Fulfilled randomness for 
        lotteryId=${lotteryId.toString()} 
        tx: ${tx.hash}`
      );
    } catch (err) {
      console.error("❌ Error fulfilling randomness:", err);
    }
  });

  console.log("👂 Listening for randomness requests...");
}

// Start listener
listenForRequests();
