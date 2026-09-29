# Murmur's vault, for agents

`murmur-mcp` is a Model Context Protocol server over Murmur's vault. Agents can search
your notes, read one whole, list folders, and write a new note.

It reads the folder of Markdown files directly rather than talking to the running app.
The vault is the product: a note is a file, and a file can be read whether or not Murmur
happens to be open. There is no port, no lifecycle to coordinate, and nothing that stops
working when you quit the app.

The server ships inside the app bundle, so there is nothing to build. Settings has an
Agents panel with the path and a copy button for each client's config.

## Build it yourself

```
swift build -c release --product murmur-mcp
```

The binary lands at `.build/release/murmur-mcp`. Copy it somewhere stable if you like:

```
cp .build/release/murmur-mcp /usr/local/bin/
```

Or just use the one inside the app:

```
/Applications/Murmur.app/Contents/MacOS/murmur-mcp
```

## Connect it

Claude Code:

```
claude mcp add murmur -- /usr/local/bin/murmur-mcp
```

Anything that takes the standard config shape, such as Claude Desktop:

```json
{
  "mcpServers": {
    "murmur": {
      "command": "/usr/local/bin/murmur-mcp"
    }
  }
}
```

It finds the vault from Murmur's own settings, so it reads whatever folder the app is
writing to without being told twice. Set `MURMUR_VAULT` to point it somewhere else:

```json
{
  "mcpServers": {
    "murmur": {
      "command": "/usr/local/bin/murmur-mcp",
      "env": { "MURMUR_VAULT": "~/Desktop/another-vault/notes" }
    }
  }
}
```

## Reachable from anywhere

A hosted agent platform cannot reach `127.0.0.1` on your Mac: that address is its own
machine. It needs a public address that forwards here, which is what a tunnel is.

```
brew install cloudflared
cloudflared tunnel --url http://127.0.0.1:8787
```

It prints an `https://something.trycloudflare.com` address. Give the platform that, plus
the bearer token, and it reaches the vault.

The tunnel connects **out** from this Mac and publishes the far end, so nothing here ever
listens on the network. That is why it is the shape to use rather than opening a port on
your router: there is no door for anyone to find, only one this Mac holds open, and
closing the terminal closes it.

Anyone holding the address and the token can read, rewrite and delete every note. Treat
the token the way you would a password, and remember the address is a secret too: a
`trycloudflare.com` name is not guessable, but it is not authentication either.

## Over a URL

Some platforms cannot spawn a process on your Mac. For those, run the server as an HTTP
endpoint and point them at it:

```
/Applications/Murmur.app/Contents/MacOS/murmur-mcp --http --port 8787
```

It makes a token the first time it runs and keeps it in
`~/Library/Application Support/Murmur/mcp-token`, readable by you and nobody else. It
prints it on startup, and Settings has a copy button for it. Set `MURMUR_MCP_TOKEN` to
supply your own instead, and nothing is written to disk.

There is no mode without a token. This endpoint can read, rewrite and delete every note,
and an unprotected one on a public address is a stranger's write access to your work.

```json
{
  "mcpServers": {
    "murmur": {
      "url": "http://127.0.0.1:8787/mcp",
      "headers": { "Authorization": "Bearer <the token>" }
    }
  }
}
```

It binds to the loopback interface, so it is reachable from this Mac and nowhere else.
Getting to it from a hosted platform means the tunnel above.

`GET` on the endpoint answers `murmur mcp`, which is what most platforms use to check a
URL before they trust it.

## What it offers

| Tool | What it does |
| --- | --- |
| `search_notes` | Words in the title, body, transcript, summary or tags. `#tag` searches tags. |
| `read_note` | One note whole: thoughts, transcript and summary. Takes a path from `search_notes`. |
| `list_notes` | Recent notes, newest first, optionally from one folder. |
| `list_folders` | The folders in the vault. |
| `create_note` | Writes a new note. Never lands on one that is already there. |
| `update_note` | Changes an existing note. Only the parts you give change. |
| `append_to_note` | Adds to the end of a note's thoughts, transcript or summary. |
| `delete_note` | Moves a note to the vault's trash. |
| `create_folder` | Makes a folder. |

## What this means

Agents have full read and write access to the vault. They can rewrite a note you wrote,
move it, retag it and delete it. That is deliberate.

Two things keep it survivable, and neither is a restriction on what an agent may ask for:

- **A delete is a move.** `delete_note` puts the file in `notes/.trash`, where Finder can
  still reach it. Nothing is destroyed.
- **The vault is a git-friendly folder of Markdown.** If you want an undo history across
  the board, `git init` in the vault gives you one, and every change an agent makes shows
  up as a diff.

`update_note` replaces whole sections. `append_to_note` is the safer call when adding to
a note somebody else wrote, and it is worth telling your agents to prefer it.

Nothing leaves the machine. The server talks over the pipe it was started on.

## Checking it by hand

```
echo '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | ./.build/release/murmur-mcp
```
