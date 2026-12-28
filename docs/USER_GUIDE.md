# Vellum User Guide

[简体中文](USER_GUIDE.zh-CN.md) | English · [README](../README.md)

Vellum is a native macOS PDF reader with keyboard navigation, an immersive page gallery, searchable tabs, outlines, and highlights. It requires macOS 15 or later and runs on Apple silicon and Intel Macs.

![The Vellum reader](images/vellum-reader.png)

## Open files and manage tabs

Download the app from [GitHub Releases](https://github.com/AbyssSkb/Vellum/releases/latest), open the disk image, and drag Vellum to Applications. Launch it and press `o` to open a PDF.

`Command-O`, or `o` when no text is selected, uses the default opening behavior in Settings, initially replacing the current tab. With text selected in the reader, `o` switches the selection endpoint being adjusted; `Command-O` still opens a PDF. `O` opens PDFs in new tabs and supports selecting several files at once. Files opened through Finder also open in new tabs.

Each file has one tab. Opening an already open file selects its existing tab. If a symbolic link now points to another open PDF, reopening the link selects that PDF and keeps the original tab's reading position. If the file has changed on disk, reopening reloads its current contents after protecting any unsaved annotations. `X` restores the most recently closed PDF from disk.

| Key | Action |
| --- | --- |
| `o` / `Command-O` | Open using the configured default mode (`o` requires no text selection) |
| `O` | Open PDFs in new tabs |
| `Z` (`Shift-Z`) | Fuzzy search indexed PDF filenames and paths in your home folder |
| `x` / `Command-W` | Close the current tab |
| `X` | Restore the last closed PDF |
| `H` / `L` | Previous / next tab |
| `[` / `]` | Previous / next tab |
| `gT` / `gt` | Previous / next tab from the reader |
| `Command-[` / `Command-]` | Previous / next tab |
| `T` | Open the searchable tab switcher |

The tab switcher (`T`), Quick Open (`Z`), highlights (`M`), explanations (`A`) and conversations (`I`) share the same search controls. Type to filter. Use `↑` / `↓`, `Control-K` / `Control-J` or `Control-P` / `Control-N` to move without opening a result. Press `Enter` to confirm or `Esc` to return to your previous focus. Plain letters go into the search field.

Press `T` to open the tab switcher over the document. Search by filename or folder path. Click a row on the left to preview that document’s last-read page on the right. Double-click the row or click the preview to switch files. Click outside the panel to return to the original document. The highlight list uses the same preview controls; in lists without previews, click a result to open it.

Long titles scroll once on opening, selection or hover. Enable session restoration in Settings to reopen your tabs and reading positions at launch. It is off by default. Vellum loads the selected document first and opens the other readers as you visit them.

Within a session, Vellum keeps the current reader and usually the last one ready. Other tabs can release their PDFs, including the last one under memory pressure. Returning restores the position, zoom, selection, search match and jump history. Encrypted PDFs, unsaved annotations, live note editors and ongoing reader tasks can keep a document loaded.

If a released file changes, Vellum opens the new version at the saved page, using the last available page if needed. It discards selections, search matches and jumps tied to the old text. If the file is unavailable, the current document stays open. Restore the file and select the tab again, or close the unavailable tab.

### Quick Open a PDF

The page gallery (`Tab` held down), tab previews, and text search use the PDFs you already opened. You can use them without granting Quick Open access to your folders.

Press `Z` (`Shift-Z`) from the reader, contents sidebar, or empty window, or choose **File → Quick Open PDF**. Type parts of a filename or directory path to search Spotlight-indexed files in your home folder (`~/`) with a `.pdf` extension, including `.PDF`. Use `↑` / `↓` to select a result, `Enter` to open it using the configured default open mode, and `Esc` to close the overlay and restore focus. Results show the filename and containing directory; PDF contents are not searched.

Quick Open requires [fzf](https://github.com/junegunn/fzf) installed on your Mac. With Homebrew, run `brew install fzf`. Vellum checks the usual Homebrew locations and its inherited `PATH`. If fzf is unavailable, the overlay shows an installation hint. Use `Command-O` or **File → Open…** to open a PDF through the system file dialog.

On the first Quick Open after launch, Vellum checks folder access, then gathers the Spotlight file list in the background. The overlay shows a loading state while keeping the search field usable. Subsequent searches use the list cached in memory, which Spotlight updates as its index changes. Newly downloaded or moved PDFs may take time to appear, and files excluded from Spotlight may be absent. Use `Command-O` to open a file directly when needed.

The access check covers Documents, Downloads, and Desktop. If you close Quick Open while a system dialog is pending, the remaining checks wait until you reopen it. Vellum starts collecting the file list after all three checks finish. macOS remembers your choices. If access was denied, enable it in **System Settings → Privacy & Security → Files & Folders**, then relaunch Vellum. macOS also protects locations such as iCloud Drive, network volumes, and removable drives. These checks cover the three common home folders; Quick Open remains limited to your home folder and cannot guarantee access to every PDF there.

## Navigate and zoom

Short taps move the page; holding a scroll or zoom key continues the movement.

| Key | Action in the reader |
| --- | --- |
| `j` / `k` | Smooth scroll down / up |
| `d` / `u` | Larger scroll down / up |
| `D` / `U` | Extra-large scroll down / up |
| `h` / `l` | Horizontal scroll left / right |
| `Space` / `f` | Forward one page |
| `b` | Back one page |
| `gg` / `G` | First page at the document's top / last page at its bottom |
| `[number]G` / `[number]gg` | Jump to a page, for example `12G` or `12gg` |
| `Control-O` / `Control-I` | Back / forward through jump history |
| `=` / `+` / `-` | Zoom in / out |
| `0` | Fit the whole page |
| `z` | Fit page width |

Page jumps and outline destinations are included in jump history. Numeric page jumps use the PDF's one-based page position. Fitting preserves the page's proportions: `z` fills the reading width, while `0` keeps the whole page visible. Choose the initial fit in **Settings → Reading**.

Reader motions accept counts: `10j` scrolls ten steps, `5f` moves five pages, and `3n` / `3N` move three search matches forward / backward. Page movement stops at the first or last page; search wraps through the results. With text selected, `3w` repeats the word motion three times; counts also apply to `h` / `j` / `k` / `l` / `b` / `e`. Counts execute once, up to 1,000 steps per command. Bare scroll keys still support holding. `Esc` clears a pending count, and `12G` / `12gg` remain absolute page jumps.

`Esc` exits one layer at a time. For example, dismiss a dictionary entry or AI panel, then press `Esc` again to clear the selection underneath. Holding `Esc` does not dismiss several reader layers. Native editors and Settings keep their own keyboard controls. Switching windows, files or input modes cancels held reader keys.

### Follow PDF links

Press `F` in the reader to label links currently in view. Type a label to follow that link, use `Backspace` to correct a partial label, or press `Esc` to cancel. `Enter` follows the first remaining link. Internal links use the reading history, so `Control-O` returns to the source; web links open through the system's URL handler. Scrolling, resizing, or zooming cancels the labels. This uses links embedded in the PDF; plain reference text without a link is not detected. If no links are visible, a brief notification appears and keyboard navigation remains available.

### Preview references

Press `p` to label visible internal links with valid destinations. Type a label to open and focus its floating preview while keeping the reader's position and text selection. `Backspace` corrects a partial label, `Enter` opens the first remaining target, and `Esc` cancels the labels. If no visible internal link has a valid destination, a brief notification explains why and leaves the reader ready for other keys. The preview grows or shrinks within the available reader width and height, preserving content proportions inside a thin frame. It has rounded inner corners and no toolbar.

| Key while a link preview is focused | Action |
| --- | --- |
| `j` / `k` | Scroll the preview down / up |
| `h` / `l` | Scroll the preview left / right |
| `d` / `u`, `f` / `b` | Scroll the preview in larger steps |
| `=` / `+` / `-` | Zoom the preview in / out |
| `p` / `Enter` | Close the preview and jump the reader to the target; `Control-O` returns to the source |
| `x` | Close the preview and return focus to the reader |
| `Esc` | Close the preview and resume at the same reading position |

Link previews require embedded internal links with destinations in the current PDF. Web links and ordinary reference text are not previewed.

Internal link previews isolate the target region when its text and layout provide reliable boundaries:

- Figures include adjacent panels, nearby detached legends, and the matching caption. An explicit subfigure such as `1(a)` shows its own graphic and caption when native labels and graphic boundaries identify them; ambiguous ownership retains the whole figure.
- Tables include their caption, attached notes, and complete borders, whether the caption is above or below the table.
- Framed numbered algorithms include their title, input conditions, steps, and side comments.
- Numbered equations match the referenced number. An unsuffixed reference such as `2` includes the matching `2a` / `2b` group; an explicit `2a` reference previews only that equation.
- Bibliography entries with numbers or hanging indents are cropped as complete entries. Author citations without a year support `a` / `b` labels and `n.d.`.
- Sections include the heading and opening paragraph, including table-of-contents links whose destination points to a neighboring page. Introduced lists and compact column lists can continue when native typography and alignment establish their boundaries. Other text destinations show the local paragraph when it can be isolated.

Reference prefixes `Figure` and `Section` also match across hyphenated line breaks. The complete region fits the available preview space. Unrecognized targets and scanned pages without readable text use page context near the destination. Footnotes can be isolated when a visible marker near the destination and a separator or smaller text establish their boundaries. Unclassified numeric links, including unframed algorithms and theorem references, keep page context. Any target whose exact boundaries cannot be isolated reliably uses page context, including bibliography entries with ambiguous or overlapping boundaries.

Automatic regions use PDF text and geometric layout, without AI or OCR. Bibliography entries and section opening paragraphs can combine identified fragments from two adjacent pages. Clearly framed long tables can join matching continuation pages; other regions generally stay within one page. Figure previews require readable figure numbers and distinct graphic bounds. Text, captions, notes, and borders are grouped into complete objects before cropping, using typography, spacing, alignment, and frame continuity. Smaller attached notes can be included without a note prefix. Same-size unlabelled notes and unusual layouts without clear separation can include nearby body text or miss continuation lines.

## Browse the contents

Press `t` to show or hide the contents sidebar. Opening it focuses the outline and aligns its cursor with the current reading section; closing it focuses the reader. A quick tap on plain `Tab` switches focus between the reader and outline, opening the sidebar if it is hidden. These focus switches keep the sidebar visible and preserve the browsing cursor.

Drag the sidebar's right edge to make room for long headings. Double-click the same edge to restore the default width. Vellum remembers your choice and keeps at least half the window available for the document.

Select an entry and press `Enter` to jump and focus the reader. In the outline, `Esc` first clears a pending count or command prefix; with no pending input, it returns focus to the reader while keeping the sidebar open. You can also click either pane to focus it.

The reading-section marker and outline browsing cursor have separate roles. During scrolling, the current section follows the horizontal center line of the reading area, usually changing when a section heading crosses it. While the reader has focus, entering another section aligns the outline cursor with that section. While the outline has focus, its browsing cursor, scroll position, and folds stay under your control as the reading marker updates. A section inside a closed fold is marked through its nearest visible ancestor, preserving the fold state.

![The contents sidebar and document tabs](images/vellum-outline-tabs.png)

| Key | Action with outline focus |
| --- | --- |
| `j` / `k` or `↓` / `↑` | Next / previous visible entry |
| `h` or `←` | Close one fold containing the cursor, like `zc` |
| `l` or `→` | Open one closed fold containing the cursor; otherwise move down one entry |
| `gg` / `G` or `Home` / `End` | First / last visible entry |
| `[number]G` / `[number]gg` | Select that visible entry |
| `d` / `u` | Move down / up half a sidebar viewport |
| `D` / `U`, `f` / `b`, `Page Down` / `Page Up` | Move down / up one viewport |
| `Space` | Move down one viewport |
| `Enter` | Jump to the selected destination and focus the reader |
| `H` / `L` or `[` / `]` | Previous / next file |
| `Control-O` / `Control-I` | Back / forward through PDF jump history |
| `Tab` | Focus the reader, keeping the sidebar open |
| `Esc` | Clear a pending count or prefix; otherwise focus the reader |
| `t` | Close the sidebar and focus the reader |

Counts apply to outline movement: `10j` moves down ten visible entries; `10G` selects the tenth visible entry. The page number beside an entry identifies its destination in the PDF.

### Fold the outline

Vellum uses Vim's fold commands. Type the keys in sequence; uppercase letters matter.

| Command | Action |
| --- | --- |
| `zo` | Open one closed fold containing the cursor |
| `zc` | Close the innermost open fold containing the cursor |
| `zO` | Open the first closed fold containing the cursor and all its descendants |
| `zC` | Close all folds containing the cursor |
| `zr` / `zm` | Increase / decrease the global visible fold level |
| `zR` / `zM` | Open / close all folds |

Put counts **before** `z`: `2zo` opens up to two containing folds, `2zc` closes up to two, and `2zr` / `2zm` adjusts the global level by two. `zO`, `zC`, `zR`, and `zM` already operate recursively or globally; a count does not extend their action.

Closing a containing fold keeps the logical cursor at its original entry, even if an ancestor becomes the visible selection. A following `zo` can reveal that entry again. `zc` also works on a leaf by closing its containing branch. Local fold changes preserve hidden descendant states; `zr`, `zm`, `zR`, and `zM` apply a level to the whole outline. Each open tab remembers its outline state while you switch files.

`Option-→` / `Option-←` recursively opens / closes the selected branch. On a leaf, it uses the parent branch. Add `Shift` to apply this to the entire outline.

## Use the immersive page gallery

Hold plain `Tab` from the reader or outline to preview the selected page and its neighbors in the gallery.

The page counter shows where releasing `Tab` will take you. If that preview takes time to render, the previous sheet stays visible with a loading indicator.

![The immersive page gallery](images/vellum-gallery.png)

| Key | Action while holding `Tab` |
| --- | --- |
| `h` / `l` | Previous / next page |
| `k` / `j` | Back / forward three pages |
| Release `Tab` | Commit the selected page and focus the reader |
| `Esc` | Cancel and restore the original reading position and focus |

A quick tap on plain `Tab` switches pane focus instead. Leaving the gallery preserves whether the sidebar was visible. `Shift-Tab` and Tab inside text controls retain their native behavior.

## Search and select text

Press `/` to search at the bottom of the reading area. Type a query to preview matches. Press `Enter` to collapse the field to the query and match count. Click it to resume editing without leaving the current match.

![PDF search with match highlighting and a result counter](images/vellum-search.png)

| Key | Action |
| --- | --- |
| `/` | Open the search field |
| `*` | Search selected text immediately |
| `Enter` | Confirm the query |
| `n` / `N` | Next / previous match |
| `v` | Turn the active match into a text selection |
| `y` | Copy selected text or the active search match |
| `o` with text selected | Switch the endpoint adjusted by selection motions |
| `^` / `$` with text selected | Move the endpoint to the first nonblank character / end of the visual line |
| `gv` | Restore the last text selection and its active endpoint |
| `viw` / `vip` | Select the word / paragraph at the active endpoint |
| `{` / `}` | Select the first word of the previous / next paragraph; accepts a count |
| `Esc` | Leave search or clear its visible state |

Select text with the pointer, or use `v` on a search result. With text selected, `h` / `l` adjusts the selection endpoint horizontally, `j` / `k` moves it by visual line, and `w` / `b` / `e` moves it by word. A thin caret marks the active endpoint. Press `o` to switch to adjusting the other end without changing the selected range. Use `^` for the first nonblank character of that visual line and `$` for its end; these two motions ignore counts. `0` continues to fit the whole page. Press `Esc` to clear the selection and resume normal page movement.

Press `gv` to restore the last nonempty text selection after clearing it, highlighting it, or searching it with `*`. The original range and active endpoint return, ready for further adjustment. Each open document remembers its own selection; closing or reloading the document clears this memory.

With no selection, `viw` and `vip` start at the active search result, or the first readable word in view. Paragraph navigation follows column and page order, skipping blank pages. For example, `3}` moves forward three paragraphs. Use `Control-O` to return. Paragraph boundaries are inferred from spacing, indentation and type size within a page. Unusual layouts and scanned pages without a text layer can limit detection.

`y` copies in reading order. When a word wraps across lines or adjacent pages, Vellum joins the parts and removes a soft hyphen or a likely English line-break hyphen. Ambiguous hyphens are kept.

Press `*` to search a selected word or phrase without opening the search field. Search ignores case and treats punctuation literally. Matches stay within a single PDF page, so a phrase spanning pages will not match. The source selection clears so page motions resume; use `n` / `N` to move through matches and `v` to select the current one. With no selected text, a brief notification explains why search cannot start.

### Select a visible word

1. With the reader focused, press `s` and type the beginning of a word on screen. Matching ignores case.
2. Matching words receive letter labels that cover the corresponding letters at their beginnings. Type the target's label to select the whole word. For a multi-letter label, enter its letters in order; its position and size stay stable while you type. If the word is shorter than its label, the remaining label letters appear as you type.
3. Use `h` / `j` / `k` / `l` or `w` / `b` / `e` to adjust the selection, `y` to copy, or `m` to highlight.

![Visible words highlighted with letter labels for keyboard selection](images/vellum-word-jump.png)

The entry toast stays visible until you type a matching letter. A prefix with no matching word exits the mode and shows a toast. Labels adapt to the displayed text size and avoid letters that could continue the word prefix. Keep typing the word to narrow a crowded set of matches.

| Key while word jump is open | Action |
| --- | --- |
| `Backspace` | Remove the last entered label letter; otherwise remove the last word-prefix character |
| `Enter` | Select the first remaining match |
| `Esc` | Cancel word jump, preserving the previous text selection |

Word jump uses extractable PDF text. Scanned pages need a text layer before words can be targeted.

## Local dictionaries

Press `K` (`Shift-K`) to look up selected text in the PDF. With a dictionary configured and no text selected, it starts the same word hints as `s`: type a word prefix, then its label; Vellum looks up the chosen word automatically. `Esc` cancels this selection without a lookup. Ordinary `s` still selects text without opening the dictionary. Lowercase `k` keeps its existing scrolling and selection behavior. Choose **Dictionary** as the double-click action in Settings to look up words by double-clicking. Matching entries appear in a floating panel in your configured dictionary order, with each dictionary's HTML formatting, styles, images, and local scripts. Double-click a word or follow a word link inside an entry to look it up in the same panel.

If a lookup from the PDF has no match or no dictionary is configured, a brief notification appears and focus returns to the reader with the selection cleared. Inside an open entry, an unsuccessful lookup keeps the current entry and reading position. After following a word, click the back arrow or press `Command-[` to return to where you were in the previous entry.

### Set up a dictionary

1. Keep each `.mdx` file, its `.mdd` resource files, and any companion CSS or JavaScript files together in one folder. Keep numbered resource volumes such as `dictionary.1.mdd` alongside `dictionary.mdd`.
2. Vellum starts with no dictionary selected. Open **Settings → Dictionary** and add one or more `.mdx` files. Allow access if macOS requests permission to read their folders.
3. Use the controls beside each filename to reorder dictionaries. Results appear in that order. Removing a dictionary leaves its files on disk.
4. Select a word and press `K`, or double-click it when the double-click action is **Dictionary**.

Vellum reads MDict 1.x and 2.x files directly from disk. It supports UTF-8, UTF-16LE, GBK, GB2312, GB18030, and Big5 text, and uncompressed, zlib, or LZO blocks. Version 2 key-index encryption and credential-protected keyword headers are supported. Encrypted version 1 files, version 3 files, and other encodings remain unsupported. The app does not include dictionary content.

For a credential-protected dictionary, use its credentials control in **Settings → Dictionary** and enter its 32-character hexadecimal registration code and user ID (email or device ID; the ID may be empty). Credentials are kept in memory for the current session. The same credentials are used for that dictionary's MDX and MDD resource volumes.

### Pronunciation and double-clicks

Automatic pronunciation is on by default, with American selected. In **Settings → Dictionary**, switch to British pronunciation or turn off automatic playback. Vellum plays the first matching dictionary's recognizable headword recording for the selected accent; if none is recognizable, automatic playback is skipped. Entries with other layouts can still use their manual audio links. The entry's original UK / US speaker links play the corresponding local recordings regardless of the automatic preference.

Press `p` in the dictionary panel to play or replay the first recognizable headword recording in your selected accent, including when automatic pronunciation is off. It uses the same local recordings and reports when the selected accent is unavailable.

Press `Esc` or click outside to close the panel. `Esc` returns focus and keeps the PDF selection available for another action. Leaving the reader window stops pronunciation and closes the panel.

While the dictionary is open, `j` / `k` scroll vertically, `h` / `l` scroll horizontally, `d` / `u` move half a viewport, `f` / `b` move a full viewport, and `Space` moves forward a viewport. Use `gg` / `G` for the top / bottom of the entry. These keys control the dictionary while its panel is open. In a page input field or editable area, letters and spaces work as normal text input; `Esc` still closes the panel.

Dictionary pages and audio stay offline. Vellum blocks remote resources, so features that require a website or online speech service are unavailable. Playback requires audio included in the local resource files; an optional sentence or TTS resource pack may be needed for passages without a regular recording. Missing companion files can also affect an entry's appearance or controls.

The text double-click action offers **Dictionary**, **AI**, and **Off**. New installations use **Off**. An explicitly saved choice from the former double-click translation setting is preserved as **AI** or **Off** after upgrading. The `K` shortcut remains available with any double-click choice; `a` still requests an AI explanation.

## Highlight and save

Choose a color from the circular swatches in the tab bar, or press `c` to cycle through yellow, green, cyan, purple, and pink.

| Key | Action |
| --- | --- |
| `m` | Highlight the selected text |
| `c` | Cycle highlight color |
| `y` | Copy the selection |
| `d` | Delete highlights intersecting the text selection |
| `M` | Search highlights in the current PDF |
| `gn` / `gN` | Select the next / previous highlight in document order |
| `Command-Z` / `Shift-Command-Z` | Undo / redo an annotation edit while the reader has focus |

Press `M` to search by highlighted text, page number, note or saved explanation. Open **Filter by color** beside the search field, or press `Command-1` through `Command-5` for yellow, green, cyan, purple or pink. `Command-0` shows all colors. The preview shows the passage on its page, with any note and saved explanation below. Browse without moving the reader. Press `Enter` to jump to the passage, ready for `y`, `a`, `i` or `d`. Highlights without extractable text can still be located.

Click the export button or press `Shift-Command-E` to save **only the matching highlights** as Markdown, including page numbers, recognized colors, quoted text, notes and saved explanations. Clear the search and show all colors to export everything. Export requires permission to copy text from the PDF.

The reader keeps up to 50 edits per loaded PDF, including additions, deletions, color changes, saved explanations and edits to a highlight’s note. Undo and redo also save to the PDF. Closing, reloading or releasing a background PDF clears its undo history. Undo does not rewrite a separate Markdown draft or reading notebook.

`d` removes all parts of an explicitly grouped highlight on the same page. For ungrouped highlights, it removes only the marks touching the selection, even if neighboring marks share a color or an AI answer.

Annotations save automatically to the PDF in the background. If saving fails or the file changes on disk, Vellum preserves the in-memory annotations and offers **Retry** or **Save a Copy**. Closing the tab or quitting waits for pending changes to be saved or copied.

### Markdown notes

`Shift-Command-N` opens a notebook for the current PDF in your editor. `Option-Command-N` shows the saved text in a read-only window that updates on save. Notebooks live under `~/Library/Application Support/Vellum/Notes/`, grouped by PDF path. Moving or renaming the PDF gives it a different notebook. A notebook stays local and is separate from the PDF.

Select text in one highlight and press `Shift-Command-M` to edit its note. Saving while the PDF is open updates the PDF annotation and preserves any attached AI answer. If the selection spans several fragments of one group, the first selected fragment in reading order receives the note. Select only one highlight group. The PDF must permit comments. If the highlight changed or disappeared, Vellum keeps the Markdown draft on disk. Reopening a divergent draft asks for confirmation; save a new edit to apply it.

Use local UTF-8 files up to 1 MiB. The editor can read the text you open, including private notes.

## Experimental AI

AI is an optional experimental feature. Press `Command-,` and choose **AI Assistant**. Browsing or searching settings does not read credentials or contact a provider.

1. In **Providers**, select a preset or a custom OpenAI-compatible endpoint. To add or replace an API key, choose to edit the key, enter it in the secure field and save. Use HTTPS for remote services; HTTP is available for loopback servers on this Mac. Vellum stores each API key in the macOS Keychain for its provider, protocol, host, and port. Changing only the URL path keeps the key; a new origin needs its own key. Existing keys migrate when you use that provider. If the Keychain is unavailable, Vellum keeps the original key for retry. Local Codex profiles remain ordinary preferences.
2. For the **Codex** preset, supply the executable path of an installed, authenticated Codex CLI. Vellum uses the CLI's existing authentication. With Codex CLI 0.162.1, leave **Codex Profile** empty.
3. In **Explanation** and **Conversation**, choose the provider and model independently. Enter a model ID or click **Fetch Models** to contact the provider and pick from its list. Use **Test Model** to verify the configuration. The Codex model field can be empty to use the CLI's configured default.
4. For Codex, choose **Reasoning Depth** separately for explanations and conversations. Explanations default to **Medium** and conversations to **High**. Each page remembers your chosen depth. Available levels come from Codex's model catalog; use **Fetch Models** to refresh the choices.
5. Set the output language independently of the app language. Edit each prompt template directly in Settings. Use the variable list to add placeholders and preview the result offline with sample data. Save the template to apply it. Resetting the prompt restores the default template and keeps the target language.

AI requests send the selection and extracted nearby context, such as its page, outline heading, and surrounding paragraphs, to the configured provider. Models accessed through the local Codex CLI may use a remote service.

### Commands and saved answers

| Key | Action from the reader |
| --- | --- |
| `a` | Explain selected text or a selected highlight |
| `i` | Start a conversation about the selected text or highlight |
| `A` | Browse explanation history for the current PDF |
| `I` | Browse conversation history for the current PDF |

Choose **AI** as the double-click action in Settings to trigger an explanation or translation by double-clicking. A middle click on selected text is another explanation trigger.

Asking for an explanation leaves the PDF unchanged. In the explanation, use `j` / `k` to scroll, `c` to choose a highlight color, and `m` to save the answer to the PDF. Saving preserves the note and author on an existing highlight. `Esc` dismisses the explanation. Hover a highlight with a saved explanation to reopen its answer.

For a word or short term, the explanation can include pronunciation and translation. In Settings, enable automatic pronunciation and choose an American or British accent.

In a conversation, type a follow-up question and press `Enter` to send. Long follow-ups scroll within the input so you can still read the answer above. `Shift-Enter` inserts a newline; `Esc` closes the conversation. Conversations and unsaved explanations are kept for the current app session. Answers saved to highlights are embedded in the PDF and remain available when it is reopened.

## Settings and updates

Press `Command-,` to open Settings. Click a page in the sidebar or press `Command-F` to search English and Chinese labels, including reader actions. Use `Tab` / `Shift-Tab` to move between controls, the arrow keys to move through choices, `Return` to select and `Esc` to dismiss. The reader’s Vim keys still work in the PDF.

- **General** and **Reading** cover app and reading preferences. Changes apply directly.
- **Appearance** lets you choose a theme and customize its palette.
- **Shortcuts** lists built-in actions. To remap a reader key, choose the key and its new action in the mapping controls.
- **Dictionary** manages local dictionaries and pronunciation. **AI Assistant** contains **Providers**, **Explanation** and **Conversation**.
- **Advanced** contains editor and terminal choices, file controls, diagnostics and AI request logs.
- **About Vellum** shows the installed version, offline release notes and update controls.

### Optional file editing

Settings works without an external editor. If you prefer one, use **Advanced** to open the configuration, selected theme or prompt files, reveal them in Finder or reload from disk. The editor choice also applies to Markdown notebooks and highlight notes.

Vellum uses your existing `~/.config/vellum/vellum.conf` or creates it from current preferences on first edit. Local previews use a separate Application Support directory. Changes to file-backed settings update the files, and external saves reload automatically. Use local UTF-8 files up to 1 MiB. If validation fails, Vellum reports the error and keeps the last valid settings. Correct the file and save again.

The prompt files are `prompts/explanation.md` and `prompts/conversation.md` beside `vellum.conf`. Opening a missing file for editing exports the current template. API keys, endpoints, model profiles and dictionary locations stay out of `vellum.conf`.

Edit the existing entries instead of duplicating them. Put one name and value on each line, separated by whitespace. Use separate lines for `#` comments. Comment out or delete an option to restore its default. The reader’s color picker and `c` also update `highlight`.

```conf
editor nvim
terminal kitty
zoom page
restore true
map q x
map W gg
map Z none
```

`editor system` uses the macOS file association, then the plain-text editor or TextEdit. Other choices are `textedit`, `code` (Visual Studio Code), `zed` and `nvim`. Neovim requires an installed terminal: `kitty` (default), `ghostty` or `wezterm`. Vellum looks for `nvim` on its PATH, in Homebrew and MacPorts locations, and in `~/.local/bin`. If an editor fails to launch, choose **Open in TextEdit** to repair the configuration.

`map` binds one case-sensitive, visible non-digit character to a built-in reader key, `gg`, `gt`, `gT`, `gv`, `gn`, `gN`, `viw`, `vip` or `none`. The examples close a tab with `q`, go to the first page with `W` and disable `Z`. Each source appears once; mappings apply once, not recursively. They affect the reader and selections, not modifier shortcuts, the outline, gallery, hints, popovers or text input.

With the built-in theme selected, **Advanced** opens `themes/custom.conf` for editing. Set `theme custom` to activate it or `theme default` to return to the built-in palette. `theme night` loads `themes/night.conf`. Names use up to 64 ASCII letters, digits, hyphens or underscores. Set one color per line, e.g. `background #141820`. The generated file lists the available colors. Missing entries inherit built-in colors; PDF highlights keep their own colors.

### Notifications and updates

Copy, dictionary, connection, and update results appear at the top of the window without moving keyboard focus. A toast lasts 3.2 seconds, or 5 seconds for an error. Repeats do not extend that time. Ordinary messages wait for an error to clear. Long messages wrap. When **View Details** appears, choose it to read and copy the full text.

The keyboard icon marks a word or link jump waiting for input. Its hint stays visible until you type a matching letter or leave the mode.

Vellum explains failures when opening, restoring, or reloading files. A batch shows one summary. Choose **View Details** to read and copy the full report. If you miss the notification, press `Command-Shift-O` or choose **File → File Opening Errors…** to review up to ten unread batches. Press `Esc` to return to the reader.

Input and configuration problems stay with the relevant settings. Expand **Diagnostics** to read the full result of an AI connection check. Update progress and annotation save recovery keep their interactive windows.

Sparkle handles updates, with automatic checks enabled initially. New versions download and prepare in the background. Once ready, choose **Restart and Update** to install immediately, or **Later** to keep reading; a prepared update can also install when you normally quit Vellum. Manual checks in **About Vellum** or the Vellum menu use the same update window. Choose **Update and Restart** to download, install, and restart in one step. Vellum saves annotations and the reading session before restarting.

A Toast with a green checkmark confirms Vellum is up to date. Scroll long release notes with the keys below; the action buttons stay visible. Press a letter shown on a button to activate it; lowercase and uppercase both work.

| Key | Action in the update window |
| --- | --- |
| `j` / `k` | Scroll down / up; counts work, for example `10j` |
| `gg` / `G` | Beginning / end of the release notes |
| `Control-D` / `Control-U` | Scroll down / up half a viewport |
| `Control-F` / `Control-B` | Scroll down / up one viewport |
| `U` | Download, install, and restart |
| `R` | Restart and update, or retry after an error |
| `L` | Later |
| `C` | Cancel or close, as shown on the button |
| `O` | Open the release page |
| `Tab` / `Shift-Tab` | Focus the next / previous button |
| `Enter` | Activate the focused button, or the primary action if none is focused |

### AI request logs

In **Settings → Advanced**, use **Open Log** to inspect AI diagnostics or **Clear Log** to remove all entries. By default, Vellum records only metadata such as the operation, provider format, status code, duration, and error category. It omits endpoint URLs, request headers, executable paths, and raw error messages.

For troubleshooting, enable content logging in **Advanced** to save excerpts from successful AI requests, including local Codex turns. These can contain private document text, prompts, and chat messages. Turning the option off does not erase earlier entries. Clear the log to remove them, including any excerpts saved by older versions. Review the file before sharing it.

Vellum keeps one local file at `~/Library/Application Support/Vellum/Logs/ai-requests.jsonl`. When an entry would exceed the 2 MiB limit, Vellum starts the file over with that entry.

## Troubleshooting

- **Keys move the wrong area:** keyboard actions follow focus. Click the PDF to navigate it, click the outline to navigate entries, and use `Esc` to dismiss transient overlays. While typing in a search or chat field, letters are text input.
- **An externally edited PDF still looks old:** reopen it using the file picker or Finder. Resolve any pending annotation-save prompt so the latest disk contents can be loaded.
- **No contents entries:** the PDF may not contain an embedded outline.
- **Search or selection misses text:** a scanned page or unusual text encoding may prevent PDFKit from extracting it. Vellum's search and AI selection features depend on extractable text.
- **A dictionary entry or recording is missing:** check the selected `.mdx` file and keep its companion resources together. A word may be absent from the dictionary, and playback needs a local recording. Online resources remain blocked.
- **AI requests fail:** check the selected provider, endpoint / executable, authentication, and model with Test Endpoint or Test Codex; inspect the diagnostic log for the failure.

For bugs and feature requests, use [GitHub Issues](https://github.com/AbyssSkb/Vellum/issues). Include the steps to reproduce, macOS version, Vellum version, and a shareable sample PDF when relevant.
