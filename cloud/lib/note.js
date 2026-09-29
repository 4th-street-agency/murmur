// The note file format, exactly as Murmur writes it.
//
// This is a second implementation of something Swift already does, which is a cost worth
// naming: the two have to agree byte for byte or a note written here fails to parse on the
// Mac and loses its sections. The tests check real files from the vault rather than files
// this code wrote, which is the only way that agreement is ever actually observed.

export const SECTIONS = ["Summary", "My thoughts", "Transcript"];

/** A filename-safe version of the title. Mirrors NoteWriter.slug. */
export function slug(title) {
  const allowed = [...title.toLowerCase()]
    .map((c) => (/\p{L}|\p{N}/u.test(c) ? c : "-"))
    .join("");
  const collapsed = allowed.split("-").filter(Boolean).join("-");
  return (collapsed || "note").slice(0, 60);
}

/**
 * "yyyy-MM-dd-HHmm", in the writer's own timezone.
 *
 * `MURMUR_TZ` names it. Without that a serverless function stamps in UTC, and a note an
 * agent writes at four in the afternoon is filed under nine at night, next to notes the
 * Mac stamped correctly. The two would sort together and read as six hours apart.
 */
export function stamp(date, timeZone = process.env.MURMUR_TZ) {
  const pad = (n) => String(n).padStart(2, "0");
  if (!timeZone) {
    return (
      `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}` +
      `-${pad(date.getHours())}${pad(date.getMinutes())}`
    );
  }
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat("en-CA", {
      timeZone, year: "numeric", month: "2-digit", day: "2-digit",
      hour: "2-digit", minute: "2-digit", hour12: false,
    })
      .formatToParts(date)
      .map((part) => [part.type, part.value]),
  );
  // en-CA gives midnight as 24, which is the next day's zero.
  const hour = parts.hour === "24" ? "00" : parts.hour;
  return `${parts.year}-${parts.month}-${parts.day}-${hour}${parts.minute}`;
}

/** Where a note lives, relative to the vault root. */
export function pathFor(note) {
  const folder = note.folder ? `${note.folder}/` : "";
  return `notes/${folder}${stamp(note.startedAt)}-${slug(note.title || "Untitled note")}.md`;
}

export function parse(markdown, path) {
  if (!markdown.startsWith("---")) return null;
  const lines = markdown.split("\n");
  const note = {
    title: "",
    startedAt: new Date(),
    tags: [],
    style: null,
    summary: "",
    thoughts: "",
    transcript: "",
    folder: folderOf(path),
    path,
  };
  let index = 1;
  for (; index < lines.length && lines[index] !== "---"; index++) {
    const line = lines[index];
    if (line.startsWith("title: ")) note.title = line.slice(7);
    else if (line.startsWith("date: ")) {
      const when = new Date(line.slice(6));
      if (!Number.isNaN(when.getTime())) note.startedAt = when;
    } else if (line.startsWith("tags: ")) note.tags = parseTags(line.slice(6));
    else if (line.startsWith("style: ")) note.style = line.slice(7);
  }

  // Only the note's own three headings start a section. Treating any level two heading as
  // a boundary silently truncates every note started from a template, because a template
  // body is full of them.
  const body = {};
  let section = "";
  for (const line of lines.slice(index + 1)) {
    if (line.startsWith("## ") && SECTIONS.includes(line.slice(3))) {
      section = line.slice(3);
      continue;
    }
    if (section) (body[section] ||= []).push(line);
  }
  const text = (key) => (body[key] || []).join("\n").trim();
  note.summary = text("Summary");
  note.thoughts = text("My thoughts");
  note.transcript = text("Transcript");
  return note;
}

export function parseTags(raw) {
  return raw
    .split(",")
    .map((t) => t.trim())
    .map((t) => (t.startsWith("#") ? t.slice(1) : t))
    .filter(Boolean);
}

/** The folder a note is in, from its path. Nil for a note sitting loose in the vault. */
export function folderOf(path) {
  const parts = (path || "").split("/");
  // notes/<folder>/<file>.md, or notes/<file>.md
  return parts.length === 3 && parts[0] === "notes" ? parts[1] : null;
}

export function serialise(note) {
  const title = note.title?.trim() || "Untitled note";
  let front = `---\ntype: note\ntitle: ${title}\ndate: ${note.startedAt.toISOString().replace(/\.\d{3}Z$/, "Z")}`;
  if (note.tags?.length) front += `\ntags: ${note.tags.join(", ")}`;
  if (note.style) front += `\nstyle: ${note.style}`;
  let out = `${front}\n---\n\n# ${title}\n`;
  if (note.summary?.trim()) out += `\n## Summary\n\n${note.summary}\n`;
  if (note.thoughts?.trim()) out += `\n## My thoughts\n\n${note.thoughts}\n`;
  if (note.transcript?.trim()) out += `\n## Transcript\n\n${note.transcript}\n`;
  return out;
}

/** Everything a search looks at, lowercased. Mirrors Note.searchText. */
export function searchText(note) {
  return [note.title, note.thoughts, note.transcript, note.summary, ...note.tags]
    .join("\n")
    .toLowerCase();
}

/** Notes matching every term. A term beginning with # matches tags only. */
export function filter(notes, query) {
  const terms = query.toLowerCase().split(" ").filter(Boolean);
  if (!terms.length) return notes;
  return notes.filter((note) =>
    terms.every((term) => {
      if (term.startsWith("#")) {
        const wanted = term.slice(1);
        if (!wanted) return true;
        return note.tags.some((tag) => tag.toLowerCase().startsWith(wanted));
      }
      return searchText(note).includes(term);
    }),
  );
}
