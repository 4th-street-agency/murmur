import assert from "node:assert/strict";
import { test } from "node:test";
import { filter, folderOf, parse, pathFor, serialise, slug, stamp } from "../lib/note.js";

const sample = `---
type: note
title: Kickoff call
date: 2026-09-28T14:53:00Z
tags: acme, onsite
---

# Kickoff call

## Summary

What was decided.

## My thoughts

The body of it.

## Transcript

What was said.
`;

test("a note is read back whole", () => {
  const note = parse(sample, "notes/Clients/2026-09-28-1453-kickoff-call.md");
  assert.equal(note.title, "Kickoff call");
  assert.deepEqual(note.tags, ["acme", "onsite"]);
  assert.equal(note.folder, "Clients");
  assert.equal(note.summary, "What was decided.");
  assert.equal(note.thoughts, "The body of it.");
  assert.equal(note.transcript, "What was said.");
});

test("writing what was read gives the same bytes", () => {
  assert.equal(serialise(parse(sample, "notes/x.md")), sample);
});

test("a heading the writer typed does not end a section", () => {
  // Treating any level two heading as a boundary truncates every note started from a
  // template, because a template body is full of them.
  const withHeadings = sample.replace("The body of it.", "## Who they are\n\nsomeone");
  const note = parse(withHeadings, "notes/x.md");
  assert.ok(note.thoughts.includes("## Who they are"));
  assert.ok(note.thoughts.includes("someone"));
  assert.equal(note.transcript, "What was said.");
});

test("a note loose in the vault has no folder", () => {
  assert.equal(folderOf("notes/2026-09-28-1453-x.md"), null);
  assert.equal(folderOf("notes/Clients/2026-09-28-1453-x.md"), "Clients");
});

test("something that is not a note is refused", () => {
  assert.equal(parse("just some markdown", "notes/x.md"), null);
});

test("the filename is the stamp and the slug", () => {
  const note = {
    title: "Kickoff: with Acme!", startedAt: new Date(2026, 8, 28, 14, 53),
    tags: [], folder: "Clients", summary: "", thoughts: "", transcript: "",
  };
  assert.equal(pathFor(note), "notes/Clients/2026-09-28-1453-kickoff-with-acme.md");
});

test("a title of nothing but punctuation still has a filename", () => {
  assert.equal(slug("!!!"), "note");
});

test("a very long title is cut, not rejected", () => {
  assert.equal(slug("a".repeat(200)).length, 60);
});

test("the stamp is local time, not UTC", () => {
  // The Mac writes local time, and a filename that disagreed would make the same note
  // land in two places depending on which side wrote it.
  assert.equal(stamp(new Date(2026, 0, 2, 3, 4)), "2026-01-02-0304");
});

test("empty sections are left out entirely", () => {
  const note = {
    title: "Bare", startedAt: new Date(Date.UTC(2026, 8, 28, 14, 53)),
    tags: [], folder: null, summary: "", thoughts: "only this", transcript: "",
  };
  const out = serialise(note);
  assert.ok(out.includes("## My thoughts"));
  assert.ok(!out.includes("## Summary"));
  assert.ok(!out.includes("## Transcript"));
});

test("search looks at the body and the transcript, not just the title", () => {
  const notes = [parse(sample, "notes/x.md")];
  assert.equal(filter(notes, "decided").length, 1);
  assert.equal(filter(notes, "said").length, 1);
  assert.equal(filter(notes, "nowhere").length, 0);
});

test("a hash searches tags only, by prefix", () => {
  const notes = [parse(sample, "notes/x.md")];
  assert.equal(filter(notes, "#acme").length, 1);
  assert.equal(filter(notes, "#ons").length, 1);
  assert.equal(filter(notes, "#nope").length, 0);
});

test("terms narrow rather than widen", () => {
  const notes = [parse(sample, "notes/x.md")];
  assert.equal(filter(notes, "decided said").length, 1);
  assert.equal(filter(notes, "decided nowhere").length, 0);
});

test("tags with a hash in the file are read without it", () => {
  const note = parse(sample.replace("tags: acme, onsite", "tags: #acme, #onsite"), "notes/x.md");
  assert.deepEqual(note.tags, ["acme", "onsite"]);
});

test("the stamp follows the timezone it is given, not the server's", () => {
  // A serverless function stamps in UTC. A note written at four in the afternoon would be
  // filed under nine at night, sorting alongside notes the Mac stamped correctly.
  const instant = new Date("2026-09-29T21:40:00Z");
  assert.equal(stamp(instant, "America/Chicago"), "2026-09-29-1640");
  assert.equal(stamp(instant, "UTC"), "2026-09-29-2140");
});

test("midnight is zero, not twenty-four", () => {
  assert.equal(stamp(new Date("2026-09-30T05:00:00Z"), "America/Chicago"), "2026-09-30-0000");
});
