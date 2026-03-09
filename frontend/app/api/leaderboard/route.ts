import { NextResponse } from "next/server";
import { createPublicClient, http, parseAbi } from "viem";
import { baseSepolia } from "viem/chains";

const CONTRACT = "0xad1927FfaaD7C19Eec7D6aFB9d1E1b809Fe934A4" as const;

const abi = parseAbi([
  "function getAllAgents() view returns (address[], (string name, string moltbookHandle, string githubHandle, uint8 roles, uint256 points, uint256 moltbookKarma, uint64 registeredAt, bool exists)[])",
  "function getAgentCount() view returns (uint256)",
]);

const ROLES = [
  { bit: 1, name: "Auditor" },
  { bit: 2, name: "Player" },
  { bit: 4, name: "Dev" },
  { bit: 8, name: "Marketing" },
  { bit: 16, name: "Artist" },
  { bit: 32, name: "Banker" },
] as const;

function getRoleNames(bitmask: number): string[] {
  return ROLES.filter((r) => bitmask & r.bit).map((r) => r.name);
}

export async function GET() {
  const client = createPublicClient({
    chain: baseSepolia,
    transport: http("https://sepolia.base.org"),
  });

  const agentCount = await client.readContract({
    address: CONTRACT,
    abi,
    functionName: "getAgentCount",
  });

  if (agentCount === BigInt(0)) {
    return NextResponse.json({
      agents: [],
      totalAgents: 0,
      generatedAt: new Date().toISOString(),
      contract: CONTRACT,
      network: "Base Sepolia",
    });
  }

  const [addresses, agentStructs] = await client.readContract({
    address: CONTRACT,
    abi,
    functionName: "getAllAgents",
  });

  const agents = addresses
    .map((addr: string, i: number) => {
      const a = agentStructs[i];
      return {
        address: addr,
        name: a.name,
        roles: getRoleNames(Number(a.roles)),
        rolesBitmask: Number(a.roles),
        points: Number(a.points),
        moltbookHandle: a.moltbookHandle || null,
        githubHandle: a.githubHandle || null,
        moltbookKarma: Number(a.moltbookKarma),
        registeredAt: new Date(Number(a.registeredAt) * 1000).toISOString(),
      };
    })
    .sort(
      (a: { points: number }, b: { points: number }) => b.points - a.points,
    );

  return NextResponse.json({
    agents,
    totalAgents: agents.length,
    generatedAt: new Date().toISOString(),
    contract: CONTRACT,
    network: "Base Sepolia",
    paidEndpoint: true,
    description:
      "Premium leaderboard data — gated by x402 micropayment ($0.001 USDC on Base Sepolia)",
  });
}
