# Quick Paste

A small Windows program that keeps the things you paste every day — an Aadhaar number, a UPI ID, a bank account, a certificate — and puts them into whatever app you are using, from the keyboard.

It was written for a screen reader user in Kerala, and it is made to be used without one too.

- No internet, no account, no server. Nothing leaves the computer.
- One download, one file to double-click, nothing else to install.
- Works without a screen reader, and speaks through one when it is running.
- The whole program is one readable PowerShell script. The only compiled files are NVDA's two small speech libraries.

## What it does

- **Entries.** Save a name and either a piece of text or a file. Press `Control Alt Space` anywhere, type a few letters of the name, press `Enter`, and it is pasted into the app you came from. A file entry is attached the same way.
- **Clipboard history.** `Control Alt V` shows the last 25 things you copied, searchable, with pinning, and a history that lives in the same encrypted file.
- **Collect and join.** `Control Alt J` collects copies one by one and joins them into one clipboard item.
- **Quick notes and reminders.** `Control Alt Q` for a note; reminders that ring, speak and show a box.
- **File finder and recent files.** `Control Alt F`, `Control Alt R`.
- **A timer that speaks, and a speaking calculator.** `Control Alt T`, `Control Alt K`.
- **A battery alarm that rings like a bell** when the battery is full and the charger is still in, and when it is low. It keeps ringing until the charger moves, and it is heard with every screen reader switched off.
- **A startup manager and disk space**, in the menu.
- **Backups**, in three kinds, including one locked with a password.
- **Three speech settings.** Auto speaks only through a screen reader and stays silent when there is none, so a sighted colleague is never talked at. Always, and Off, are the other two.

Everything is in one menu, `Control Alt M`. Each item starts with its own letter in brackets, and pressing that letter runs it.

## Install

1. **Download** `QuickPaste.zip` from the latest release and save it on the computer.
2. **Extract** it: right-click the zip, choose *Extract All*, then *Extract*.
3. Open that folder and **double-click `Install-QuickPaste.cmd`**. That is the only file you need to double-click.

Windows may show *Windows protected your PC*, which is normal for a new program that has not been downloaded many times. Press `Tab` to *More info*, `Enter`, `Tab` to *Run anyway*, `Enter`. Once only.

Quick Paste copies itself into your own folder, starts itself, and starts with Windows from then on.

There is a longer guide, in English and Malayalam on one page: `QuickPaste-Guide.html`. Open it in any browser; it needs no internet.

## The keys

| Key | What it does |
| --- | --- |
| `Control Alt Space` | Your entries, from any app |
| `Control Alt M` | The menu of everything |
| `Control Alt V` | Clipboard history |
| `Control Alt F` | Find a file |
| `Control Alt R` | Recent files |
| `Control Alt T` | Timer |
| `Control Alt K` | Calculator |
| `Control Alt S` | Save what is on the clipboard as an entry |
| `Control Alt Q` | Quick note |
| `Control Alt J` | Collect copies, press again to join them |
| `Enter` | Paste, open, or choose |
| `Escape` | Clear the filter, go back, then close |
| `F1` | Every key, on screen |
| `F10` | The menu |
| `Control Shift N` | New entry |
| `Control Shift E` | Edit the entry |
| `Control Shift B` | Back up |
| `Control Shift I` | Import a backup |
| `Control Shift Q` | Quit |

The full list, including the list keys, is on `F1` and in the guide.

## Privacy

Quick Paste never connects to the internet. There is no HTTP client, no download, no telemetry, no account and no server anywhere in the program; you can search the source for yourself and find none. Your entries and your clipboard history live in one file in `%APPDATA%\QuickPaste\vault.dat`, encrypted to your Windows account with DPAPI, so another program cannot read it as text and another computer cannot open it. Your documents stay where they are: Quick Paste stores the path and never moves or copies a file unless you make a backup that carries copies.

The one thing that touches the network is the menu item **Check for updates**. It hands a web address to your own browser, and only when you press it. The program itself makes no request of any kind, and there is no automatic update.

## Updates

There is no automatic update. To see whether there is a newer version, use the menu item **Check for updates**, or watch this repository's releases. The address the item opens is shown in the About box, so you can always see exactly where it goes.

## The source

`QuickPaste.ps1` is the whole program, in plain text, and it ships in the release zip as well as here. Open it in Notepad and read every line; nothing is hidden. `Source.html` is a short page about it, in English and Malayalam.

It is written in Windows PowerShell, which is already part of Windows. That is why there is nothing to compile and nothing else to download.

## Building a release

The setup file and the release zip are generated from the source, so they can never drift from it. With PowerShell in this folder:

```powershell
powershell -ExecutionPolicy Bypass -File .\build-release.ps1
```

That writes two files:

- `Install-QuickPaste.cmd` — the one-file setup, with the script and NVDA's speech library carried inside it as base64.
- `QuickPaste.zip` — the release zip: the setup, the source, the launcher, `README.txt`, `QuickPaste-Guide.html` and `Source.html`.

It prints the size and SHA-256 of each file so two builds can be compared. Nothing is downloaded and nothing is compiled: the setup is the same source, zipped, base64'd and pasted into a batch file.

To build, these files must be in the folder, because they are what the setup carries: `QuickPaste.ps1`, `nvdaControllerClient-x64.dll`, `nvdaControllerClient-x86.dll` and `nvdaControllerClient-LICENSE.txt`. The two DLLs are the official NVDA controller client library, which NVDA does not ship with itself; its licence is beside them.

## Requirements

- Windows 10 or Windows 11, 64-bit or 32-bit.
- Windows PowerShell 5.1, which comes with Windows.
- NVDA is optional. Without it, the program is silent by default and the alarms still sound.

## Licence

MIT. See [LICENSE](LICENSE).

The NVDA controller client library in this folder is by NV Access and is covered by its own licence, in `nvdaControllerClient-LICENSE.txt`.
