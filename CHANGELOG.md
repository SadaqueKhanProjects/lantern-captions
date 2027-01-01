# Lantern change log

[Latest Mac downloads and checksums](https://github.com/SadaqueKhanProjects/lantern-captions/releases/latest) · [How to version a release](AGENTS.md#version-a-release)

## 1.17.2 (build 25)

- Use short pauses to start language detection sooner when the Mac is free. Reuse that work only when the confirmed audio matches exactly.
- Keep the same offline models, phrase boundaries and correction settings. Rapid speech and overlapping voices can still lead to errors.
- Add a video comparison tool for developers to check caption timing and text at different playback speeds.

## 1.17.1 (build 24)

- Keep Korean greetings, meal expressions and replies aligned with the rest of a caption. Use the previous turn to distinguish some offers to pay.
- Translate names and everyday Mandarin separately when they appear together. Keep the English, Mandarin, pinyin and dictionary tied to the assembled caption.
- Check close translation alternatives for missing times, questions, amounts and negatives. Skip incomplete results when a broken turn cannot be recovered.
- Reuse the existing offline models. Nuanced Korean conversation remains difficult, especially when a question or speaker is unclear.

## 1.17.0 (build 23)

- Choose an offline translator for Mandarin names, titles and organisations while keeping the original Mandarin and pinyin on screen.
- Handle more English offers and idioms, Korean greetings and honorifics, and short answers using the preceding line. QuickMT now translates general Korean dialogue into English.
- Keep the previous line in memory only briefly. Language changes and pauses reset the link. The added models make the download larger. Fast speech, sarcasm and specialist vocabulary can still give unreliable results.

## 1.16.1 (build 22)

- Keep both the question and the reply in the English line when Lantern recognises several Mandarin turns together.
- Use the previous Mandarin turn to clarify short answers, interrupted thoughts and some repeated names and titles. Chinese characters, pinyin and the dictionary still follow the recognised speech.
- Everything runs offline with the existing models. A language switch, a skipped caption or three seconds of silence breaks the link. Fast exchanges, names and specialised terms can still be mistranslated.

## 1.16.0 (build 21)

- Choose **Reading settings → Fit below video** and select a window. The subtitle strip follows the player’s lower edge and leaves the picture clear. Exit native full screen first.
- Use existing space, drag the player’s lower edge up yourself or choose **Make room & fit** with optional Accessibility access. **Place strip only** lets you arrange both windows manually.
- Keep your zoom, reading mode, dictionary and sentence navigation in a compact layout. Use **More controls** for settings and transcript tools. On narrow windows the dictionary opens on demand.
- **Restore window** returns Lantern to its previous size. Lantern tries to undo its own resize when you restore or quit if the player hasn’t moved or changed size.

## 1.15.0 (build 20)

- Choose **Reading settings → Fit below video** to place Lantern along the bottom of the screen. Use **Restore window** to go back. Wide windows put the translation beside the Mandarin and pinyin.
- Zoom captions from 70% to 150% with the **−** and **+** buttons, a trackpad pinch or **⌘−** and **⌘+**. Click the percentage or press **⌘0** to return to 100%.
- Zooming and fitting keep your selected caption, dictionary and transcript. Long sentences wrap and scroll.

## 1.14.0 (build 19)

- Click the **closed book** beside the pin in any reading mode to open **Mandarin essentials**.
- Follow the four tone curves, see how a sentence fits together word by word, and review questions and particles with Chinese, pinyin and English examples.
- Captions continue while the guide is open. You can return to the same topic until you quit Lantern. Close it with **×** or **Esc**.

## 1.13.0 (build 18)

- Show **Waiting for audio** after 30 quiet seconds. After five minutes, **Standby** stops streaming silence to the recogniser and keeps your current caption visible.
- Resume playback to wake Lantern. A short alert alone does not reset the inactivity timer.
- After ten quiet minutes, **Still watching?** gives you 60 seconds to respond. If you do nothing and playback stays quiet, Lantern stops automatically. The hourly check-in still needs a response even during continuous playback.
- Choose an Intel or Apple silicon ZIP on GitHub Releases. Both include the runtime, models and dictionary.

## 1.12.0 (build 17)

- Follow highlighted Mandarin words in **Natural** with pinyin above each word and an English definition below the sentence. The pace is estimated from each completed phrase. Turn off **Follow words** for manual study.
- Click a word to hold the caption, step through sentences with the arrows and choose **Back to live** to catch up. Listening continues while you read.
- Revisit the last 30 captions in memory while listening. Stop keeps only the latest by default. Choose **Keep transcript for review** before starting for longer review and export.

## 1.11.4 (build 16)

- Show recording permission instructions only when macOS denies the capture request. Other connection failures show their error details.
- Use **Show in Finder** to locate this copy of Lantern if recording is already enabled. Choose **Details** if a previous caption is visible.
- Allow another attempt after a stalled audio connection. A failed start keeps the previous review available until its usual expiry or quit.

## 1.11.3 (build 15)

- Start recognition sooner when a long turn reaches a distinct quiet break. Keep the existing timing for short replies and noisy pauses.
- Give common acknowledgements and brief answers to offers more natural Mandarin readings. Mark trailing thoughts with an ellipsis.
- Retry an unexpected ceremonial translation once when there is time. Keep the original transcript and respect the existing local processing and retention settings.

## 1.11.2 (build 14)

- Use the recent language as a hint for brief, ambiguous Korean and Mandarin replies, including after a short pause between speakers. Clear language changes still take effect immediately.
- Skip optional recognition work sooner when two captions in a row are running late. English recognition also skips duplicate audio preprocessing when the two models use matching settings.
- Keep unfinished pronouns and hesitations short when a speaker trails off. Transcript retention is unchanged.

## 1.11.1 (build 13)

- Choose **Lantern → About Lantern** to see the installed version and build. The app, ZIP and transcript exports now use the same three-part version as the release tag.
- Fixed a race that could interrupt captions when the worker skipped queued speech to catch up.
- Reduced duplicate audio processing and dictionary work. The dictionary and word-order note now share a lookup for the current caption.
- Preserved the final caption timeout when a late startup event arrives. The transcript format and retention settings are unchanged.

## Earlier releases

In builds 1–12 the app and ZIP omitted the final `.0`. Follow each tag for the original release notes and downloads.

| Version | Build | Main change |
| --- | ---: | --- |
| [1.11.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.11.0) | 12 | Mandarin speech with Simplified Chinese, pinyin and English |
| [1.10.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.10.0) | 11 | Optional session export and flagged lines for review |
| [1.9.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.9.0) | 10 | Speech adjustments for English and Korean and a single current caption |
| [1.8.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.8.0) | 9 | Automatic English and Korean detection |
| [1.7.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.7.0) | 8 | Review until the next session |
| [1.6.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.6.0) | 7 | Scrolling conversation |
| [1.5.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.5.0) | 6 | Temporary captions and hourly check-in |
| [1.4.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.4.0) | 5 | Learning, Natural and Immersion modes |
| [1.3.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.3.0) | 4 | Context for English speech recognition |
| [1.2.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.2.0) | 3 | Word dictionary beside the caption |
| [1.1.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.1.0) | 2 | Current and History views |
| [1.0.0](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.0.0) | 1 | First self-contained Intel download |
