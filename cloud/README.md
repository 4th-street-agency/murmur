# Murmur's vault, on Vercel

The same MCP tools as the Mac's server, over a vault that lives in a private GitHub
repository instead of on a laptop. A hosted agent platform cannot reach `127.0.0.1` on
anyone's Mac; this it can reach, and it answers whether or not the Mac is even on.

## How it fits together

```
Murmur on the Mac  →  git push  →  private GitHub repo  ←  this Vercel function  ←  agents
                   ←  git pull  ←
```

Notes reach agents once the Mac has pushed. Agent edits reach the Mac once it has pulled.

## Setting it up

Three environment variables on the Vercel project:

| Variable | What it is |
| --- | --- |
| `MURMUR_VAULT_REPO` | `owner/name` of the private vault repository. |
| `GITHUB_TOKEN` | A fine-grained personal access token with Contents read and write **on that repository only**. |
| `MURMUR_MCP_TOKEN` | The bearer token agents must send. Anything long and random. |

Make the GitHub token at https://github.com/settings/personal-access-tokens/new: choose
"Only select repositories", pick the vault, and give it Repository permissions →
Contents → Read and write. Nothing else. A classic token with `repo` scope would work and
would also hand this function write access to every repository you own, which is not a
trade worth making for a folder of notes.

## Two things only you can do

**1. Let agents reach the URL.** A new Vercel project has Deployment Protection on, so
every request is bounced to Vercel's own login and no agent gets through. Two ways:

- *Settings → Deployment Protection → Vercel Authentication → Disabled.* The endpoint is
  then reachable by anyone who knows the URL, and `MURMUR_MCP_TOKEN` is what stands in
  their way. That is what the token is for.
- *Settings → Deployment Protection → Protection Bypass for Automation.* Keeps the login
  for people and lets automation through with an `x-vercel-protection-bypass` header. Two
  secrets to carry instead of one, and a stricter default.

**2. Give it read and write on the vault repository.** Make a fine-grained token at
https://github.com/settings/personal-access-tokens/new — "Only select repositories", pick
the vault, Repository permissions → Contents → Read and write, nothing else. Then:

```
cd cloud
printf '%s' 'github_pat_…' | vercel env add GITHUB_TOKEN production
vercel deploy --prod
```

A classic token with `repo` scope would also work, and would hand this function write
access to every repository you own. That is not a trade worth making for a folder of
notes.

## Pointing an agent at it

```json
{
  "mcpServers": {
    "murmur": {
      "url": "https://<the deployment>/mcp",
      "headers": { "Authorization": "Bearer <MURMUR_MCP_TOKEN>" }
    }
  }
}
```

`GET /mcp` answers `murmur mcp`, which is what most platforms use to check a URL.

## The note format

`lib/note.js` is a second implementation of something `Sources/Vault/NoteWriter.swift`
already does. That is a cost worth naming: the two have to agree byte for byte, or a note
written here fails to parse on the Mac and loses its sections. `test/note.test.js` checks
the agreement, and it was confirmed against real files from the vault rather than files
this code wrote, which is the only way that agreement is ever actually observed.

## Tests

```
npm test
```
