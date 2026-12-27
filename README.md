# Lantern Captions

Watch an English video with **tone-marked pinyin**, Simplified Chinese and the original English in a floating Mac window. Lantern listens to system playback, so you can use a browser, a local player or headphones without installing a Chrome extension or changing the audio output.

<img src="docs/lantern.png" width="652" alt="Learning mode with pinyin, 我快迟到了, the original English, its literal meaning and four dictionary entries">

## Download for Intel Macs

[Download Lantern 1.4 for Intel Macs](https://github.com/SadaqueKhanProjects/lantern-captions/releases/download/v1.4.0/Lantern-1.4-Intel.zip) · [Release notes and SHA-256 checksum](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.4.0)

The Intel ZIP includes Python, the offline models and the app. It targets macOS Sonoma 14 or later. You do not need Homebrew, Python, a virtual audio driver or a separate model download.

1. Finish any active session and quit the previous version. Unzip the download and move **Lantern.app** to **Applications**, replacing the old app. Saved sessions from versions 1.1 through 1.3 still work.
2. Lantern is locally signed and has no Apple notarization. If you trust the download, follow [Apple’s instructions for opening an app on Sonoma](https://support.apple.com/en-gb/guide/mac-help/mh40616/14.0/mac/14.0). In Finder, Control-click **Lantern**, choose **Open**, then confirm **Open**.
3. Start listening as described below. Each Mac needs its own recording permission. The first model load can take longer than subsequent starts.

The [Intel Mac workflow](.github/workflows/intel.yml) builds a fresh download and tests synthetic playback. Actual latency depends on the Mac and workload. Individual streaming services can restrict audio capture.

## Watch a video

1. Open **Lantern.app** and drag the title bar beside the video. The initial sample is a preview. Capture is off.
2. Click **Start listening**. On the first run, macOS may ask for recording access. Allow Lantern in **System Settings → Privacy & Security → Screen & System Audio Recording**. If prompted, quit and reopen Lantern, then start again.
3. Wait for **Listening** and play English dialogue. The waveform turns green when Lantern hears sound. Turn off other audio sources if their speech appears in your captions.
4. Click **Stop** to finish a session. Lantern stops capturing audio, finishes buffered speech and saves the text. Closing the window or quitting also finishes the session. A new Start begins a separate session.

| Control | Use |
| --- | --- |
| Pin | Keep the window above the player. Enabled by default. |
| Sliders | Adjust text size and background opacity. Hide English to test your recall, or hide characters to focus on pronunciation. |
| Current | Read the newest caption while the video plays. |
| History | Scroll through this session or open an earlier one. Listening continues while you read. |
| Overlapping windows | Pop out History and return the main panel to Current. Closing the second window leaves listening running. |
| Copy | Copy pinyin, Chinese and English. Learning includes a literal explanation when available. Immersion omits English until you reveal it. |

The panel resizes from its edges. Long phrases shrink to fit, then scroll if necessary. If a full-screen player covers the panel, use a windowed player and place Lantern alongside it.

## Choose how to study

Every mode uses the same conversational Mandarin. Choose a mode below **Current** and **History**. Both windows follow your choice, and Lantern remembers it next time.

| Mode | What you see |
| --- | --- |
| **Learning** (default) | Pinyin, characters, the English dialogue, a study note and the dictionary. |
| **Natural** | A compact caption with pinyin, characters and the original English. You can open the dictionary separately. |
| **Immersion** | Pinyin and characters. Click **Show English** to check one line. The next line starts hidden. History search uses only Chinese and pinyin. |

<img src="docs/immersion.png" width="422" alt="Immersion mode showing 我快迟到了 with pinyin and a Show English button">

Try the preview in **Learning**. “I'm running late” becomes **我快迟到了。** The **Literal meaning** is “I'm about to be late.” Click the arrows beside the label to see **Word order** instead, with a dot between each word and brackets for grammar notes. Here you’ll see **I · about to · be late · [change]**.

Lantern has full English explanations for a selection of common expressions. For other lines, it shows a word-by-word reading from the offline dictionary when available. This can also help with older transcripts. New versions open older sessions without rewriting the original translations. If you previously hid English or the sidebar, use the sliders or sidebar button to bring them back.

## Understand each word

The left-hand **Dictionary** follows the current caption. Read from top to bottom in Mandarin word order.

| Chinese | Pinyin | English |
| --- | --- | --- |
| 我 | wǒ | I |
| 快 | kuài | soon / about to |
| 迟到 | chí dào | to be late |
| 了 | le | marks a change of situation |

Click a word to highlight its characters and pinyin in the sentence. An arrow indicates additional meanings. Click again to clear the highlight. Scroll the sidebar for longer captions. Use the sidebar icon to hide or restore the dictionary.

In **History**, click the book beside any caption to study it while listening continues. **Latest** takes you to the newest phrase. A separate History window can show its own dictionary. Existing transcripts remain unchanged.

The dictionary groups Chinese characters into words and includes simple explanations for grammar particles. A word may have several English meanings. The matching uses the displayed pronunciation and the English line as clues, so a definition can be wrong for the scene. Unrecognised compounds may be split into smaller words. Names and slang can be missing.

## Review and delete sessions

<img src="docs/history.png" width="640" alt="History with a selected caption, word meanings and English explanations">

<img src="docs/sessions.png" width="640" alt="List of dated sessions with individual file sizes, total storage, Finder and trash controls">

- Choose **History** during playback to scroll back. Incoming captions leave your reading position alone. Choose **Latest** to jump to the newest phrase.
- Click the magnifying glass to search the open transcript in English, Chinese or pinyin. Searching for `wo men` also finds `wǒ men`.
- Click **Sessions** to see saved files, newest first. Click a date to read the transcript, or the folder to reveal the .txt file in Finder. The session list shows the size of each file and the total.
- Click the trash icon beside a session and confirm **Delete** to permanently remove its text file. Lantern keeps saved sessions until you delete them. Copies you make elsewhere remain separate.
- Turn off **Save sessions on this Mac** in the slider menu for private listening. With saving off, captions are cleared on the next Start or when you quit. If saving fails, you can retry or explicitly discard the unsaved text.

## Build the Intel ZIP from source

Use Xcode with the macOS 14.5 SDK or newer and Python 3.13 with pip. Run `python3 scripts/build-intel` from the repository root. The build downloads pinned standalone Python archives, checks wheel and model hashes, validates the Intel libraries and writes the ZIP and SHA-256 file into `.build`. It does not change the installed app.

The Intel release uses [a separate dependency lock](engine/requirements-intel.txt) and includes [upstream notices](Resources/Notices/README.txt). Its adapted faster-whisper module accepts PCM arrays only. The native audio path provides the arrays and needs no file decoder.

## Install from source on Apple silicon

Tested on Apple silicon running macOS 14.4 with the Xcode 15.4 toolchain and Python 3.13. Use a Mac with macOS 14 or later, the macOS 14.5 SDK or newer, Python 3.13 with venv and about 2 GB of free storage. Run the following from the repository root.

```sh
PYTHON=python3.13 scripts/setup
scripts/build
open .build/Lantern.app
```

The build fetches a checksum-pinned dictionary once and caches it under `.build`. The first command downloads Python dependencies and checks the language model files against committed SHA-256 digests. The build creates an ad hoc signed app for local use. You can copy it to your Applications folder. Keep the Python installation used at build time. The app bundles the libraries and models, and launches that external Python interpreter in isolated mode. If you replace Python or move to another Mac, rebuild locally. A new build may need recording permission again.

## What stays on the Mac

- ScreenCaptureKit supplies the Mac audio mix, including speech from other apps. Lantern registers only an audio output. It does not request microphone input, read screen images or change system volume.
- Listening uses local models and private process pipes. No account, API key, remote transcription service or local network server is needed.
- Audio stays in memory. Each nonempty session saves one plain UTF-8 text file under `~/Library/Application Support/Lantern/Sessions`. This is on by default. Turn off **Save sessions on this Mac** before ending a session to keep that session in memory only. The preference applies to future sessions until you change it.
- Files contain pinyin, Chinese, English and any literal explanations, including in Immersion. Read sessions with literal explanations in Lantern 1.4 or later. Word order is computed when you read a caption. Timestamps are approximate elapsed time since listening began. No audio is saved. Files stay on this Mac until deleted. An unexpected force quit can lose the active session.
- Lantern also remembers window and reading preferences. Text you explicitly copy goes to the system clipboard.
- Protected players may block capture. If only one player stays silent, try an ordinary local video to check the system audio permission.

## Timing and language quality

Lantern waits for a short pause. During continuous speech it looks for a quieter boundary within a window of about 3.6 seconds. Recognition and translation add time after that. Captions follow playback in short phrases and do not use a player's exact timestamps. Under sustained load, the worker can skip old audio to catch up and display a warning.

Lantern checks up to three possible English readings of each clip. If two readings sound nearly as likely and differ by a single word, Lantern can use the last clear line to help decide. For example, after “The brakes are squeaking”, “check the brakes” may make more sense than “check the breaks”. The replacement must also be one of the original audio candidates. The check avoids changing digits, common number words, negations and apparent names.

The previous line is held in memory for this check. A pause of two seconds or more, skipped speech or a new listening session breaks the connection. A corrected line does not guide the next correction. When the Mac falls behind, Lantern skips extra checks and can process two adjacent short phrases together if both are already waiting. They then appear in one caption. This is automatic and requires no new permissions.

Lantern recognises some idioms, slang and short replies. “It's a piece of cake” can become **这太简单了！** when something is easy, or **这是一块蛋糕。** in a conversation about dessert. A setback such as missing the last train can make “Oh, great” come out as **这下可好了！** Lantern uses the words and recent context for these cues. It cannot reliably recognise sarcasm from a voice alone.

Fast dialogue, accents, overlapping voices and background music can cause omissions or incorrect words. Translation can add words or miss context, particularly at a cut. Pinyin is generated from the translated Chinese with dictionary tones and syllable spacing. Characters with several readings and changes in spoken tone can differ from the display.

## How it works

1. [SystemAudio.swift](Sources/SystemAudio.swift) converts playback to signed 16 kHz mono PCM. [CaptionWorker.swift](Sources/CaptionWorker.swift) sends it to the worker without blocking the capture callback.
2. [worker.py](engine/worker.py) uses Silero speech detection, faster-whisper base.en, CTranslate2 with Argos English to Chinese, and pypinyin. [conversation.py](engine/conversation.py) handles common expressions and their explanations. For other sentences the worker can simplify an idiom before translation and favour conversational phrasing among closely scored alternatives.
3. [Session.swift](Sources/Session.swift) handles start, stop, errors and history. [TranscriptStore.swift](Sources/TranscriptStore.swift) writes text files. [CaptionView.swift](Sources/CaptionView.swift) and [HistoryView.swift](Sources/HistoryView.swift) share the caption layout.
4. [MandarinDictionary.swift](Sources/MandarinDictionary.swift) uses the Mac’s Chinese word tokenizer and a local read-only SQLite index. The [dictionary builder](scripts/dictionary.py) converts a verified snapshot of [CC-CEDICT](https://www.mdbg.net/chinese/dictionary?page=cc-cedict) by MDBG and its contributors. The adapted dictionary data is distributed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) with [attribution and a description of changes](Resources/Notices/CC-CEDICT.txt). Lookup works offline and sends no captions to a server.

[Model setup](scripts/models.py) pins the [English Whisper conversion](https://huggingface.co/Systran/faster-whisper-base.en/tree/3d3d5dee26484f91867d81cb899cfcf72b96be6c) and Argos English to Chinese 1.9. The translation package credits Jörg Tiedemann and Santhosh Thottingal, *OPUS-MT — Building open translation services for the World* (EAMT 2020). The original OPUS model is licensed under CC BY 4.0. Its attribution is retained in `models/translate/README.md`. Models and dependencies have their own licences and are excluded from the source repository.

## Verification

Run these checks after setup and build. The last command uses the local Samantha voice to synthesize a short English sample under `.build`. It streams that sample silently through the Swift pipes and packaged models, leaving the input open to simulate a paused video.

```sh
.venv/bin/python -m unittest discover -s engine/tests -v
.venv/bin/python -m unittest Tests.test_dictionary -v
scripts/test-dictionary .build/Lantern.app/Contents/Resources/Dictionary.sqlite3
scripts/swiftc -warnings-as-errors Sources/SystemAudio.swift Tests/SystemAudioTests.swift -o .build/audio-tests
.build/audio-tests
scripts/test-history
codesign --verify --strict .build/Lantern.app
scripts/test-playback
```

For a separate English accuracy check, run `.venv/bin/python -m Tests.evaluate_speech`. This generates 40 original lines in pairs at 165–240 words per minute using local macOS voices. It needs Samantha, Daniel, Karen, Moira, Rishi and Tessa. It uses Kate (Enhanced) if installed. Twelve lines include deterministic background noise. The script counts insertions, deletions and substitutions across 375 reference words, ignoring capitalisation and most punctuation. It counts differences such as “seven” and “7”. Voice versions and model runtimes can change results.

This check runs the full recognition path without a playback deadline. It measures English transcription on synthetic speech. It does not measure translation quality or predict accuracy on a particular show.

To test the Intel ZIP on an Intel Mac or an Apple silicon Mac with Rosetta, use a fresh extraction directory. The speech test also needs Python 3.13 in `.venv` to read a WAV file. If you skipped the Apple silicon setup, run `python3.13 -m venv .venv` first.

```sh
ditto -x -k .build/Lantern-1.4-Intel.zip ".build/Intel Download"
python3 scripts/check-intel ".build/Intel Download/Lantern.app"
LANTERN_ARCH=x86_64 scripts/swiftc Sources/SystemAudio.swift Tests/SystemAudioTests.swift -o .build/intel-audio
.build/intel-audio
LANTERN_ARCH=x86_64 scripts/test-history
LANTERN_ARCH=x86_64 scripts/test-dictionary ".build/Intel Download/Lantern.app/Contents/Resources/Dictionary.sqlite3"
LANTERN_ARCH=x86_64 scripts/test-playback ".build/Intel Download/Lantern.app/Contents/Resources"
```

To check live capture after granting access, play a familiar English clip, pause it, resume, and stop Lantern. Confirm that the waveform reacts to playback, the three lines correspond to the dialogue, and no new captions appear after Stop.
