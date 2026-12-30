<img src="Resources/icon.png" width="128" alt="MacNotepad icon">

# MacNotepad

**A very light Notepad++ alternative for macOS.** The whole app is under 1 MB.
It is native Swift and AppKit: no Electron, no web view, no third-party
libraries, no network access.

It keeps the everyday things people miss from Notepad++, above all tabs that
are still there, unsaved text included, after you quit or the app crashes.

MacNotepad is an independent project. It is not affiliated with Notepad++ and
shares no code with it.

![MacNotepad showing three tabs, with a CSV file open in table view](docs/screenshot.jpg)

## What you get

- **Tabs** you can rename and drag to reorder
- **No lost notes:** unsaved text is backed up as you type and comes back after
  quitting, a force-quit or a crash. No "save before quitting?" prompts
- **CSV and TSV detection**, with a one-click table view
- **Bash and Python colours**, picked up from the file name or `#!` line
- **Select some text** to see every other copy of it highlighted
- **Find and replace**, go to line, undo and redo
- Line numbers, word wrap, zoom, light and dark mode
- Keeps each file's encoding (UTF-8, UTF-16, Windows-1252) and line endings
- A `macnotepad` terminal command

## Install

There is no download yet: you build it on your Mac, which takes about a minute.
You need macOS 13 or later.

1. Install Apple's Command Line Tools, if you do not have them (full Xcode is not
   needed):

   ```sh
   xcode-select --install
   ```

2. Get the code and install:

   ```sh
   git clone https://github.com/rsvlabs/macnotepad.git
   cd macnotepad
   ./scripts/build.sh --install
   ```

This puts **MacNotepad** in `/Applications` and adds the `macnotepad` command.
To build without installing, run `./scripts/build.sh`; the app is created in
`build/`.

## Use

Open it from Spotlight or Applications, drop files onto its window, use
**Open With** in Finder, or work from a terminal:

```sh
macnotepad                      # open the app
macnotepad notes.txt data.csv   # open files; a missing file is created empty
```

For a CSV or TSV file, press **Table** in the status bar. The table is for
reading; switch back to **Text** to edit.

Closing the window or quitting keeps your tabs. Closing a tab removes it, after
asking if it has unsaved text.

| Action | Shortcut |
| --- | --- |
| New tab / close tab | ⌘T / ⌘W |
| Open / save / save as | ⌘O / ⌘S / ⇧⌘S |
| Find / find and replace | ⌘F / ⌥⌘F |
| Find next / previous | ⌘G / ⇧⌘G |
| Go to line | ⌘L |
| Word wrap | ⌥Z |
| CSV table view | ⇧⌘T |
| Zoom in / out / reset | ⌘+ / ⌘- / ⌘0 |
| Next / previous tab | ⌃Tab / ⌃⇧Tab |

Double-click a tab to rename it. For a saved file this renames the file on disk.

## Your data

Open tabs, including copies of the files open in them, are stored **unencrypted**
in `~/Library/Application Support/MacNotepad/`. Closing a tab removes its copy.

Backups are written about once a second, so a crash can lose the last moment of
typing. They are not a substitute for saving important work.

## Limits

- Made for everyday text files; very large files (many megabytes) will be slow
- The table view shows up to 100,000 rows and 200 columns, and cannot edit
- Syntax colours for Bash and Python only, in files up to about 1 MB
- No plugins or macros
- The app is not notarised by Apple, which is why you build it yourself

## Update

```sh
git pull
./scripts/build.sh --install
```

Quit the app first. Your tabs are kept.

## Uninstall

```sh
rm -rf /Applications/MacNotepad.app
rm "$(command -v macnotepad)"
```

To also erase your saved tabs, **including any unsaved text**, delete
`~/Library/Application Support/MacNotepad/`.

## Development

```sh
swift run SelfTest             # checks for backup, file, CSV and syntax logic
swift scripts/make-icon.swift  # regenerates the icon
```

| Path | Contents |
| --- | --- |
| `Sources/NotepadCore` | Session backup, file encoding, CSV parsing, syntax colours |
| `Sources/MacNotepad` | The app: window, tabs, editor, table |
| `Sources/SelfTest` | Checks for the core |
| `scripts` | Build and install, terminal command, icon |

To run the app without touching your real tabs, set `MACNOTEPAD_DATA_DIR` to an
empty folder.

## Licence

[MIT](LICENSE)
