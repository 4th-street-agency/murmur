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

## Over a URL

Some platforms cannot spawn a process on your Mac. For those, run the server as an HTTP
endpoint and point them at it:

```
MURMUR_MCP_TOKEN=pick-a-secret \
  /Applications/Murmur.app/Contents/MacOS/murmur-mcp --http --port 8787
```

```json
{
  "mcpServers": {
    "murmur": {
      "url": "http://127.0.0.1:8787/mcp",
      "headers": { "Authorization": "Bearer pick-a-secret" }
    }
  }
}
```

It binds to the loopback interface, so it is reachable from this Mac and nowhere else.
Getting to it from a hosted platform means a tunnel you set up deliberately, and you want
`MURMUR_MCP_TOKEN` set before that exists: without it, anything that can reach the port
can read and rewrite your notes.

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
