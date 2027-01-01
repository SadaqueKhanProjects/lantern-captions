# Follow a caption through Lantern

Start in [Lantern.swift](../Sources/Lantern.swift) for the window and app lifecycle, or [Session.swift](../Sources/Session.swift) for the state of a listening session. For build commands and targeted tests, see [AGENTS.md](../AGENTS.md).

```mermaid
flowchart TD
    App["Lantern · floating panel"] --> Session["Session · main actor"]
    Session -->|start worker| Bridge["CaptionWorker · Swift pipes"]
    Session -->|after ready| Capture["SystemAudio · ScreenCaptureKit"]
    Capture --> Gate{"ListeningLimit allows audio?"}
    Gate -->|yes| Bridge
    Bridge -->|PCM on stdin| Reader["audio_frames · boundaries and voice detection"]
    Reader --> Queue["feed · two waiting phrases"]
    Queue --> Decode["live_phrases → Models.caption"]
    Decode -->|JSON lines on stdout| Bridge
    Bridge -->|WorkerEvent| Session
    Session --> Screen["CaptionView · live or held line"]
    Screen -->|previous, next, latest| Session
    Screen --> Study["DictionaryLayout · word list and note"]
    Session --> Review["ReviewBuffer · retained text"]
    Review -->|explicit save after Stop| File["ReviewExport · local JSON"]
```

## Start and stop

| Phase | What has happened | What a change must preserve |
| --- | --- | --- |
| `idle` or `paused` | The panel can show a preview, migrated line or stopped caption. | Export requires a finished, nonempty review. |
| `loading` | Swift starts one isolated worker and waits for `ready`. | Keep the previous review while the models load. Reject callbacks carrying an old session ID. |
| `requesting` | [SystemAudio](../Sources/SystemAudio.swift) is starting capture. | A cancellation or denied permission must leave the previous review available. |
| `live` | The successful connection clears the old review and consumes the one-session opt-in. | The [listening gate](../Sources/ListeningLimit.swift) checks its deadline on each callback, even if the main actor is busy. |
| `finishing` | Stop closes the gate, stops capture and drains accepted writes. | Still accept the final caption. Finish the review only after completion or an explicit failure. |

### Inactivity and check-ins

- [PlaybackActivity](../Sources/PlaybackActivity.swift) scans mono PCM in 10 ms frames. The meter and worker can react to any audible packet. Extending the idle deadline takes 100 audible frames within three seconds, with gaps of at most one second. The rolling window stores timestamps only. Repeated isolated clicks cannot keep an earlier speech segment active forever.
- [ListeningLimit](../Sources/ListeningLimit.swift) runs the inactivity clock alongside the hourly confirmation. After 30 seconds without sustained audio, show waiting. After five minutes, stop forwarding silence. The worker flushes pending speech on its existing idle pipe boundary and blocks until audio returns. Keep the first audible packet and a 400 ms tail for short replies.
- [Session](../Sources/Session.swift) schedules the next visible change even when the player sends no callbacks. At ten quiet minutes or an hour since the last confirmation, whichever comes first, [CheckInPanel](../Sources/CheckInPanel.swift) displays a 60-second countdown. Sustained audio can cancel a silence prompt. Only **Keep listening** renews the hourly deadline.
- The callback checks the earliest deadline under the same lock before observing new sound. The clock advances through sleep. Expired prompts cannot prolong capture. A missed check-in uses the existing `inactivity` stop reason and drains accepted audio as usual.

## Two pipes and two queues

[CaptionWorker.swift](../Sources/CaptionWorker.swift) sends signed little-endian 16-bit mono PCM at 16 kHz. The capture callback never waits for inference. A serial writer accepts up to 20 outstanding writes. When full, the bridge skips new input and raises an input warning.

[worker.py](../engine/worker.py) starts a reader thread. [audio_frames.py](../engine/audio_frames.py) reads four 32 ms frames per full block, keeps voice detector history and cuts at pauses or a quiet boundary in long speech. The reader queues at most two waiting phrases. Live overload can evict old phrases. An index gap invalidates conversational context. A busy decoder can combine two adjacent phrases without waiting for more audio.

After about three seconds of continuous speech the segmenter can use a 96 ms gap instead of waiting for the full 4.35 s window. All three frames must be classified as non-speech and each must be at least 20 dB below the preceding half-second of audio. It keeps one quiet frame for the next phrase. Short turns and noisy gaps retain the usual pause rules.

At a likely pause, `Segmenter.preview` can already have exactly the audio that a confirmed cut would retain. A separate slot in `LiveQueue` offers this prefix only to a waiting decoder. Real work takes priority. The decoder releases the queue lock before computing features, the first multilingual encoding and language scores. No caption, language choice or conversation update happens here. On confirmation, `Models.detect` reuses the result once only if every sample matches. A continued sentence or a different cut goes through normal detection. A stale phrase or shutdown clears the cached result. This can cost extra inference on false pauses. [Compare playback speeds](playback-speed.md) when changing these rules.

An idle pipe flushes buffered audio after 320 ms and leaves the process running. Closing stdin signals Stop. The reader drains remaining work and the decoder stops rejecting stale phrases. The optional refinement budget and the finishing flag have different meanings. Stop still uses the dedicated English and Mandarin paths.

The live thresholds in [worker.py](../engine/worker.py) serve different purposes. `REFINE_LAG` budgets optional work. When a caption takes at least 1.4 seconds, the next continuous phrase can start optional work only during its first 700 ms after speech ends. Normal timing resumes after an on-time result or a break in context. `MAX_LAG` tests phrase age **before** inference. A long inference can still produce a larger `lagMs`. `context_gap` expires the English prompt after two seconds. Korean and Mandarin keep a language hint for up to three seconds. All three languages can use one earlier source turn for translation. A language switch or a dropped, stale or rejected phrase breaks the link.

The worker reserves stdout for one JSON object per line. Python emits `ready`, `caption`, `warning` and `error`. Swift emits `.finished` locally after the queued writes drain, the last JSON line completes and the process exits successfully. Keep diagnostics off stdout. [ReviewBuffer](../Sources/ReviewBuffer.swift) maps specific warning strings to export categories. Change the producer and consumer together.

## From speech to study text

[Models.detect and Models.caption](../engine/worker.py) choose a route for **each phrase**. When the last language still has enough support, it can break a tie on a short reply. A clear switch takes effect immediately. A close Korean/Mandarin decision can reuse the same features in a longer window if the time budget allows.

| Spoken language | Normal route | When behind |
| --- | --- | --- |
| English | Whisper base.en → English → conversational Mandarin | Reuse multilingual features and avoid seeding the next prompt. |
| Korean | Multilingual Whisper → Korean rules or QuickMT English → Mandarin | Reduce the search width. |
| Mandarin | X-ASR → Simplified Chinese → Argos or QingYi English gloss | Reuse multilingual Whisper to recognise the Chinese. |

The two Whisper models use the same audio preprocessing settings. English recognition can reuse the current phrase's log-Mel features from detection. Each model still pads its own input and runs its own encoder during normal playback. If the settings differ, both compute their own features. The features stay local to that caption and never enter the export.

Translation uses a separate variable, `Models.previous_turn`. English accepts a clear, unchanged base.en reading scoring at least −0.35, even if too short for a recognition prompt. Korean requires clear speech scoring at least −0.65. Both are limited to 128 characters. Mandarin retains the last successful turn up to 64 characters. The worker clears context before processing a new caption and only restores it after success. A gap of two seconds for English or three for Korean and Mandarin breaks the link, as does a language switch. Neither translated text nor an inferred subject feeds recognition.

- **Mandarin** goes straight to the study line after script normalisation. [mandarin.py](../engine/mandarin.py) can resolve a short answer, restore an omitted subject or clarify a repeated title for English. [MandarinSpeech.gloss](../engine/worker.py) separates up to three turns. Named references and follow-up pronouns can select QingYi with the initial token `<2en>`. Argos handles ordinary dialogue. Each model translates its group in one batch and the worker restores the original order. When only one model ran and time remains, the other can retry a broken turn. Two batches are the maximum. A failed part rejects the whole caption. Under backlog it uses one input and greedy decoding.
- **Korean** uses [korean.py](../engine/korean.py) to match whole turns, including some honorifics, social expressions and replies to negative questions. A confident match yields a `TranslationPart` containing both lines. In an exchange with up to three turns, the worker keeps resolved pairs together and sends only unresolved turns to QuickMT. Without a match it keeps the whole input unless the turns are separate questions. QuickMT encodes with its source vocabulary, appends the end marker and decodes with its target vocabulary. Its English output follows the English-to-Mandarin route without importing English conversation history.
- **English** uses [conversation.py](../engine/conversation.py) for idioms and answers to offers, permission requests and wellbeing questions. [rendering.py](../engine/rendering.py) batches remaining sentences through Argos. If time permits, one optional QingYi batch with `<2zh>` can repair copied English, missing time words or certain unrelated religious expressions. It rejects damaged replacements, changed digit sequences or missing common negatives. When a repair fails, Lantern keeps the first usable result. It rejects the whole caption if any turn is still corrupt.

The worker compares only candidates from the same model call. Within a score difference of 0.15 it can prefer a translation that preserves a question, time, number or negative. Scores are never compared across engines. When Korean maps directly to a paired translation, the English side bypasses further sentence splitting. Every part must have an explanation to emit an explicit literal line, otherwise Swift creates a word-order gloss from the assembled Mandarin.

All paths derive pinyin from the final Mandarin. The dictionary uses the same text. The study line and the original `sourceText` have distinct roles. These rules do not change the export schema or the recognition flag `contextAdjusted`. See the [translation comparison](translation-evaluation.md) and [routing tests](../engine/tests/test_language_routes.py).

When a language test fails, use [test_worker.py](../engine/tests/test_worker.py) for queue timing, detector decisions, recognition candidates and output. Use [test_conversation.py](../engine/tests/test_conversation.py) for idioms and context. For a full check with packaged models run [scripts/test-korean](../scripts/test-korean).

## Display and retention

- [CaptionPanel](../Sources/CaptionPanel.swift) handles window-local shortcuts and saves the pre-fit frame in memory. [PanelLayout](../Sources/PanelLayout.swift) sizes the regular panel after subtracting any sidebar. A caption area at least 824 points wide can use a 192-point content height. A narrower one needs 290 points for stacked controls.
- [VideoWindowPicker](../Sources/VideoWindowPicker.swift) passes an explicit window selection and the displayed plan to [SubtitleDock](../Sources/SubtitleDock.swift). [SubtitleLayout](../Sources/SubtitleLayout.swift) uses the display with the greatest overlap and calculates a strip inside its visible bounds. A paired strip hides the title bar. A manually positioned strip keeps it for dragging.
- [PlayerWindows](../Sources/PlayerWindows.swift) converts Quartz coordinates to AppKit points. Only a confirmed resize or undo uses Accessibility to write a size. The adapter checks process, window ID, unambiguous bounds, standard window type and resize support. The dock rechecks actual bounds before placing Lantern and remembers the adjustment only while the geometry matches. Its 600 ms task follows the selected window without resizing it. Restore and quit cancel the task.
- [SubtitleControls](../Sources/SubtitleControls.swift) shares the existing caption, preferences, dictionary selection and session navigation. The narrow dictionary is a temporary popover. Window identity and placement stay out of the worker, transcripts and exports.
- [CaptionZoom](../Sources/CaptionZoom.swift) shares the existing `size` preference across shortcuts, slider and buttons. Pinching previews a scale and saves it on release. Layout changes keep the same caption ID, so resizing does not reseat the review cursor or trigger transcription.
- [CaptionView](../Sources/CaptionView.swift) shows one line. [ReadingMode](../Sources/ReadingMode.swift) governs English visibility, reveal and clipboard behaviour. In Immersion a reveal belongs to one caption ID.
- [MandarinGuide](../Sources/MandarinGuide.swift) contains static examples and pitch curves. CaptionView keeps the selected topic in window state so it survives a new line or a closed popover. The guide has no access to the listening session or transcript.
- [DictionaryLayout](../Sources/DictionaryView.swift) owns the current lookup. [MandarinDictionary](../Sources/MandarinDictionary.swift) serialises tokenisation and SQLite access. [StudyGloss](../Sources/StudyGloss.swift) supplies context and word order. Ignore late results for replaced captions.
- [NaturalWords](../Sources/NaturalWords.swift) groups each pair by its matched ranges, including punctuation. If alignment fails, show the original text. [NaturalCaption](../Sources/NaturalCaption.swift) steps through known words by syllable count and phrase duration. This is a cancellable reading guide after recognition. It never blocks the worker or controls audio.
- [CaptionNavigationBar](../Sources/CaptionNavigationBar.swift) moves the session cursor. A nil cursor follows incoming captions. Clicking a word holds its caption ID. Timestamp ordering always uses the newest arrival. Copy, delete and flag act on the visible line.
- Default listening keeps the last 30 captions plus a held line in memory. Only the latest caption enters the default export buffer. Stop releases the temporary window after the final phrase drains. With whole-session review enabled, the cursor indexes the review directly. Each line expires after 24 hours. Starting a new capture successfully or quitting clears retained text. [TranscriptStore](../Sources/TranscriptStore.swift) handles legacy migration.
- [ReviewExport](../Sources/ReviewExport.swift) computes word meanings when saving, even for hidden fields. The session rechecks expiry before writing. The user owns that file independently of session cleanup. See [review fields and privacy](agent-review.md).

[SessionTests.swift](../Tests/SessionTests.swift) uses a fake source and worker to exercise phase changes and timeouts. [ReviewExportTests.swift](../Tests/ReviewExportTests.swift) checks the JSON contract and file handling. [MandarinDictionaryTests.swift](../Tests/MandarinDictionaryTests.swift) checks word ranges, readings, grammar and fallback behaviour against a built dictionary.

## Troubleshooting order

1. **No input** — Check permission, the capture phase and the sound indicator. The indicator samples amplitude. It cannot confirm that speech was detected.
2. **Missing lines** — Compare `audioInputOverrun` with `recognitionBacklog`, then inspect phrase timing and merged counts. Warning counts cannot tell you how many words were lost.
3. **Wrong meaning** — Compare a trusted reference with the selected language and raw source, then inspect each translation stage. A detector score measures language evidence. It cannot validate a transcription.
4. **Wrong reading or highlight** — Check the displayed Chinese, tone-marked pinyin, token boundaries and original string ranges in that order. Repeated words have different offsets.
