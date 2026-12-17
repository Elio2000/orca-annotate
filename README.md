# Annotate Replies, for Orca

Select part of a reply, write a note next to it, and it becomes a tag in the message box. Do this for as many places as you like, add a sentence of your own, and send it all at once.

[简体中文](README.zh-CN.md)

![A sentence is selected and a small box above it holds the note; an earlier note is a tag in the message box](assets/en-1.png)

- **Notes stay small.** In the message box a note is a tag, not a block of quoted text. Rest the pointer on it to read the quote and what you wrote. The cards in a sent message work the same way.
- **The agent gets both.** Each tag is a small text file with the quote and your note. Claude reads it by itself when the message arrives.
- **It replaces "Add to chat".** In a chat, the button that comes up next to a selection is "Annotate". Everywhere else Orca's own button stays.

Return saves, Shift+Return starts a new line, Esc throws the note away.

## Install

You need macOS 14 or later, Orca 1.4.312 or later, and Apple's Command Line Tools (`xcode-select --install`).

```sh
orca plugin install Elio2000/orca-annotate
```

Orca shows what the plugin can do and asks you to approve it. Then:

1. The plugin builds its helper on your Mac. This takes a few seconds.
2. macOS asks whether **Annotate Replies** may control your computer. Open System Settings → Privacy & Security → Accessibility and turn it on.

If something is missing, Orca's status bar says what. Click it for the next step.

## What it can see and do

Orca's plugin API cannot read the selection in a chat, draw next to it, or write into the message box. So the plugin brings a small Mac program, in [`helper/`](helper), that does these three things from outside. That is why it needs the accessibility permission, which is a broad one, so here is exactly what it does with it:

- While Orca is the front app, it reads the text you selected, where it is, the contents of the message box, and what is under the pointer when the pointer rests.
- It changes no file of Orca's. To add a tag it saves the note, puts the file on the clipboard, pastes it into the message box and puts your clipboard back.
- It does not use the network and does not listen to your keyboard.
- It runs only while Orca is open and the plugin is on.

Everything it keeps is in `~/.orca-annotate`: the notes (removed after 90 days), the built helper, and a log that says which step was reached but never what you wrote. No binary comes with the plugin; what runs is built from the source you can read here.

## Good to know

- Tags end in ".md" because they are files. Orca needs the ending to show them as cards once sent.
- With other agents the message contains the same file references. I have tried it with Claude only.
- The button and the box are light or dark as your Mac is, whatever theme Orca has.
- If a tag cannot be added, for example because the chat runs on another machine, the note is put on the clipboard as text and a line says so.
- After an update that changes the helper, macOS asks for the permission again, because a newly built program counts as a new one. If the switch is on and Orca's status bar still says the permission is missing, click that line: the old entry is cleared and macOS asks afresh.
- Orca may change its chat in a way that breaks this. `~/.orca-annotate/log.txt` shows how far it got; please open an issue with the last lines.

## Remove

```sh
orca plugin uninstall elio2000.annotate
rm -rf ~/.orca-annotate
tccutil reset Accessibility io.github.elio2000.orca-annotate
```

## Work on it

```sh
node --test test/logic.test.mjs   # the rules, a few seconds
node test/plugin.mjs              # installs, builds, crashes, turns off and on, in a separate hidden Orca
node test/try.mjs en              # everything with a real mouse, in a separate Orca; takes over the screen for 90 s
```

This is a community plugin. It is not made or endorsed by the makers of Orca or Claude. MIT license.
