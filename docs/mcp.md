# Murmur's vault, for agents

`murmur-mcp` is a Model Context Protocol server over Murmur's vault. Agents can search
your notes, read one whole, list folders, and write a new note.

It reads the folder of Markdown files directly rather than talking to the running app.
The vault is the product: a note is a file, and a file can be read whether or not Murmur
happens to be open. There is no port, no lifecycle to coordinate, and nothing that stops
working when you quit the app.

## Build it

```
swift build -c release --product murmur-mcp
```

The binary lands at `.build/release/murmur-mcp`. Copy it somewhere stable if you like:

```
cp .build/release/murmur-mcp /usr/local/bin/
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

## What it offers

| Tool | What it does |
| --- | --- |
| `search_notes` | Words in the title, body, transcript, summary or tags. `#tag` searches tags. |
| `read_note` | One note whole: thoughts, transcript and summary. Takes a path from `search_notes`. |
| `list_notes` | Recent notes, newest first, optionally from one folder. |
| `list_folders` | The folders in the vault. |
| `create_note` | Writes a new note. Only ever adds. |

## What it will not do

There is no tool that deletes, overwrites or edits an existing note, and `create_note`
never lands on a file that is already there. An agent given this server can add to the
vault and read from it; it cannot lose anything in it. That is a deliberate limit, and
there is a test asserting no such tool has quietly appeared.

Nothing leaves the machine. The server talks over the pipe it was started on.

## Checking it by hand

```
echo '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | ./.build/release/murmur-mcp
```
