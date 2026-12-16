<div align="center">

# MedDeck

**Spaced repetition for medical students. The best parts of Anki, without the setup.**

A native Mac app that opens your existing Anki decks (AnKing included), schedules them with FSRS,
and builds the add-ons and study habits med students rely on straight into the app.

[**Download for macOS**](https://github.com/jenskk2000/MedDeck/releases/latest) · macOS 14 Sonoma or later · Apple silicon and Intel

<img src="docs/screenshots/today.jpg" width="760" alt="MedDeck's Today screen with due reviews, workload budget and review heatmap">

</div>

## Why MedDeck

Anki is brilliant, but med students end up spending hours on settings, add-ons and backlog rescue.
MedDeck keeps what works (FSRS scheduling, cloze cards, image occlusion, shared decks) and makes
the proven med-school habits the default instead of something you have to configure.

| You want to… | In MedDeck |
|---|---|
| Use AnKing or your class decks | Import any `.apkg`. Notes, templates, images, tags and progress come along. |
| Only study what you've been taught | Premade decks arrive **suspended**. Unlock cards by tag, deck, or straight from a lecture. |
| Not drown in reviews | A **workload budget** caps new cards so reviews fit the minutes you have. |
| Recover after a week off | **Backlog mode** pauses new cards and shows a dated recovery plan. |
| Fix cards you keep failing | The **leech inbox** collects them so you rewrite, split or park them. |
| Learn from lectures | Read lecture PDFs, highlight, take notes per slide, and make cards in one click. |
| See your consistency | A built-in **review heatmap**, streak, true retention and mastery per tag. |
| Let your AI help | A built-in **MCP server** so Claude and other agents can search, add and edit cards. |

## Features

### Study
- **FSRS-6 scheduling**, the algorithm modern Anki uses, implemented natively in Swift.
- **Two-button grading** (Again / Good) by default, which is what FSRS works best with. Hard and Easy can be turned on in Settings, and MedDeck nudges you if Hard is being used as a fail button.
- **One Today screen.** Everything due across all decks, reviews first, then new cards.
- **Minimum day.** Only today's reviews, no new cards, and it still counts for your streak.
- **Bury siblings.** Cloze siblings never cue each other on the same day.
- **Edit during review** (`E`), suspend (`@`), undo (`⌘Z`).
- **Speed focus mode.** Optionally reveal the answer automatically after 10 to 30 seconds.

<img src="docs/screenshots/study.jpg" width="640" alt="A cloze card being reviewed with Again and Good buttons">

### Med-school habits, built in
- **Lecture sync.** Link a lecture to a tag such as `#AK_Step1_v12::#B&B::Cardio` and unlock exactly those cards when you've had the lecture.
- **Workload budget.** Set the minutes per day you can study (default 60). New cards are capped so reviews fit, and the Today screen tells you why.
- **Backlog mode.** Turns on when overdue reviews pass two normal days of work. New cards pause, and overdue cards you're most likely to still remember come first, so each minute clears the most.
- **Leech inbox.** Cards forgotten 8+ times go to an inbox instead of being silently suspended: rewrite, keep or suspend.
- **Card quality hints.** While you write a card, MedDeck warns about long answers, list clozes, missing context and duplicates (the minimum information principle).
- **Snapshots** before every import or bulk unlock, kept for 30 days.

### Lecture PDFs
- Open a lecture PDF, **highlight** text, and keep **notes for each slide**.
- **Make a card from a selection**: cloze, question/answer, or **image occlusion of the whole slide**.
- Every card made from a slide links back to it, so on the answer side you can jump to the source.

### Image occlusion
- Drag boxes over any image or slide; each box becomes its own card ("hide all, guess one").
- Label boxes so the answer side names the structure.

### Stats
- **Review heatmap** for the last year, streak, **true retention** (today, 7 days, 30 days, year) against your target, and **mastery by tag** (estimated recall right now).

<img src="docs/screenshots/stats.jpg" width="640" alt="Stats screen with review heatmap, true retention table and mastery by tag">

<sub>Screenshots use a demo library with sample cards.</sub>

## Install

1. Download `MedDeck-x.y.z-macOS.zip` from [Releases](https://github.com/jenskk2000/MedDeck/releases/latest) and unzip it.
2. Drag **MedDeck.app** to Applications.
3. The app isn't notarized yet, so the first time, right-click it and choose **Open**. Or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/MedDeck.app
   ```

Decks saved by recent Anki versions are compressed with zstd. If an import asks for it, install it once with `brew install zstd`.

## Getting started

1. **Import your decks**: `⌘I`, choose an `.apkg`, and say whether it's a premade deck (imported suspended) or your own cards (ready to study). Your Anki collection is never touched; MedDeck keeps its own library in `~/Library/Application Support/MedDeck`.
2. **Unlock what you've been taught**: pick a tag in the sidebar and press **Unlock**, or link a lecture to a tag.
3. **Study**: press **Study now** on the Today screen. `Space` shows the answer and grades Good, `1` is Again.
4. **Tune two settings** if you like (`⌘,`): your daily minutes and target retention (90% is the recommended start).

### Keyboard shortcuts

| Key | Action |
|---|---|
| `Space` | Show answer / Good |
| `1` `2` `3` `4` | Again / Hard / Good / Easy |
| `E` | Edit note |
| `⌘Z` | Undo last answer |
| `@` | Suspend card |
| `Esc` | Leave the session |
| `⌘N` | Add card |
| `⌘I` | Import Anki deck |
| `⌘O` | Open lecture PDF |
| `⇧⌘O` | New image occlusion |

## For AI agents

MedDeck is built to be easy for AI agents to work with. The same binary is a GUI app, a command-line tool and an MCP server.

### MCP (Claude Desktop, Claude Code, Cursor, …)

```bash
claude mcp add meddeck -- /Applications/MedDeck.app/Contents/MacOS/MedDeck mcp
```

Or in a JSON config:

```json
{
  "mcpServers": {
    "meddeck": {
      "command": "/Applications/MedDeck.app/Contents/MacOS/MedDeck",
      "args": ["mcp"]
    }
  }
}
```

### Tools

| Tool | What it does |
|---|---|
| `study_overview` | Due counts, new cards allowed, workload, backlog, streak, true retention |
| `list_decks` | Decks with due/new counts |
| `list_tags` | Tags, optionally by prefix |
| `search_notes` | Search text; `tag:Name` and `deck:Name` filters |
| `get_note` | One note's fields and tags |
| `add_note` | Add a basic or cloze card with tags, deck and source |
| `update_note` | Edit fields or tags |
| `unlock_cards` | Unsuspend cards for a tag or deck (dry run by default) |
| `leeches` | Cards in the leech inbox |
| `import_apkg` | Import an `.apkg` from a path |

### Command line

```bash
MEDDECK=/Applications/MedDeck.app/Contents/MacOS/MedDeck
$MEDDECK tools                                    # list tools
$MEDDECK tool study_overview                      # JSON out
$MEDDECK tool add_note '{"type":"cloze","text":"{{c1::Adrenaline}} 0.5 mg IM is first-line for anaphylaxis","tags":["Emergency"]}'
$MEDDECK import ~/Downloads/AnKing.apkg --premade
```

Everything is stored in a plain SQLite database at `~/Library/Application Support/MedDeck/library.sqlite`, so scripts can read it directly too.

## Build from source

Requires Xcode 16 or later (Swift 5.10+).

```bash
git clone https://github.com/jenskk2000/MedDeck.git
cd MedDeck
swift test                 # core tests
swift run MedDeck          # run the app
./scripts/build-app.sh     # build dist/MedDeck.app and a zip
```

The code is split into `MedDeckCore` (scheduling, import, storage, rendering, agent API; no UI) and `MedDeck` (the SwiftUI app).

## Roadmap

- Exam-date mode: raise retention for an exam's tags and cap intervals before the exam
- Safe re-import of updated premade decks that keeps your notes, tags and history
- Q-bank link: paste missed UWorld/AMBOSS question IDs to unlock matching cards
- FSRS parameter optimization from your own review history, per preset
- Sync between devices and an iPhone app

Ideas and bug reports are welcome in [Issues](https://github.com/jenskk2000/MedDeck/issues).

## Credits

- Scheduling follows the open [FSRS algorithm](https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm) by the Open Spaced Repetition project.
- Compatible with decks made in [Anki](https://apps.ankiweb.net). MedDeck is an independent project, not affiliated with Anki, AnkiWeb or the AnKing.

## License

MIT. See [LICENSE](LICENSE).
