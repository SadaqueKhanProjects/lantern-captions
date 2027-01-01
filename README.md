# Lantern Captions

Practise Mandarin while watching **English, Korean or Mandarin** videos. A floating Mac window shows tone-marked pinyin, Simplified Chinese and an English caption. Lantern listens to system playback, so you can use a browser, a local player or headphones without installing a Chrome extension or changing the audio output.

<img src="docs/lantern.png" width="652" alt="Learning mode with pinyin, 我快迟到了, the original English, its literal meaning and four dictionary entries">

[Follow a caption through the code](docs/architecture.md) · [Contributor and agent checks](AGENTS.md) · [Review a transcript](docs/agent-review.md)

## Download for Mac

**[Download Lantern for Intel or Apple silicon Macs](https://github.com/SadaqueKhanProjects/lantern-captions/releases/latest)** · Requires macOS Sonoma 14 or later

Open **Apple menu → About This Mac**. Both Macs get the same version of Lantern. Choose one ZIP from the top of the release page.

| About This Mac | Choose | ZIP filename ending |
| --- | --- | --- |
| **Processor** says Intel, such as Core i5 or i7 | **Download for Intel Mac** | `-Intel.zip` |
| **Chip** says Apple M1, M2, M3 or another M-series chip | **Download for Apple silicon Mac** | `-AppleSilicon.zip` |

Each ZIP includes the app, offline models, Python and dictionary. The `.sha256` files are optional checksums. GitHub’s **Source code** archives are for developers.

The **three newest stable versions** have app downloads. Older entries marked **Notes only** keep their [version history](CHANGELOG.md), tags and source. Version and build numbers identify updates. Look under **Lantern → About Lantern** to check your installed version.

1. Finish any active session and quit the previous version. Unzip the download and move **Lantern.app** to **Applications**, replacing the old app. **Before first launch**, copy any transcripts you want to keep out of `~/Library/Application Support/Lantern/Sessions`. Lantern removes verified older transcript files from that folder and shows only the most recent eligible caption in memory.
2. Lantern is locally signed and has no Apple notarization. If you trust the download, follow [Apple’s instructions for opening an app on Sonoma](https://support.apple.com/en-gb/guide/mac-help/mh40616/14.0/mac/14.0). In Finder, Control-click **Lantern**, choose **Open**, then confirm **Open**.
3. Start listening as described below. Each Mac needs its own recording permission. The first model load can take longer than subsequent starts.

The [Mac downloads workflow](.github/workflows/intel.yml) builds and checks both ZIPs on each pull request and tests playback on Intel. For native Apple silicon playback, use the manual workflow or run the checks locally before publishing. Actual latency depends on the Mac and workload. Individual streaming services can restrict audio capture.

### If recording access is already enabled

The message describes the last connection attempt. Click **Start listening** again after changing settings. If macOS requests a restart, quit Lantern with **⌘Q** and open it again from Applications.

After replacing a locally signed app, the switch may refer to an earlier copy. If macOS still denies access, follow these steps on the Mac running Lantern.

1. Use **Show in Finder** to locate the running copy. If you still have a caption open, choose **Details** to see the controls. Export any review you want to keep, then quit Lantern.
2. Keep the app you want to run in **Applications**. In [Screen & System Audio Recording](https://support.apple.com/en-gb/guide/mac-help/mchld6aa7d23/14.0/mac/14.0), select only Lantern and click **−**. Click **+** to add that copy of Lantern and enable it.
3. Open that same copy and start listening. If another error appears, note the message and code, Lantern version and macOS version. You can report the problem without sharing a transcript.

## Watch a video

1. Open **Lantern.app** and drag the title bar beside the video. **Preview** shows one example with capture off. It disappears when you start listening.
2. For an optional [agent review](#export-a-transcript-for-agent-review), tick **Keep transcript for review** first. Click **Start listening**. On the first run, macOS may ask for recording access. Allow Lantern in **System Settings → Privacy & Security → Screen & System Audio Recording**. If prompted, quit and reopen Lantern, then start again.
3. Wait for **Listening** and play English, Korean or Mandarin dialogue. The waveform turns green when Lantern hears sound. Turn off other audio sources if their speech appears in your captions.
4. Click a word in **Natural** or use the arrows to [review a sentence](#current-caption-and-expiry) while listening continues. Choose **Back to live** to catch up.
5. Click **Stop** to finish a session. By default Lantern keeps just the last caption and its dictionary open for review.
6. Click **New session** to start over. Once Lantern reaches **Listening**, the previous review clears even before the first new sentence. If you cancel during setup or the connection fails, the review stays available.

### Fit below video

1. Play the video in a **window**. Leave native full screen first. Bring your player or browser to the front.
2. In Lantern open **Reading settings → Fit below video** and choose the video window. The list uses app names and sizes in front-to-back order. On wide panels, the icon next to the zoom buttons also opens this picker.
3. Choose **Fit below window** to use the space underneath. If you need more space, drag the player’s bottom edge up and refresh the list. Alternatively, **Allow window resizing…** opens the optional macOS Accessibility request. Once enabled, refresh and choose **Make room & fit** to shorten only that window.
4. Use **Restore window** to return to the regular Lantern panel. Lantern also tries to undo its own resize when you restore or quit, provided the same player is still visible at the size and position Lantern set.

<img src="docs/fit-below-video.png" width="960" alt="Lantern below a video with the dictionary at left, pinyin and Chinese in the middle, English at right and a single row of controls">

The strip follows the window’s lower edge. It keeps your zoom and wraps long sentences so you can scroll to the end. If the player takes the space back, Lantern steps behind it until there is room. Click Lantern in the Dock to reach the controls. **More controls** (the three dots) opens settings, the Mandarin guide, transcript options and export. Below 760 points wide, the sidebar button opens a temporary dictionary.

**Place strip only** puts a movable strip at the bottom of Lantern’s display. Arrange the video above it yourself. This also works with players that enforce their own size. Automatic fitting needs a window at least 560 points wide. If a player accepts only part of a resize, you may need to adjust it manually.

Choosing a window affects positioning only. Lantern continues to process all Mac playback locally. The picker uses window information without reading titles or capturing images. Manual placement and following a window that already has space need no Accessibility permission.

| Caption zoom | With Lantern focused |
| --- | --- |
| Zoom out | ⌘− |
| Zoom in | ⌘+ or ⌘= |
| Return to 100% | ⌘0 |

Click **−** or **+** in the toolbar or **Reading settings**, or pinch on the trackpad over Lantern. Click the percentage to reset. Lantern remembers zoom across launches. Zooming keeps your place in the dialogue and leaves the transcript unchanged.

### When the video pauses

You can leave the current caption open and review earlier lines during a pause. Lantern measures audio from all Mac apps, so music or another video can keep the session active.

| Time without sustained audio | What happens |
| --- | --- |
| 30 seconds | The status changes to **Waiting for audio**. |
| 5 minutes | **Standby** stops passing silence to the speech worker. A lightweight audio check remains active. |
| 10 minutes | **Still watching?** appears with a 60-second countdown, even if the main window is minimised. |
| 11 minutes | If playback stays quiet and you haven't responded, Lantern stops capturing audio and finishes the last caption. |

<img src="docs/check-in.png" width="338" alt="Still watching? Idle check-in with a countdown, Stop now and Keep listening">

Resume playback to wake Lantern automatically during standby or the silence countdown. The worker receives the first audible packet immediately. Brief alerts alone do not reset the timer. Roughly one second of audible sound within three seconds counts as sustained playback. Select **Keep listening** to restart both timers, or **Stop now** to finish immediately. After an automatic stop, start a new session to listen again. The usual review and expiry rules still apply.

**Hourly check-in.** After one hour of listening, Lantern requires an explicit response within 60 seconds, even if audio is playing. The clocks include time spent asleep. Both prompts use a separate floating window and need no notification permission.

| Control | Use |
| --- | --- |
| Closed book | Open [Mandarin essentials](#mandarin-essentials) without changing reading mode. |
| Pin | Keep the window above the player. Enabled by default. |
| Sliders | Adjust text size and background opacity. Hide English to test your recall, or hide characters to focus on pronunciation. |
| Trash | Remove the current caption and its dictionary without stopping playback. |
| Copy | Copy the current caption’s pinyin, Chinese and English. Learning includes a literal explanation when available. Immersion omits English until you reveal it. |

The panel resizes from its edges. When a caption is taller than the window, Lantern shows its beginning so you can read the pinyin first. Scroll down to see the rest. If a full-screen player covers the panel, use a windowed player and place Lantern alongside it.

## Watch in Mandarin or Korean

Click **Start listening** as usual. Lantern detects the language of each phrase, so you can switch between English, Korean and Mandarin in one session. There is no language setting to change.

For spoken Mandarin, **From Mandarin** marks the English translation. The characters follow the original Mandarin wording in Simplified Chinese. Pinyin, the dictionary and the word-order note all use that same text. For example, 我想喝一杯咖啡 appears with *Wǒ xiǎng hē yī bēi kā fēi* and “I want a cup of coffee.” You can hide the translation with **Immersion**. This mode recognises spoken Mandarin. Cantonese and other Chinese languages are outside its scope.

Lantern can use the last Mandarin turn to understand a short reply or finish an interrupted thought. For example, after 你会游泳吗 (“Can you swim?”), 不会 reads as “No.” A pause of three seconds or a language switch clears the link. Lantern can use a specialist translator for names and titles while translating the rest of the caption as everyday conversation. For instance, the dictionary can show 张 as the surname Zhang in 张律师 and as a counting word in 一张票. See the [translation comparison](docs/translation-evaluation.md) for the test results and remaining errors.

<img src="docs/mandarin.png" width="652" alt="Simulated Mandarin study caption with 你决定吧, tone-marked pinyin, English, a word-order note and a dictionary">

For Korean dialogue, **From Korean** marks a translated English line. The dictionary and learning notes explain the Mandarin. When English is hidden, the label is hidden too. You can use **Show English** in Immersion to reveal the translation.

<img src="docs/korean.png" width="652" alt="Learning mode showing a Korean line translated to Why did you lie to me, with Mandarin, pinyin and the Mandarin dictionary">

Lantern uses the wording of the previous line to interpret a short answer. For example, “I’m good” after “Need a ride?” becomes 不用了，谢谢 (“No thanks”). After “You okay?” it becomes 我很好 (“I'm fine”). A clear Korean expression like 잘 먹겠습니다 before a meal can go directly to 谢谢，我开动了 and “Thanks for the food!”

When a greeting and another sentence arrive together, Lantern can keep the greeting intact while translating the next sentence separately. The two lines stay in their original order. Everything runs on your Mac. Most Korean lines still pass through English, so a mistake in either translation can affect the Mandarin. Very short replies, rapid switches inside one sentence, simultaneous voices and music can confuse recognition. Lantern sees at most one earlier turn for translation. It can miss humour or get a name or speaker wrong.

## Choose how to study

Every mode uses the same conversational Mandarin. Choose a mode at the top of the window. Lantern remembers your choice next time.

| Mode | What you see |
| --- | --- |
| **Learning** (default) | Pinyin, characters, the English line, a study note and the dictionary. |
| **Natural** | Pinyin above each Mandarin word, the English sentence and an inline meaning for the highlighted word. The dictionary sidebar is optional. |
| **Immersion** | Pinyin and characters. Click **Show English** to check one line. The next line starts hidden. |

<img src="docs/immersion.png" width="652" alt="Immersion with a Show English button under the current sentence">

Try the preview in **Learning**. “I'm running late” becomes **我快迟到了。** The **Literal meaning** is “I'm about to be late.” Click the arrows beside the label to see **Word order** instead, with a dot between each word and brackets for grammar notes. Here you’ll see **I · about to · be late · [change]**.

Lantern has full English explanations for a selection of common expressions. For other lines, it shows a word-by-word reading from the offline dictionary when available. If you previously hid English or the sidebar, use the sliders or sidebar button to bring them back.

## Mandarin essentials

Click the **closed book** beside the pin in any reading mode. The guide works offline, even before you start listening. Open **Tones** to follow the pitch curves, or **Word order** to see a sentence lined up word by word. **Questions** shows how to ask and answer. **Particles** explains what small words like 了 and 吧 add to a line.

<img src="docs/guide-tones.png" width="340" alt="Tones guide with pitch contours for mā, má, mǎ, mà and neutral ma"> <img src="docs/guide-order.png" width="340" alt="Word order guide matching each part of 我今天在家看书 to its role, pinyin and English meaning">

Captions keep coming in while you read. If you’re reviewing a line, it stays selected. Close the guide with **×** or **Esc**. Lantern remembers your last topic until you quit.

For more practice, see the [Education University of Hong Kong’s tone charts](https://corpus.eduhk.hk/mandarin_pronunciation/?page_id=33), the [Chinese Language Institute’s word order examples](https://studycli.org/learn-chinese/chinese-sentence-structure/) and [Oxford’s Mandarin grammar guide](https://www.ctcfl.ox.ac.uk/materials_lang-work_grammar-database_grammar-database/).

## Understand each word

<img src="docs/natural.png" width="422" alt="Natural mode showing 迟到, chí dào, to be late. The second sentence is held and a third has arrived.">

In **Natural**, the highlight moves in Mandarin order as soon as a completed phrase appears. Lantern estimates the pace from the phrase duration and the number of syllables. Exact word timings are unavailable and translations can reorder words. A newer caption can interrupt the highlight. For manual study, turn off **Follow words** under **Reading settings**. Hiding English also hides the inline meaning.

Click a word or its pinyin to hold that caption and definition. Try **迟到** in the example above. The counter shows **2 of 3** because a newer caption has arrived while the reader is studying “to be late”.

The left-hand **Dictionary** follows the current sentence. Read from top to bottom in Mandarin word order.

| Chinese | Pinyin | English |
| --- | --- | --- |
| 我 | wǒ | I |
| 快 | kuài | soon / about to |
| 迟到 | chí dào | to be late |
| 了 | le | marks a change of situation |

Click a sidebar word to hold the sentence and highlight its characters and pinyin. An arrow indicates additional meanings. Click again to clear the selection. Use **Back to live** to resume following dialogue. Scroll the sidebar for longer captions. Use the sidebar icon to hide or restore the dictionary.

The dictionary groups Chinese characters into words and includes simple explanations for grammar particles. A word may have several English meanings. The matching uses the displayed pronunciation and the English line as clues, so a definition can be wrong for the scene. Unrecognised compounds may be split into smaller words. Names and slang can be missing.

## Current caption and expiry

Use **‹** and **›** in any mode to move between sentences. While you review, audio processing continues and the counter shows how many newer captions are available. Choose **Back to live** or advance to the newest sentence to resume following. With the panel focused, use **⌥←**, **⌥→** and **⌥↓** for previous, next and latest. Scroll within a long sentence to see the rest.

By default, the last 30 captions are available in memory while listening. A held sentence stays visible even if it falls outside that window. If more than 30 arrive while you read, moving forward skips the ones that have dropped out. Choose **Keep transcript for review** before starting to navigate the full session, including after Stop.

- Click the trash icon to remove it immediately. You can also right-click the caption to copy or remove it.
- **Stop** releases the temporary window and keeps just the latest caption unless you opted into a full transcript. Each retained line clears on the next successful start, on quit or after 24 hours, whichever comes first. Closing the window quits Lantern.
- Choosing **Keep listening** at the hourly check-in continues the same session without extending the caption’s expiry time.

## Export a transcript for agent review

1. Before listening, tick **Keep transcript for review**. This keeps the captions for one session in memory. Leave it unchecked for **Export last caption** only. Earlier lines cannot be recovered later.
2. While watching, click **Flag line** to mark a caption that sounds wrong. Click again to undo. The trash button removes the current line from future exports.
3. Click **Stop** and wait for the last phrase. You can flag that phrase using the flag in the toolbar. Click **Export transcript**, choose where to save the JSON file and select **Show in Finder** to locate it.
4. Check the file before attaching it to an agent. It can include dialogue from any app, hidden English and alternate readings. See the [review prompt and field guide](docs/agent-review.md).

<img src="docs/export.png" width="652" alt="Stopped Lantern session with two lines, one flag and the Export transcript button">

**Export before starting again or quitting.** Clear removes the transcript in memory. Each line expires after 24 hours, and a new successful session or quitting clears the whole buffer. Tick **Keep next transcript for review** to collect another session. Files you save yourself stay until you delete them.

## Build the portable Mac ZIPs from source

Use Xcode with the macOS 14.5 SDK or newer and Python 3.13 with pip. From the repository root, run the command for the target Mac.

| Target | Build command | Output in `.build` |
| --- | --- | --- |
| Apple silicon | `python3 scripts/build-portable arm64` | `Lantern-<version>-AppleSilicon.zip` |
| Intel | `python3 scripts/build-portable x86_64` | `Lantern-<version>-Intel.zip` |

The original `python3 scripts/build-intel` command still builds the Intel ZIP. Each build bundles a verified standalone Python runtime, checks the [wheel hashes](engine/requirements-portable.txt) and model hashes, validates native libraries and writes the ZIP with its SHA-256 file. Both builds include the [upstream notices](Resources/Notices/README.txt). The adapted faster-whisper module accepts PCM arrays from Lantern’s native audio path. Neither build installs the app.

## Install from source on Apple silicon

Tested on Apple silicon running macOS 14.4 with the Xcode 15.4 toolchain and Python 3.13. Use a Mac with macOS 14 or later, the macOS 14.5 SDK or newer, Python 3.13 with venv and about 3 GB of free storage. Run the following from the repository root.

```sh
PYTHON=python3.13 scripts/setup
scripts/build
```

You can run the [automated checks](#verification) without opening the app. Before launching with `open .build/Lantern.app`, back up any old transcripts you want to keep. The development build uses the same legacy Sessions folder as the installed app and removes verified legacy files on launch.

The build fetches a checksum-pinned dictionary once and caches it under `.build`. The first command downloads Python dependencies and checks the language model files against committed SHA-256 digests. The build creates an ad hoc signed app for local use. You can copy it to your Applications folder. Keep the Python installation used at build time. The app bundles the libraries and models, and launches that external Python interpreter in isolated mode. If you replace Python or move to another Mac, rebuild locally. A new build may need recording permission again.

## What stays on the Mac

- ScreenCaptureKit supplies the Mac audio mix, including speech from other apps. Lantern registers only an audio output. It does not request microphone input, read screen images or change system volume.
- Listening uses local models and private process pipes. No account, API key, remote transcription service or local network server is needed.
- Audio stays in memory. Lantern writes a transcript only when you explicitly export it. No audio, video, window titles or device identifiers are included. The app sends nothing to an agent. Choose a local folder if you want to avoid cloud sync.
- On launch, Lantern checks its old Sessions folder. It removes verified transcript files from versions 1.1–1.4. Only the latest eligible caption under 24 hours old can appear, with its remaining time. It leaves unrelated files alone. If an old file cannot be safely verified or removed, check **Reading settings** and review the folder in Finder.
- Lantern also remembers window and reading preferences. Text you explicitly copy goes to the system clipboard. Copies and backups outside the app are outside Lantern.
- Protected players may block capture. If only one player stays silent, try an ordinary local video to check the system audio permission.

## Timing and language quality

See the [Mandarin input evaluation](docs/mandarin-evaluation.md) and [video test results](docs/speech-evaluation.md) for English and South Korean speech at different speeds and noise levels. The tests measure speech recognition, caption timing and whether the Mandarin keeps the original meaning.

Lantern can begin checking the language during a possible pause. If speech continues, it checks the complete phrase before showing the caption. See [playback speed and accuracy](docs/playback-speed.md) for how to compare two builds.

Lantern waits for a short pause. During continuous speech it looks for a quieter boundary within a window of about 4.35 seconds. Recognition and translation add time after that. Captions follow playback in short phrases and do not use a player's exact timestamps. Under sustained load, the worker can skip old audio to catch up and display a warning.

For Mandarin speech, Lantern normally uses the local X-ASR recogniser, including when finishing the last phrase. If a live backlog builds up, it can reuse the multilingual detector’s audio features with Whisper instead. In both cases the recognised words go straight to pinyin and the dictionary. The English translation is generated separately. Homophones such as 他 and 她 can be indistinguishable in speech, and names, split sentences or prices can be mistranslated.

For English speech, Lantern checks up to three possible readings of each clip. If two readings sound nearly as likely and differ by a single word, Lantern can use the last clear line to help decide. For example, after “The brakes are squeaking”, “check the brakes” may make more sense than “check the breaks”. The replacement must also be one of the original audio candidates. The check avoids changing digits, common number words, negations and apparent names.

The worker can reuse the last clear English line when the next phrase arrives. It skips that context after a language switch, a gap of at least two seconds, dropped speech or a new listening session. A corrected line does not guide the next correction.

If the Mac falls behind, Lantern can process two adjacent phrases together and show them in one caption. To catch up it can also reuse the multilingual speech model for English. This saves a second pass over the audio and can reduce accuracy. After Stop, the worker finishes remaining English lines with its usual English model. This is automatic and requires no new permissions.

Lantern recognises some idioms, slang and short replies. “It's a piece of cake” can become **这太简单了！** when something is easy, or **这是一块蛋糕。** in a conversation about dessert. A setback such as missing the last train can make “Oh, great” come out as **这下可好了！** Lantern uses the words and recent context for these cues. It cannot reliably recognise sarcasm from a voice alone.

Fast dialogue, accents, overlapping voices and background music can cause omissions or incorrect words. Translation can add words or miss context, particularly at a cut. Pinyin is generated from the displayed Chinese with dictionary tones and syllable spacing. Characters with several readings and changes in spoken tone can differ from the display.

## How it works

1. [SystemAudio.swift](Sources/SystemAudio.swift) converts playback to signed 16 kHz mono PCM. [CaptionWorker.swift](Sources/CaptionWorker.swift) sends it to the worker without blocking the capture callback.
2. [audio_frames.py](engine/audio_frames.py) uses Silero to find speech. [worker.py](engine/worker.py) detects the language with multilingual Whisper, then applies the [source-specific translation rules](docs/architecture.md#from-speech-to-study-text). English uses Whisper base.en and [conversation.py](engine/conversation.py). Korean uses multilingual Whisper, [korean.py](engine/korean.py) and QuickMT. Mandarin uses [X-ASR](https://huggingface.co/GilgameshWind/X-ASR-zh-en) with [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), OpenCC and [mandarin.py](engine/mandarin.py). Argos and QingYi translate between English and Chinese. [rendering.py](engine/rendering.py) derives tone-marked pinyin from the final Mandarin.
3. [Session.swift](Sources/Session.swift) handles start, stop, errors and temporary captions. [ListeningLimit.swift](Sources/ListeningLimit.swift) enforces the hourly cutoff in the audio callback. [TranscriptStore.swift](Sources/TranscriptStore.swift) handles migration of older files. [CurrentCaption.swift](Sources/CurrentCaption.swift) shows the current sentence and its timestamp.
4. [MandarinDictionary.swift](Sources/MandarinDictionary.swift) uses the Mac’s Chinese word tokenizer and a local read-only SQLite index. The [dictionary builder](scripts/dictionary.py) converts a verified snapshot of [CC-CEDICT](https://www.mdbg.net/chinese/dictionary?page=cc-cedict) by MDBG and its contributors. The adapted dictionary data is distributed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) with [attribution and a description of changes](Resources/Notices/CC-CEDICT.txt). Lookup works offline and sends no captions to a server.

[Model setup](scripts/models.py) pins the [English Whisper conversion](https://huggingface.co/Systran/faster-whisper-base.en/tree/3d3d5dee26484f91867d81cb899cfcf72b96be6c), [multilingual Whisper](https://huggingface.co/Systran/faster-whisper-base/tree/ebe41f70d5b6dfa9166e2c581c45c9c0cfc57b66), the [INT8 conversion](https://huggingface.co/value-productions/quickmt-ko-en-int8/tree/b56ae67661cc5d662eb8ebee528adc998cd671b3) of [QuickMT Korean to English](https://huggingface.co/quickmt/quickmt-ko-en), [QingYi-MT-140M](https://huggingface.co/maximeIci/QingYi-MT-140M/tree/771fd312d54e50d406773ac18e44c28de602ebff) and both directions of Argos Chinese–English 1.9. See the [bundled notices](Resources/Notices/README.txt). The Argos package credits Jörg Tiedemann and Santhosh Thottingal, *OPUS-MT — Building open translation services for the World* (EAMT 2020). The original OPUS models are licensed under CC BY 4.0. Their attribution is retained in `models/translate/README.md` and `models/mandarin/README.md`. Models and dependencies have their own licences and are excluded from the source repository.

## Verification

Run these checks after setup and build. Rebuild after engine changes so the packaged tests exercise the latest code. `scripts/test-history` includes synthetic audio conversion, session, mode, migration and export checks. The playback test streams synthetic English through the Swift pipes and packaged models. The three-language test uses the local Samantha, Yuna and Tingting voices to check all six switch directions, Mandarin source text, English meaning and tone-marked pinyin through a single packaged worker. Both tests run silently and require no system audio capture. The translation check exercises the bundled models with invented text, including named references and the reverse translation direction.

```sh
.venv/bin/python -m unittest discover -s engine/tests -v
.venv/bin/python -m unittest Tests.test_dictionary -v
scripts/test-dictionary .build/Lantern.app/Contents/Resources/Dictionary.sqlite3
scripts/test-history
codesign --verify --strict .build/Lantern.app
scripts/test-playback
scripts/test-korean
scripts/test-translation
```

For a separate English accuracy check, run `.venv/bin/python -m Tests.evaluate_speech`. This generates 40 original lines in pairs at 165–240 words per minute using local macOS voices. It needs Samantha, Daniel, Karen, Moira, Rishi and Tessa. It uses Kate (Enhanced) if installed. Twelve lines include deterministic background noise. The script counts insertions, deletions and substitutions across 375 reference words, ignoring capitalisation and most punctuation. It counts differences such as “seven” and “7”. Voice versions and model runtimes can change results.

This check runs the full recognition path without a playback deadline. It measures English transcription on synthetic speech. It does not measure translation quality or predict accuracy on a particular show.

Test the extracted ZIP on the matching Mac. Rosetta can also run the Intel tests on Apple silicon. The playback script needs Python 3.13 in `.venv` to read a WAV file. If you skipped setup, run `python3.13 -m venv .venv` first.

```sh
export LANTERN_ARCH=arm64  # Use x86_64 for Intel.
archive=$(python3 scripts/version.py archive --arch "$LANTERN_ARCH")
(cd .build && shasum -a 256 -c "$archive.sha256")
destination=$(mktemp -d .build/verify.XXXXXX)
ditto -x -k ".build/$archive" "$destination"
app="$destination/Lantern.app"
codesign --verify --strict --deep "$app"
python3 scripts/check-portable "$LANTERN_ARCH" "$app"
scripts/test-history
scripts/test-dictionary "$app/Contents/Resources/Dictionary.sqlite3"
scripts/test-playback "$app/Contents/Resources"
scripts/test-korean "$app/Contents/Resources"
scripts/test-translation "$app/Contents/Resources"
```

To check live capture after granting access, play English dialogue, switch to Korean, then Mandarin and back to English. Confirm that the waveform reacts, the source label follows the speech and the dictionary still follows the latest Mandarin sentence. Check the final phrase after Stop, then use New session to start with an empty window.

To check the guide, narrow the caption panel and open the closed book in each mode. Switch tabs while captions arrive. Check that the panel stays the same size and that an earlier caption stays selected during review. Close the guide with **Esc**, reopen it and verify that it returns to the same tab. In Immersion, closing the guide should leave the caption’s English hidden until you reveal it.

To check zoom, start with the preview and select **Fit below video → Place strip only**. Try 70%, 100% and 150% in each reading mode, with the dictionary shown and hidden. Check that a long line scrolls to its end, and that a new one starts at the top. Hold a caption, zoom and return to live. Check **Restore window** and drag a side inward until the controls stack. The footer should remain above the Dock.
