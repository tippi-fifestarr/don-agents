import { paymentProxy } from "@x402/next";
import { x402ResourceServer, HTTPFacilitatorClient } from "@x402/core/server";
import { ExactEvmScheme } from "@x402/evm/exact/server";

const facilitatorUrl =
  process.env.FACILITATOR_URL || "https://facilitator.x402.org";

const payToAddress = (process.env.X402_PAY_TO_ADDRESS ||
  "0x0000000000000000000000000000000000000000") as `0x${string}`;

const facilitatorClient = new HTTPFacilitatorClient({ url: facilitatorUrl });

const server = new x402ResourceServer(facilitatorClient);
server.register("eip155:84532", new ExactEvmScheme());

// Next.js 16 uses "proxy" instead of "middleware"
export const proxy = paymentProxy(
  {
    "/api/leaderboard": {
      accepts: [
        {
          scheme: "exact",
          price: "$0.001",
          network: "eip155:84532", // Base Sepolia
          payTo: payToAddress,
        },
      ],
      description:
        "DON Agents premium leaderboard — detailed stats and contribution history",
      mimeType: "application/json",
    },
  },
  server,
);

export const config = {
  matcher: ["/api/leaderboard"],
};
