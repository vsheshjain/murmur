# Murmur

Hold a key, talk, and the text appears where your cursor is. Speech recognition runs on this Mac with [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR).

- **Hold Fn** and talk; let go to paste. A tap on the key twice gives hands-free, and one more press stops. Esc cancels hands-free, but the app you are in gets that Esc too.
- **Menu bar:** language (English, Hindi, or detect), talk key, your own words (made-up names are found more often, not always), recent texts, open at login.
- **Tidy with Claude** (the installer asks): fixes and formats the text with Haiku through `claude -p`. This part is online. It sends the words, the app and window name, and up to 400 characters before the cursor. It never sends audio. In a password field, or while any app has secure keyboard entry on, it reads and sends nothing. If it fails or takes over 6 seconds (longer for long texts: a second more for every 400 characters), the plain text is pasted. Expect about a second for a few sentences.
- **Words on your screen:** while you talk, Murmur reads the text in the window you are in, so names, short forms and special terms come out as they are written there: "Neel's PR", not "kneel spear". It keeps the ones it used in `learned.txt`, so they work later too; open it from the menu to delete any. The reading and matching happen on this Mac. If Claude tidies the text, it also gets the terms that are in it. Turn it off in the menu.
- **Tag** (off by default): starts pasted text with a tag like `[M 0.4s]`: M for Murmur, then the time from letting go to pasting. Turn it on in the menu to compare speeds.
- For Fn, set System Settings, Keyboard, "Press Globe key to" to "Do Nothing". If another dictation app also uses Fn, allow Murmur under Input Monitoring and start Murmur last. If your music goes quiet while you talk, that is the other app: Murmur never mutes anything. In Granola, turn off "Mute system audio while voice typing".

## Install

You need a Mac with Apple silicon and macOS 14 or newer.

    git clone https://github.com/vsheshjain/murmur.git
    cd murmur
    ./install.sh

The installer:

1. Installs Apple's command line tools and Rust if they are missing.
2. Builds Murmur, tests it, and puts it in Applications. The speech models are in this repo, so nothing else is downloaded.
3. Asks if you want Claude. If yes, it installs Claude Code when it is missing, opens the sign in when you are signed out, and checks that Haiku answers. This needs a paid Claude plan or a Console account.
4. Opens Murmur.

macOS makes you allow three things yourself, under System Settings, Privacy & Security: **Microphone**, **Accessibility** and **Input Monitoring**. Then hold Fn and talk. On macOS 27.3, Accessibility asks which apps Murmur may control: "Override System Protections" covers every app, and "Choose Apps" only the ones you pick.

- **Update:** `git pull && ./install.sh`
- **No Claude, all on this Mac:** `./install.sh --no-claude`
- **Claude later, or signed out:** Murmur's menu, "Set up Claude…" or "Check or sign in to Claude…"
- **Permissions asked again after an update:** this happens without an Apple Development key. With one in your keychain, the installer signs with it and they should last.
- **Remove:** quit Murmur, then delete it from Applications, along with `~/Library/Application Support/Murmur` and `~/Library/Logs/Murmur.log`.

## Build only

    ./build.sh && open dist/Murmur.app

## Test

    dist/Murmur.app/Contents/MacOS/Murmur --test
    dist/Murmur.app/Contents/MacOS/Murmur --file talk.wav [--lang en|hi|auto] [--words "Cliora"] [--tidy] [--app Slack]

## How it works

1. `Hotkey.swift`: watches the talk key.
2. `Mic.swift`: records 16 kHz mono, only while you talk. Nothing is saved.
3. `Engine.swift`: TinyASR. One full-context pass over the whole recording when you let go. (`--file` also prints the streaming pass, to compare.)
   Your own words are given a push with the score in `wordScore`; the comment there says why it is 2.5.
4. `Cleanup.swift`: removes ums, applies "new line", and lays out counted lists, all on this Mac.
5. `Terms.swift`: finds names, short forms and unusual words in the window you are in, and puts them where the text only sounds like them. An ordinary word such as "kneel" is changed only where a person's name fits, or when a whole phrase matches.
6. `Tidy.swift`: the optional Claude step, used only when the text has a correction, a repeat, an unclear list or time, or more than 60 words, or is Hindi. The process starts on key press, so its start-up overlaps with your talking.
7. `Paste.swift`: writes straight into the text box, or pastes with Command-V and restores your clipboard.
8. `Log.swift`: `~/Library/Logs/Murmur.log` lists times, app names and errors, never your words. The text is on the clipboard for 0.6 seconds, on this Mac only.

The English model is a Zipformer transducer: six encoder stacks that look at the sound at different speeds, a small decoder that sees the last two tokens, and a joiner that picks the next piece of text. Weights are 4-bit, about 37 MB. `vendor/tinyasr` is the unchanged engine (Apache 2.0) at commit c2e03f2.

The speech models are from [TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) (Apache 2.0). Murmur is an independent project, not made or endorsed by Telegram or Anthropic. Claude is optional: Murmur runs your own copy of Claude Code, signed in with your own account.

## Licence

Murmur is under the [MIT License](LICENSE). The engine in `vendor/tinyasr` and the speech models in `models` keep their own licence, Apache 2.0 (see `vendor/tinyasr/LICENSE`).
