import assert from "node:assert/strict";
import { test } from "node:test";
import { callTool, handle, TOOLS } from "../lib/server.js";
import { parse, serialise } from "../lib/note.js";

/// The vault as a dictionary, so the tools can be exercised without a network.
class FakeVault {
  constructor(files = {}) {
    this.files = { ...files };
    this.messages = [];
  }
  async notePaths() {
    return Object.keys(this.files)
      .filter((p) => p.startsWith("notes/") && p.endsWith(".md"))
      .filter((p) => !p.split("/").some((part) => part.startsWith(".")));
  }
  async read(path) {
    if (!(path in this.files)) throw new Error("404");
    return { text: this.files[path], sha: `sha-${path}` };
  }
  async write(path, text, message) {
    this.files[path] = text;
    this.messages.push(message);
  }
  async remove(path, message) {
    delete this.files[path];
    this.messages.push(message);
  }
  async exists(path) {
    return path in this.files;
  }
}

function note(title, { thoughts = "body", folder = null, tags = [] } = {}) {
  // Local time, because that is what the filename is built from. Building it in UTC put
  // the note at a different hour and the canonical path stopped matching.
  return serialise({
    title, startedAt: new Date(2026, 8, 28, 14, 53),
    tags, style: null, summary: "", thoughts, transcript: "", folder,
  });
}

const vaultWith = (entries) => new FakeVault(entries);

test("the handshake names the server and declares tools", async () => {
  const reply = await handle({ jsonrpc: "2.0", id: 1, method: "initialize" }, vaultWith({}));
  assert.equal(reply.result.serverInfo.name, "murmur");
  assert.ok(reply.result.capabilities.tools);
});

test("a notification gets no reply", async () => {
  assert.equal(await handle({ jsonrpc: "2.0", method: "notifications/initialized" }, vaultWith({})), null);
});

test("an unknown method is an error", async () => {
  const reply = await handle({ jsonrpc: "2.0", id: 1, method: "nope" }, vaultWith({}));
  assert.equal(reply.error.code, -32601);
});

test("an unknown tool is an error", async () => {
  const reply = await handle(
    { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "nope" } }, vaultWith({}));
  assert.equal(reply.error.code, -32602);
});

test("every tool declares its required arguments", () => {
  for (const tool of TOOLS) {
    for (const name of tool.inputSchema.required) {
      assert.ok(tool.inputSchema.properties[name], `${tool.name} requires an undeclared ${name}`);
    }
  }
});

test("the tools are the same ones the Mac offers", () => {
  // An agent written against one has to work against the other.
  assert.deepEqual(TOOLS.map((t) => t.name).sort(), [
    "append_to_note", "create_note", "delete_note", "list_folders",
    "list_notes", "read_note", "search_notes", "update_note",
  ]);
});

test("searching reads the body, not just the title", async () => {
  const vault = vaultWith({ "notes/a.md": note("Kickoff", { thoughts: "the warranty covers it" }) });
  assert.ok((await callTool(vault, "search_notes", { query: "warranty" })).includes("Kickoff"));
});

test("a search result carries the path that reads it back", async () => {
  const vault = vaultWith({ "notes/a.md": note("Kickoff", { thoughts: "words here" }) });
  const listing = await callTool(vault, "search_notes", { query: "Kickoff" });
  const path = listing.split("\n").map((l) => l.trim()).find((l) => l.endsWith(".md"));
  assert.ok((await callTool(vault, "read_note", { path })).includes("words here"));
});

test("folders come from the paths", async () => {
  const vault = vaultWith({
    "notes/Clients/a.md": note("A", { folder: "Clients" }),
    "notes/Admin/b.md": note("B", { folder: "Admin" }),
  });
  assert.equal(await callTool(vault, "list_folders", {}), "Admin\nClients");
});

test("creating a note never lands on one that is already there", async () => {
  const vault = vaultWith({});
  await callTool(vault, "create_note", { title: "Standup", body: "first" });
  const firstPath = Object.keys(vault.files)[0];
  await callTool(vault, "create_note", { title: "Standup", body: "second" });
  assert.equal(Object.keys(vault.files).length, 2);
  assert.ok(vault.files[firstPath].includes("first"));
});

test("updating changes only what was given", async () => {
  // The canonical filename, because the path is derived from the title and the date: a
  // note whose name does not match is treated as a move, which is what the app does too.
  const path = "notes/2026-09-28-1453-kickoff.md";
  const vault = vaultWith({ [path]: note("Kickoff", { thoughts: "original", tags: ["acme"] }) });
  await callTool(vault, "update_note", { path, body: "replaced" });
  const after = parse(vault.files[path], path);
  assert.equal(after.thoughts, "replaced");
  assert.equal(after.title, "Kickoff");
  assert.deepEqual(after.tags, ["acme"]);
});

test("retitling leaves one note, not two", async () => {
  const vault = vaultWith({ "notes/2026-09-28-1453-kickoff.md": note("Kickoff") });
  await callTool(vault, "update_note", { path: "notes/2026-09-28-1453-kickoff.md", title: "Renamed" });
  const paths = await vault.notePaths();
  assert.equal(paths.length, 1);
  assert.ok(paths[0].includes("renamed"));
});

test("appending keeps what was already written", async () => {
  const path = "notes/2026-09-28-1453-kickoff.md";
  const vault = vaultWith({ [path]: note("Kickoff", { thoughts: "first" }) });
  await callTool(vault, "append_to_note", { path, text: "second" });
  const after = parse(vault.files[path], path);
  assert.ok(after.thoughts.includes("first"));
  assert.ok(after.thoughts.includes("second"));
});

test("an unknown section is refused rather than guessed", async () => {
  const vault = vaultWith({ "notes/a.md": note("Kickoff") });
  await assert.rejects(() =>
    callTool(vault, "append_to_note", { path: "notes/a.md", text: "x", section: "conclusions" }));
});

test("every tool that changes something refuses a path holding nothing", async () => {
  const vault = vaultWith({});
  for (const name of ["update_note", "append_to_note", "delete_note"]) {
    await assert.rejects(
      () => callTool(vault, name, { path: "notes/nowhere.md", text: "x", body: "x" }),
      undefined, `${name} accepted a path that holds nothing`);
  }
});

test("a failing tool is reported as a result an agent can read", async () => {
  const reply = await handle({
    jsonrpc: "2.0", id: 1, method: "tools/call",
    params: { name: "read_note", arguments: { path: "notes/nowhere.md" } },
  }, vaultWith({}));
  assert.equal(reply.result.isError, true);
  assert.ok(reply.result.content[0].text.includes("nowhere"));
});

test("the commit message says which tool made the change", async () => {
  const vault = vaultWith({});
  await callTool(vault, "create_note", { title: "From an agent", body: "x" });
  assert.ok(vault.messages[0].startsWith("create_note:"));
});

test("the trash is out of sight, the same as in the app", async () => {
  const vault = vaultWith({
    "notes/a.md": note("Visible"),
    "notes/.trash/b.md": note("Deleted"),
  });
  const listing = await callTool(vault, "list_notes", {});
  assert.ok(listing.includes("Visible"));
  assert.ok(!listing.includes("Deleted"));
});

test("a note written elsewhere with a name of its own is moved to the canonical one", async () => {
  // The filename carries the title and the date, so a file named by hand does not keep
  // that name through an edit. The same is true in the app; stated here so the behaviour
  // is a decision rather than a surprise.
  const vault = vaultWith({ "notes/hand-named.md": note("Kickoff") });
  const answer = await callTool(vault, "update_note", { path: "notes/hand-named.md", body: "x" });
  assert.ok(!("notes/hand-named.md" in vault.files));
  assert.ok(answer.includes("kickoff"));
});

test("a move writes the new note before removing the old one", async () => {
  // A failure between the two leaves a copy rather than nothing.
  const vault = vaultWith({ "notes/hand-named.md": note("Kickoff") });
  const order = [];
  const write = vault.write.bind(vault);
  const remove = vault.remove.bind(vault);
  vault.write = async (...a) => { order.push("write"); return write(...a); };
  vault.remove = async (...a) => { order.push("remove"); return remove(...a); };
  await callTool(vault, "update_note", { path: "notes/hand-named.md", title: "Renamed" });
  assert.deepEqual(order, ["write", "remove"]);
});

test("the time shown is the one the note was taken at, not the server's", async () => {
  // A serverless function runs in UTC. Formatting the instant there showed a note taken
  // at 12:59 as 17:59, which only surfaces when somebody asks what they did after lunch.
  const vault = vaultWith({ "notes/2026-09-29-1259-dan.md": note("Dan") });
  const listing = await callTool(vault, "list_notes", {});
  assert.ok(listing.includes("2026-09-29 12:59"), listing);
});

test("a note whose name carries no stamp says which timezone it is using", async () => {
  const vault = vaultWith({ "notes/hand-named.md": note("Hand named") });
  const listing = await callTool(vault, "list_notes", {});
  assert.ok(listing.includes("UTC"), listing);
});
