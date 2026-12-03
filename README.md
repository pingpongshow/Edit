# Edit

A native macOS plain-text and code editor written in Swift and AppKit, with no third-party dependencies.

## Features

- **Multi-document windows** with a sidebar of open documents and an optional folder browser; split editor; Open File by Name (⌘D).
- **Syntax coloring** for 27 languages, line numbers, current-line highlight, page guide, invisibles, soft wrap, auto-indent, bracket balancing.
- **Function menu** listing functions, classes and `// MARK:` comments.
- **Find & Replace** with grep (regular expressions), saved patterns, Find All results browser, and Multi-File Search with file filters.
- **Text tools**: change case, shift, comment toggle, hard wrap, sort, process duplicate lines, process lines containing, zap gremlins, entab/detab, quote conversion, line numbers, URL/HTML/Base64 encoding, JSON reformat, text statistics.
- **Encodings & line endings** detected on open and changeable from the status bar.
- **Markup**: live HTML/Markdown preview, tag wrapping, close current tag.
- **#! scripts**: run documents with their interpreter; shell worksheets (⌘↩ runs the current line).
- **Compare** documents side by side, with unified-diff export.
- **Clippings**, **Scratchpad**, color schemes and a Settings window.

## Install

Download `Edit.zip` from the [latest release](../../releases/latest), unzip, and move `Edit.app` to `/Applications`.
The app is ad-hoc signed, not notarized: on first launch, right-click it and choose **Open**
(or run `xattr -dr com.apple.quarantine /Applications/Edit.app`).

Requires macOS 14 or later.

## Build

```bash
brew install xcodegen   # only needed if you change project.yml
xcodegen generate
open Edit.xcodeproj
```

Or build from the command line:

```bash
xcodebuild -project Edit.xcodeproj -scheme Edit -configuration Release build
```
