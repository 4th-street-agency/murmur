// The same tools as the Mac's server, over a vault that lives in GitHub.
//
// Kept to the same names, arguments and answers on purpose. An agent written against one
// works against the other, and a difference between them is a bug rather than a feature of
// whichever it was tried on first.

import { Vault } from "./github.js";
import { filter, folderOf, parse, pathFor, serialise, slug, stamp } from "./note.js";

export const PROTOCOL_VERSION = "2024-11-05";

const string = (description) => ({ type: "string", description });

export const TOOLS = [
  { name: "search_notes",
    description: "Search the notes by words in the title, body, transcript or tags. A #tag searches tags. Returns titles, dates and paths.",
    inputSchema: { type: "object", required: ["query"], properties: {
      query: string("What to look for. A #tag matches tags."),
      limit: { type: "integer", description: "At most this many, default 20." } } } },
  { name: "read_note",
    description: "The whole of one note: its thoughts, its transcript and its summary.",
    inputSchema: { type: "object", required: ["path"], properties: {
      path: string("The note's path, as search_notes returns it.") } } },
  { name: "list_notes",
    description: "Recent notes, newest first, optionally from one folder.",
    inputSchema: { type: "object", required: [], properties: {
      folder: string("Only notes in this folder."),
      limit: { type: "integer", description: "At most this many, default 20." } } } },
  { name: "list_folders",
    description: "The folders in the vault.",
    inputSchema: { type: "object", required: [], properties: {} } },
  { name: "create_note",
    description: "Write a new note into the vault. It never lands on a note that is already there.",
    inputSchema: { type: "object", required: ["title", "body"], properties: {
      title: string("The note's title."),
      body: string("Markdown, written into the note's thoughts."),
      folder: string("A folder to file it in. Optional."),
      tags: { type: "array", items: { type: "string" }, description: "Tags, without the hash." } } } },
  { name: "update_note",
    description: "Change an existing note. Only the parts you give are changed. Returns the note's new path, which changes when the title or the folder does.",
    inputSchema: { type: "object", required: ["path"], properties: {
      path: string("The note's path."),
      title: string("A new title."),
      body: string("Replaces the note's thoughts entirely."),
      transcript: string("Replaces the transcript entirely."),
      summary: string("Replaces the summary entirely."),
      folder: string("Move it to this folder. An empty string takes it out of every folder."),
      tags: { type: "array", items: { type: "string" }, description: "Replaces the tags entirely." } } } },
  { name: "append_to_note",
    description: "Add text to the end of a note without rewriting what is there.",
    inputSchema: { type: "object", required: ["path", "text"], properties: {
      path: string("The note's path."),
      text: string("Markdown to add."),
      section: string("thoughts, transcript or summary. Defaults to thoughts.") } } },
  { name: "delete_note",
    description: "Remove a note from the vault. It stays in the repository's history.",
    inputSchema: { type: "object", required: ["path"], properties: {
      path: string("The note's path.") } } },
];

/// When a note was taken, as the person who took it would say it.
///
/// Read from the filename, which Murmur stamps in the local time of the Mac that wrote it.
/// Formatting the instant from the front matter instead gives whatever timezone the server
/// happens to run in, and a serverless function runs in UTC: a note taken at 12:59 was
/// being shown to agents as 17:59, which is the kind of wrong that only shows up when
/// somebody asks what they were doing after lunch.
function day(note) {
  const stamped = /(\d{4})-(\d{2})-(\d{2})-(\d{2})(\d{2})-/.exec(
    (note.path || "").split("/").pop() || "",
  );
  if (stamped) {
    const [, year, month, date, hour, minute] = stamped;
    return `${year}-${month}-${date} ${hour}:${minute}`;
  }
  // No stamp in the name, so the instant is all there is. Said in UTC rather than in
  // whatever the server thinks is local, which is at least a timezone somebody can name.
  return note.startedAt.toISOString().slice(0, 16).replace("T", " ") + " UTC";
}

function listing(notes, empty) {
  if (!notes.length) return empty;
  return notes
    .map((note) => {
      let line = `${note.title || "Untitled note"}  ${day(note)}`;
      if (note.folder) line += `  in ${note.folder}`;
      if (note.tags.length) line += `  ${note.tags.map((t) => `#${t}`).join(" ")}`;
      return `${line}\n  ${note.path}`;
    })
    .join("\n");
}

function whole(note) {
  let out = `# ${note.title || "Untitled note"}\n${day(note)}`;
  if (note.folder) out += `  in ${note.folder}`;
  if (note.tags.length) out += `  ${note.tags.map((t) => `#${t}`).join(" ")}`;
  for (const [heading, body] of [["Thoughts", note.thoughts], ["Transcript", note.transcript],
                                 ["Summary", note.summary]]) {
    if (body) out += `\n\n## ${heading}\n${body}`;
  }
  return out;
}

export async function allNotes(vault) {
  const paths = await vault.notePaths();
  const notes = await Promise.all(
    paths.map(async (path) => {
      try {
        const { text } = await vault.read(path);
        return parse(text, path);
      } catch {
        return null;
      }
    }),
  );
  return notes.filter(Boolean).sort((a, b) => b.startedAt - a.startedAt);
}

async function find(vault, path) {
  if (!path) throw new Error("A path is required. search_notes returns them.");
  const { text, sha } = await vault.read(path).catch(() => {
    throw new Error(`No note at ${path}.`);
  });
  const note = parse(text, path);
  if (!note) throw new Error(`No note at ${path}.`);
  return { note, sha };
}

/// A free path, so a new note never lands on one that is already there.
async function freePath(vault, note) {
  const wanted = pathFor(note);
  if (!(await vault.exists(wanted))) return wanted;
  const base = wanted.replace(/\.md$/, "");
  for (let suffix = 2; suffix < 999; suffix++) {
    const candidate = `${base}-${suffix}.md`;
    if (!(await vault.exists(candidate))) return candidate;
  }
  return wanted;
}

export async function callTool(vault, name, args = {}) {
  switch (name) {
    case "search_notes": {
      const found = filter(await allNotes(vault), args.query || "");
      return listing(found.slice(0, args.limit ?? 20), `Nothing matches ${args.query}.`);
    }
    case "read_note":
      return whole((await find(vault, args.path)).note);
    case "list_notes": {
      let notes = await allNotes(vault);
      if (args.folder) notes = notes.filter((n) => n.folder === args.folder);
      return listing(notes.slice(0, args.limit ?? 20), "The vault has no notes yet.");
    }
    case "list_folders": {
      const folders = [...new Set((await vault.notePaths()).map(folderOf).filter(Boolean))].sort();
      return folders.length ? folders.join("\n") : "The vault has no folders.";
    }
    case "create_note": {
      if (!args.title) throw new Error("A title is required.");
      const note = {
        title: args.title, startedAt: new Date(), tags: args.tags || [], style: null,
        summary: "", thoughts: args.body || "", transcript: "", folder: args.folder || null,
      };
      const path = await freePath(vault, note);
      await vault.write(path, serialise(note), `create_note: ${args.title}`);
      return `Written to ${path}`;
    }
    case "update_note": {
      const { note, sha } = await find(vault, args.path);
      if (args.title !== undefined) note.title = args.title;
      if (args.body !== undefined) note.thoughts = args.body;
      if (args.transcript !== undefined) note.transcript = args.transcript;
      if (args.summary !== undefined) note.summary = args.summary;
      if (args.folder !== undefined) note.folder = args.folder || null;
      if (args.tags !== undefined) note.tags = args.tags;

      const wanted = pathFor(note);
      const message = `update_note: ${note.title}`;
      if (wanted === args.path) {
        await vault.write(args.path, serialise(note), message, sha);
        return `Written to ${args.path}`;
      }
      // A retitle or a move is a different filename. Written first, then the old one
      // removed, so a failure between the two leaves a copy rather than nothing.
      const free = await freePath(vault, note);
      await vault.write(free, serialise(note), message);
      await vault.remove(args.path, `${message} (moved from ${args.path})`, sha);
      return `Written to ${free}`;
    }
    case "append_to_note": {
      const { note, sha } = await find(vault, args.path);
      if (!args.text) throw new Error("Some text is required.");
      const section = (args.section || "thoughts").toLowerCase();
      const added = (existing) => (existing ? `${existing}\n\n${args.text}` : args.text);
      if (section === "thoughts") note.thoughts = added(note.thoughts);
      else if (section === "transcript") note.transcript = added(note.transcript);
      else if (section === "summary") note.summary = added(note.summary);
      else throw new Error(`No section called ${section}. Use thoughts, transcript or summary.`);
      await vault.write(args.path, serialise(note), `append_to_note: ${note.title}`, sha);
      return `Added to the ${section} of ${args.path}`;
    }
    case "delete_note": {
      const { note, sha } = await find(vault, args.path);
      await vault.remove(args.path, `delete_note: ${note.title}`, sha);
      return `Removed ${args.path}. It is still in the repository's history.`;
    }
    default:
      throw new Error(`No tool called ${name}.`);
  }
}

/// One JSON-RPC message in, one out. Null means the message needs no reply.
export async function handle(message, vault) {
  const { id, method, params } = message;
  if (id === undefined || id === null) return null;

  if (method === "initialize") {
    return { jsonrpc: "2.0", id, result: {
      protocolVersion: PROTOCOL_VERSION,
      capabilities: { tools: {} },
      serverInfo: { name: "murmur", version: "0.1.0" },
    } };
  }
  if (method === "tools/list") {
    return { jsonrpc: "2.0", id, result: { tools: TOOLS } };
  }
  if (method === "tools/call") {
    const name = params?.name;
    if (!TOOLS.some((tool) => tool.name === name)) {
      return { jsonrpc: "2.0", id, error: { code: -32602, message: `No tool called ${name}.` } };
    }
    try {
      const text = await callTool(vault, name, params?.arguments || {});
      return { jsonrpc: "2.0", id, result: { content: [{ type: "text", text }] } };
    } catch (error) {
      // A tool result rather than a protocol error, so an agent can read what went wrong
      // and try something else.
      return { jsonrpc: "2.0", id, result: {
        isError: true, content: [{ type: "text", text: String(error.message || error) }],
      } };
    }
  }
  return { jsonrpc: "2.0", id, error: { code: -32601, message: `No method called ${method}.` } };
}

export { Vault };
