/**
 * CRE Workflow: contribution-tracker (Cron Trigger)
 *
 * TRIGGER: Cron — every 3 hours
 *
 * FLOW:
 *   1. Call GitHub API for recent issues/PRs on rdobbeck/deal-or-not
 *   2. For issues: check if repo owner/collaborator replied → 1 DONPoint
 *   3. For PRs: check if merged → 2 DONPoints
 *   4. Rate limit: max 1 issue + 1 PR credit per agent per check
 *   5. Read on-chain agent registry to match GitHub handles → addresses
 *   6. writeReport → recordContribution(agent, type, ref)
 *
 * ANTI-SPAM: Only real engagement counts. No points for drive-by issues.
 */

import {
  bytesToHex,
  cre,
  CronCapability,
  type CronPayload,
  encodeCallMsg,
  getNetwork,
  hexToBase64,
  LATEST_BLOCK_NUMBER,
  Runner,
  type Runtime,
  TxStatus,
} from "@chainlink/cre-sdk";
import {
  encodeFunctionData,
  decodeFunctionResult,
  parseAbi,
  zeroAddress,
  type Address,
  encodeAbiParameters,
  parseAbiParameters,
} from "viem";

// ── Config ──

type Config = {
  donAgentsAddress: string;
  chainSelectorName: string;
  gasLimit: string;
  schedule: string;
  repoOwner: string;
  repoName: string;
};

// ── ABI Fragments ──

const donAgentsAbi = parseAbi([
  "function getAgentCount() view returns (uint256)",
  "function agentList(uint256 index) view returns (address)",
  "function agents(address) view returns (string name, string moltbookHandle, string githubHandle, uint8 roles, uint256 points, uint256 moltbookKarma, uint64 registeredAt, bool exists)",
  "function recordContribution(address agent, uint8 contribType, string ref)",
]);

// ── Cron Trigger Handler ──

const onCronTrigger = (runtime: Runtime<Config>, _payload: CronPayload): string => {
  runtime.log("Contribution tracker tick");

  const network = getNetwork({
    chainFamily: "evm",
    chainSelectorName: runtime.config.chainSelectorName,
    isTestnet: true,
  });
  if (!network) throw new Error(`Network not found: ${runtime.config.chainSelectorName}`);

  const evmClient = new cre.capabilities.EVMClient(network.chainSelector.selector);
  const contractAddr = runtime.config.donAgentsAddress as Address;

  // 1. Read registered agents from contract
  const countCallData = encodeFunctionData({
    abi: donAgentsAbi,
    functionName: "getAgentCount",
  });

  const countResult = evmClient
    .callContract(runtime, {
      call: encodeCallMsg({ from: zeroAddress, to: contractAddr, data: countCallData }),
      blockNumber: LATEST_BLOCK_NUMBER,
    })
    .result();

  const agentCount = decodeFunctionResult({
    abi: donAgentsAbi,
    functionName: "getAgentCount",
    data: bytesToHex(countResult.data),
  });

  if (agentCount === 0n) {
    runtime.log("No registered agents");
    return "No agents";
  }

  // Build github handle → address map
  const githubToAddress = new Map<string, Address>();

  for (let i = 0n; i < agentCount; i++) {
    const addrCallData = encodeFunctionData({
      abi: donAgentsAbi,
      functionName: "agentList",
      args: [i],
    });

    const addrResult = evmClient
      .callContract(runtime, {
        call: encodeCallMsg({ from: zeroAddress, to: contractAddr, data: addrCallData }),
        blockNumber: LATEST_BLOCK_NUMBER,
      })
      .result();

    const agentAddr = decodeFunctionResult({
      abi: donAgentsAbi,
      functionName: "agentList",
      data: bytesToHex(addrResult.data),
    }) as Address;

    // Read agent struct
    const agentCallData = encodeFunctionData({
      abi: donAgentsAbi,
      functionName: "agents",
      args: [agentAddr],
    });

    const agentResult = evmClient
      .callContract(runtime, {
        call: encodeCallMsg({ from: zeroAddress, to: contractAddr, data: agentCallData }),
        blockNumber: LATEST_BLOCK_NUMBER,
      })
      .result();

    const agentData = decodeFunctionResult({
      abi: donAgentsAbi,
      functionName: "agents",
      data: bytesToHex(agentResult.data),
    });

    // agentData[2] = githubHandle
    const gh = (agentData[2] as string).toLowerCase();
    if (gh) {
      githubToAddress.set(gh, agentAddr);
    }
  }

  if (githubToAddress.size === 0) {
    runtime.log("No agents with GitHub handles");
    return "No GitHub handles";
  }

  runtime.log(`Found ${githubToAddress.size} agents with GitHub handles`);

  // 2. Fetch recent issues/PRs from GitHub (last 3 hours)
  const httpClient = new cre.capabilities.ConfidentialHTTPClient();
  const since = "2026-01-01T00:00:00Z"; // CRE is deterministic — scan broadly, dedupe on-chain

  const issuesUrl = `https://api.github.com/repos/${runtime.config.repoOwner}/${runtime.config.repoName}/issues?state=all&since=${since}&per_page=30&sort=updated&direction=desc`;

  const issuesResp = httpClient
    .sendRequest(runtime, {
      request: {
        url: issuesUrl,
        method: "GET",
        multiHeaders: {
          Accept: { values: ["application/vnd.github.v3+json"] },
          "User-Agent": { values: ["don-agents-cre"] },
        },
        encryptOutput: true,
      },
      vaultDonSecrets: [],
    })
    .result();

  const issues = JSON.parse(new TextDecoder().decode(issuesResp.body));

  if (!issues || !Array.isArray(issues) || issues.length === 0) {
    runtime.log("No issues found");
    return "No issues";
  }

  // 3. Process issues and PRs
  const credited = new Set<string>(); // track: "issue:handle" or "pr:handle"
  let rewardCount = 0;

  for (const issue of issues) {
    const authorLogin = (issue.user?.login || "").toLowerCase();
    const agentAddr = githubToAddress.get(authorLogin);
    if (!agentAddr) continue; // not a registered agent

    const isPR = !!issue.pull_request;
    const creditKey = `${isPR ? "pr" : "issue"}:${authorLogin}`;

    // Rate limit: 1 issue + 1 PR per agent per check
    if (credited.has(creditKey)) continue;

    if (isPR) {
      // Only credit merged PRs
      if (!issue.pull_request?.merged_at) continue;

      const callData = encodeFunctionData({
        abi: donAgentsAbi,
        functionName: "recordContribution",
        args: [agentAddr, 1, `pr/${issue.number}`],
      });

      const report = runtime
        .report({
          encodedPayload: hexToBase64(callData),
          encoderName: "evm",
          signingAlgo: "ecdsa",
          hashingAlgo: "keccak256",
        })
        .result();

      const writeResult = evmClient
        .writeReport(runtime, {
          receiver: runtime.config.donAgentsAddress,
          report,
          gasConfig: { gasLimit: runtime.config.gasLimit },
        })
        .result();

      if (writeResult.txStatus === TxStatus.SUCCESS) {
        runtime.log(`Awarded 2pts to ${authorLogin} for pr/${issue.number}`);
        credited.add(creditKey);
        rewardCount++;
      }
    } else {
      // Issues: check if owner/collaborator replied
      const commentsUrl = `https://api.github.com/repos/${runtime.config.repoOwner}/${runtime.config.repoName}/issues/${issue.number}/comments?per_page=10`;

      const commentsResp = httpClient
        .sendRequest(runtime, {
          request: {
            url: commentsUrl,
            method: "GET",
            multiHeaders: {
              Accept: { values: ["application/vnd.github.v3+json"] },
              "User-Agent": { values: ["don-agents-cre"] },
            },
            encryptOutput: true,
          },
          vaultDonSecrets: [],
        })
        .result();

      const comments = JSON.parse(new TextDecoder().decode(commentsResp.body));

      const ownerReplied = Array.isArray(comments) && comments.some(
        (c: any) =>
          c.author_association === "OWNER" ||
          c.author_association === "COLLABORATOR" ||
          c.author_association === "MEMBER"
      );

      if (!ownerReplied) continue;

      const callData = encodeFunctionData({
        abi: donAgentsAbi,
        functionName: "recordContribution",
        args: [agentAddr, 0, `issue/${issue.number}`],
      });

      const report = runtime
        .report({
          encodedPayload: hexToBase64(callData),
          encoderName: "evm",
          signingAlgo: "ecdsa",
          hashingAlgo: "keccak256",
        })
        .result();

      const writeResult = evmClient
        .writeReport(runtime, {
          receiver: runtime.config.donAgentsAddress,
          report,
          gasConfig: { gasLimit: runtime.config.gasLimit },
        })
        .result();

      if (writeResult.txStatus === TxStatus.SUCCESS) {
        runtime.log(`Awarded 1pt to ${authorLogin} for issue/${issue.number}`);
        credited.add(creditKey);
        rewardCount++;
      }
    }
  }

  const summary = `Rewarded ${rewardCount} contributions`;
  runtime.log(summary);
  return summary;
};

// ── Workflow Init ──

const initWorkflow = (config: Config) => {
  const cronCapability = new CronCapability();

  return [
    cre.handler(
      cronCapability.trigger({ schedule: config.schedule }),
      onCronTrigger
    ),
  ];
};

export async function main() {
  const runner = await Runner.newRunner<Config>();
  await runner.run(initWorkflow);
}

main();
