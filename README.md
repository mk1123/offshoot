# Offshoot

A spiritual successor to [The Archive](https://zettelkasten.de/the-archive/), but fully customized for my workflows.

I just hadn't found a good way of doing thoughtful writing/journaling on my Mac or even on my phone, in a way where I can write notes, have those relate to other notes, and do this in an app where I feel fully encompassed. So I built one. It's extremely keyboard-native and extremely Mac-native, and this app is literally just for myself.

## What it does

- **Multiplexing.** The biggest thing I was missing from The Archive was multiple panes. Notes and web pages open side by side, so I can take notes on what I'm reading.
- **Archive-type search and tagging.** One box finds a note or creates it. When I'm on a note, the search shows the notes that link to it, and ⌘J and ⌘K move between them and show me exactly where each link appears.
- **Tentative edits.** I can write alternatives for a word, sentence, paragraph or the whole note, and still see what the old version was. I can also fade something, or move it to an overflow beside the note. These ideas come from [Jason Fried](https://x.com/jasonfried/status/2105403067793584590).
- **Remixing linked notes.** As I'm reading, I'm coming up with conclusions. I highlight something and start typing about it right away. The giant quotes stay hidden behind my own words. Then, from any note, I can see all the notes linked to it and the thoughts I had in them, select a few, and write what they add up to. No flipping back and forth between windows.
- **A place for everything.** Journal, Reading, Ideas, Essays and Lists.
- **Publishing to a GitHub repo.** I can see the page before it's public.

I don't want AI to write any content or suggest connections for me. Making unexpected connections is part of the magic. It can ask me a question, or search my notes for how I've answered one, only when I ask.

There's an iPhone app too, for viewing, creating and editing notes.

## Use it

Notes are plain-text files in a folder you choose.

- **Mac:** run `scripts/install.sh`. It needs Xcode. Press ⌘/ for all the shortcuts.
- **iPhone:** set your own team and app IDs in `Phone/project.yml`, run `xcodegen` in `Phone`, and open the project in Xcode.
- **Publishing:** choose your website's repository with File > Choose Website Folder. It needs a `build.py` that makes the pages and a `publish.sh` that commits and pushes them.
- **Tests:** `swift test`.

The fonts, Pragmasevka and Geist Mono, are under the SIL Open Font License.
