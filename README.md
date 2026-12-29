# QuickNote

A small, fast notes app for macOS. It opens on a blank note, ready to type, with a dark glass look.

<img src="docs/new-note.png" width="400" alt="A new, empty note"> <img src="docs/equations.png" width="400" alt="A note with equations, one being edited">

<img src="docs/sidebar.png" width="600" alt="The sidebar with saved notes, beside a note with an image">

## Features

- **Fast and light:** native AppKit with no dependencies. Under 1 MB, and opens in about a quarter of a second.
- **Live Markdown:** headings, bold, italic, strikethrough, code, lists and horizontal lines are styled as you type.
- **Checklists:** type `- [ ] ` or press ⌥⌘9, then click a box to check it off.
- **Equations:** type `1/2`, `x^2` or `sqrt` and edit the result in place, like MathQuill.
- **Images:** paste them in; right-click to copy or download.
- **Sidebar:** search and reopen earlier notes.
- **Automatic saving:** there is no save button.

## Install

Requires macOS 26 and the Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh
ditto build/QuickNote.app /Applications/QuickNote.app
```

## Shortcuts

| Action | Keys |
|---|---|
| New note | ⌘N |
| Show or hide notes | ⌘\ |
| Find | ⌘F |
| Bold, italic, strikethrough | ⌘B, ⌘I, ⇧⌘X |
| Headings, body text | ⌥⌘1–3, ⌥⌘0 |
| Numbered, bulleted list | ⌥⌘7, ⌥⌘8 |
| Checklist, check or uncheck | ⌥⌘9, ⇧⌘U |
| Equation | ⇧⌘E |
| Keep window on top | ⇧⌘T |
| Move note to Trash | ⇧⌘⌫ |

## Your notes

Notes are plain Markdown files in `~/Library/Application Support/QuickNote/Notes`, with pasted images in `images` beside them. Equations are stored as `$LaTeX$`.

## License

[MIT](LICENSE)
