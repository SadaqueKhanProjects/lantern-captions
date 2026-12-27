# Lantern Captions

Watch an English video with **tone-marked pinyin**, Simplified Chinese and the original English in a floating Mac window. Lantern listens to system playback, so you can use a browser, a local player or headphones without installing a Chrome extension or changing the audio output.

<img src="docs/lantern.png" width="422" alt="Lantern preview showing Wǒ men jīn tiān qù nǎ lǐ, 我们今天去哪里 and Where are we going today?">

## Watch a video

1. Open **Lantern.app** and drag the title bar beside the video. The initial sample is a preview. Capture is off.
2. Click **Start listening**. On the first run, macOS may ask for recording access. Allow Lantern in **System Settings → Privacy & Security → Screen & System Audio Recording**. If prompted, quit and reopen Lantern, then start again.
3. Wait for **Listening** and play English dialogue. The waveform turns green when Lantern hears sound. Turn off other audio sources if their speech appears in your captions.
4. Click **Stop** to end capture immediately. An unfinished phrase may be lost. Closing the window quits Lantern.

| Control | Use |
| --- | --- |
| Pin | Keep the window above the player. Enabled by default. |
| Sliders | Adjust text size and background opacity. Hide English to test your recall, or hide characters to focus on pronunciation. |
| Clock | Review the last 50 captions. Listening continues while you read. **Clear** removes this history. |
| Copy | Copy the current pinyin, Chinese and English together to the system clipboard. |

The panel resizes from its edges. Long phrases shrink to fit, then scroll if necessary. If a full-screen player covers the panel, use a windowed player and place Lantern alongside it.

## Install from source

Tested on Apple silicon running macOS 14.4 with the Xcode 15.4 toolchain and Python 3.13. Use a Mac with macOS 14 or later, the macOS 14.5 SDK or newer, Python 3.13 with venv and about 2 GB of free storage. Run the following from the repository root.

```sh
PYTHON=python3.13 scripts/setup
scripts/build
open .build/Lantern.app
```

The first command downloads Python dependencies and checks the language model files against committed SHA-256 digests. The build creates an ad hoc signed app for local use. You can copy it to your Applications folder. Keep the Python installation used at build time. The app bundles the libraries and models, and launches that external Python interpreter in isolated mode. If you replace Python or move to another Mac, rebuild locally. A new build may need recording permission again.

## What stays on the Mac

- ScreenCaptureKit supplies the Mac audio mix, including speech from other apps. Lantern registers only an audio output. It does not request microphone input, read screen images or change system volume.
- Listening uses local models and private process pipes. No account, API key, remote transcription service or local network server is needed.
- Audio buffers and recent captions live in memory. Lantern saves window and reading preferences. Text you explicitly copy goes to the system clipboard.
- Protected players may block capture. If only one player stays silent, try an ordinary local video to check the system audio permission.

## Timing and language quality

Lantern waits for a short pause. During continuous speech it looks for a quieter boundary within a window of about 3.6 seconds. Recognition and translation add time after that. Captions follow playback in short phrases and do not use a player's exact timestamps. Under sustained load, the worker can skip old audio to catch up and display a warning.

Fast dialogue, accents, overlapping voices and background music can cause omissions. Translation can add words or miss context, particularly at a cut. Pinyin is generated from the translated Chinese with dictionary tones and syllable spacing. Characters with several readings and changes in spoken tone can differ from the display.

## How it works

1. [SystemAudio.swift](Sources/SystemAudio.swift) converts playback to signed 16 kHz mono PCM. [CaptionWorker.swift](Sources/CaptionWorker.swift) sends it to the worker without blocking the capture callback.
2. [worker.py](engine/worker.py) uses Silero speech detection, faster-whisper tiny.en, CTranslate2 with Argos English to Chinese, and pypinyin. The model receives individual sentences and a small set of isolated greetings has fixed translations.
3. [Session.swift](Sources/Session.swift) handles start, stop, errors and history. [CaptionView.swift](Sources/CaptionView.swift) draws the reading panel.

[Model setup](scripts/models.py) pins the [English Whisper conversion](https://huggingface.co/Systran/faster-whisper-tiny.en/tree/0d3d19a32d3338f10357c0889762bd8d64bbdeba) and Argos English to Chinese 1.9. The translation package credits Jörg Tiedemann and Santhosh Thottingal, *OPUS-MT — Building open translation services for the World* (EAMT 2020). The original OPUS model is licensed under CC BY 4.0. Its attribution is retained in `models/translate/README.md`. Models and dependencies have their own licences and are excluded from the source repository.

## Verification

Run these checks after setup and build. The last command uses the local Samantha voice to synthesize a short English sample under `.build`. It streams that sample silently through the Swift pipes and packaged models, leaving the input open to simulate a paused video.

```sh
.venv/bin/python -m unittest discover -s engine/tests -v
scripts/swiftc -warnings-as-errors Sources/SystemAudio.swift Tests/SystemAudioTests.swift -o .build/audio-tests
.build/audio-tests
codesign --verify --strict .build/Lantern.app
scripts/test-playback
```

On the development Mac, the 11 Python tests and native audio conversion checks passed. A 53.7-second test repeated the five-sentence sample seven times with half-second gaps through the installed worker. All 28 expected caption groups arrived. Median time from the estimated end of speech to the result was 1.36 seconds, with a 4.58-second maximum. These measurements exclude startup, system capture and window drawing. They do not establish accuracy on unfamiliar dialogue or performance in a particular player.

To check live capture after granting access, play a familiar English clip, pause it, resume, and stop Lantern. Confirm that the waveform reacts to playback, the three lines correspond to the dialogue, and no new captions appear after Stop.
