# Feature inventory: Aside + Wispr Flow
Researched 15 September 2026. Sources: heyaside.com (llms.txt, /facts, /dictation, /, /benchmarks), wisprflow.ai (/, /features).
All claims below are read off the vendors' own pages, not independently tested.

---

## 1. ASIDE (heyaside.com)

Native macOS app. One developer (Dominik Martin, Renderei Martin GmbH). Closed source: the
GitHub repo `dominikmartn/aside` contains only a download and auto-update feed.
macOS 26+. $8/mo or $79 once. Two products in one app: meeting copilot + dictation.

### 1.1 Dictation (the part we care most about)
| Feature | Detail |
|---|---|
| Push-to-talk | Hold `fn` anywhere, speak, release. Text typed at cursor in the frontmost app. |
| Alternate keys | right Cmd, right Option, F13, F5 |
| Latch mode | Double-tap the key to lock the mic open for a long take |
| Cancel | Esc while holding throws the take away |
| Insertion method | Paste-style insertion, so it works in any app with a text cursor. No per-app plugin. |
| Visual affordance | A "pill" at bottom-centre of screen, with distinct states (idle / listening / thinking / typing) |
| Languages | ~99, auto-detected from what you say, restricted to the languages your Mac is set to |
| Model | One local speech model (~1.5 GB), downloaded once, then fully offline |
| Cleanup | Filler words removed, spoken punctuation converted to real punctuation |
| Password fields | Never typed into. Nothing placed on clipboard. |
| App blocklist | Settings holds a list of apps dictation stays out of |
| Permissions | Microphone + Accessibility |
| Privacy claim | Dictation never leaves the Mac at all |

### 1.2 Meeting recording
- Captures **system audio + microphone** via screen-recording permission. No bot, no participant-list entry, no link to paste.
- Works in Zoom, Meet, Teams, Webex, Whereby, Slack huddles, and in-person.
- Auto-detects call end and stops itself.
- Reads the Mac calendar (read-only) to show next meeting, countdown, Join and Record buttons.
- Live transcript is one run of text; **speaker diarization runs after the meeting**, on-device, with names pulled from the calendar invite where possible.
- Three tabs while recording: **Transcript**, **Notes** (timestamped personal notes + pasted screenshots), **Chat** (grounded in what has been said so far).

### 1.3 UI surfaces
- **Notch HUD.** Meeting controls live in the MacBook notch. On a Mac with no notch they float at the top of the screen. Auto-detected, not a setting.
- **Menu bar icon** alongside.
- **Dictation pill**, bottom-centre, separate from the notch HUD.
- **Library window**: sidebar of tags/workspaces (Acme, Internal, Nova), meetings grouped by Today / Yesterday / This month, each row showing title, date, one-line summary, tag.
- **Next up** panel with calendar items and Join buttons.
- **Style/template picker**: Minutes, Brief, Client call, Interview, plus "Add…" for custom.
- **Notes / Transcript** toggle with an audio scrubber; clicking a transcript line plays that moment.
- When nothing is scheduled, nothing is shown. Zero-state is empty, not promotional.

### 1.4 Markdown file storage (the storage model we are copying)
- Every note is a **Markdown file in a folder the user chooses**, written on hang-up.
- Note contains: summary, key points, decisions, action items with owners, open questions, the user's own notes, timestamped transcript.
- Explicitly Git-friendly and Obsidian-compatible.
- Audio stored locally alongside, for the click-a-line-to-play feature.
- "Nothing to export and nothing expires, because the file is the artefact rather than a copy of one."
- Their own guide ships six Obsidian templates (1:1, standup, client call, interview, decision, retro) sharing one frontmatter schema.

### 1.5 MCP server (the agent feature we are copying)
- Ships an MCP server. Works with Claude Code, Codex, Cursor, any MCP client.
- Tools: list meetings, search meetings, fetch a full transcript, **read a meeting live while it runs**.
- Live access is **off by default**; a chip appears in the recording header while an agent is reading.

### 1.6 Library and search
- Search across every past meeting.
- Ask one question across all meetings at once.
- Tag meetings.
- Click any transcript line to play that moment of audio.

### 1.7 AI layer
- Default: transcript text goes to **Claude Haiku** via their hosted "Aside AI" relay. Audio never goes.
- Alternatives: your own API key (Anthropic, OpenAI, Kimi, GLM) or **fully local via Ollama**.
- They state plainly that local output was worse in testing: it misassigned owners and altered a decision.

### 1.8 Their own published benchmarks
Six real meetings, hand-corrected reference, measured Aug 2026 on M4 Pro.
| Engine | Word error rate |
|---|---|
| AssemblyAI universal | 7.1% |
| Deepgram nova-3 | 7.4% |
| **Aside, on device** | **9.9%** |
| OpenAI whisper-1 | 11.4% |

One hour of audio to transcript: Aside on-device 2 min, cloud round trip 6 min.

### 1.9 What Aside explicitly does NOT do
Bot-joins-call, announce recording to the room, write to calendar, Windows/iPhone/Watch,
permanent free tier, and **it is not fully local end to end** (note-writing sends transcript text out unless you use Ollama).

---

## 2. WISPR FLOW (wisprflow.ai)

Cloud-first dictation. Mac, Windows, iPhone, Android. $15/mo Pro ($12 annual). Raised $81M.
Dictation is the core product; a Notetaker shipped 5 Aug 2026.

### 2.1 Speak
- Works in any app or website with a text field. Named: Notion, Gmail, Google Docs, WhatsApp, Cursor.
- **Context-aware name spelling**: uses surrounding on-screen context to spell uncommon names correctly.
- 100+ languages.
- **Whisper-mode**: works when you are literally whispering, for shared/quiet spaces.
- Claimed 220 wpm vs 45 wpm typing (4x).

### 2.2 Refine (live editing)
- **Backtrack**: understands mid-sentence corrections. "Let's meet at 2, actually 3" produces "3".
- **Filler removal**: um, uh, repetitions.
- **Numbered lists**: speaking "1. apples 2. bananas" produces a formatted list.
- **Auto punctuation** from pauses and tone, plus explicit spoken marks.

### 2.3 Personalize
- **Dictionary**: learns your words. Correcting a spelling auto-adds it. Manual entry for industry terms.
- **Snippets**: voice shortcuts. Speak a cue, get a full formatted block (scheduling links, intros, FAQs).
- **Styles**: per-app tone shaping. Formal in docs, casual in messages. English + desktop only.

### 2.4 Build (developer features)
- **File tagging**: in Cursor/Windsurf, recognizes spoken filenames and tags the right file in the workspace.
- **Syntax awareness**: preserves code as code. CLI commands, exact spacing, camelCase, snake_case, acronyms.
- **Dev jargon**: recognizes Supabase, Cloudflare, Vercel etc. out of the box.

### 2.5 Collaborate (team, not relevant to a local build)
Shared dictionary, shared snippets, usage dashboards.

### 2.6 Privacy posture
Cloud transcription. Meeting audio "encrypted and stored only temporarily on your device and,
in some cases, in secure cloud storage." Where speech becomes text is not stated on their pages.

---

## 3. WHAT THIS MACHINE CAN DO (measured 15 Sep 2026)

| Check | Result |
|---|---|
| macOS | 27.0 (build 26A428) |
| Chip | Apple M4, 32 GB RAM |
| Xcode | 27.0, Swift 6.4 |
| `Speech.framework` → `SpeechAnalyzer`, `SpeechTranscriber`, `DictationTranscriber`, `SpeechDetector`, `AssetInventory` | **Present in SDK** |
| `FoundationModels.framework` (on-device ~3B LLM) | **Present in SDK** |
| `ScreenCaptureKit.framework` (system audio capture) | **Present in SDK** |
| Ollama | Installed, `llama3.2:3b` available |

Symbols were verified by grepping the MacOSX27.0 SDK `.swiftinterface` files. Runtime behaviour,
model asset availability and actual accuracy have NOT been tested yet.

**Consequence:** the OS ships both the speech model and a text model. A local clone needs no
1.5 GB bundled model, no API key, and no Ollama dependency, and can make the one claim Aside
cannot: nothing ever leaves the Mac.
