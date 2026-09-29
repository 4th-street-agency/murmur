// The endpoint agents point at.
//
// One URL that takes a POSTed JSON-RPC message and answers with one, which is the shape
// anything able to make a request can use. No session, no stream: every call carries what
// it needs, which is what lets a serverless function serve it at all.

import { handle, Vault } from "../lib/server.js";

/// Compares without saying how much of the token was right.
function tokenMatches(given, expected) {
  if (!given || !expected) return false;
  const a = Buffer.from(given, "utf8");
  const b = Buffer.from(expected, "utf8");
  let difference = a.length === b.length ? 0 : 1;
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    difference |= (a[i] ?? 0) ^ (b[i] ?? 0);
  }
  return difference === 0;
}

export default async function handler(request, response) {
  if (request.method === "GET") {
    return response.status(200).send("murmur mcp\n");
  }
  if (request.method !== "POST") {
    return response.status(405).json({ error: "post a JSON-RPC message" });
  }

  const expected = process.env.MURMUR_MCP_TOKEN;
  if (!expected) {
    // Refused rather than served openly. This endpoint can read, rewrite and delete every
    // note, and a public URL with no token is a stranger's write access.
    return response.status(500).json({ error: "MURMUR_MCP_TOKEN is not set on the server" });
  }
  // From the header, or from the URL when that is all a platform will take. The header is
  // the better place: a query string ends up in access logs, browser history and referrer
  // headers, so a URL carrying the token is a secret written down in several places at
  // once. Both are accepted because a platform that only takes a URL is otherwise no use
  // at all, and a token in a URL still beats no token.
  const header = request.headers.authorization || "";
  const fromHeader = header.startsWith("Bearer ") ? header.slice(7) : header;
  const fromQuery =
    request.query?.token ||
    new URL(request.url, "http://x").searchParams.get("token") ||
    "";
  if (!tokenMatches(fromHeader, expected) && !tokenMatches(fromQuery, expected)) {
    return response.status(401).json({ error: "bad token" });
  }

  const repo = process.env.MURMUR_VAULT_REPO;
  const github = process.env.GITHUB_TOKEN;
  if (!repo || !github) {
    return response
      .status(500)
      .json({ error: "MURMUR_VAULT_REPO and GITHUB_TOKEN must be set on the server" });
  }

  const message =
    typeof request.body === "string" ? JSON.parse(request.body) : request.body;
  const vault = new Vault({
    repo,
    token: github,
    branch: process.env.MURMUR_VAULT_BRANCH || "main",
  });

  const reply = await handle(message, vault);
  // A notification. Accepted, with nothing to say back.
  if (!reply) return response.status(202).end();
  return response.status(200).json(reply);
}
