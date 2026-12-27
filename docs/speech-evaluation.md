# English and South Korean video speech in Lantern 1.9

Korean transcription improved on this small set. English was close to 1.8 overall, with some regressions. The largest remaining risk for learners is a fluent but incorrect translation. A recogniser can get nearly all the characters right while changing the name, subject or cause of an event.

## Recorded voices

Each of 48 English and 24 South Korean recordings appeared twice in H.264 videos with 48 kb/s mono AAC audio. Each recording had one original and one harder version. The three equally sized challenge groups used 1.25× pitch-preserving tempo, filtered noise at 12 dB signal-to-noise ratio with a 105 ms echo, or both. The two versions of a line share a reference. These 144 trials come from **72 recordings**.

| Speech | Condition | 1.8 errors | 1.9 errors | Clips with a caption, 1.8 → 1.9 |
| --- | --- | ---: | ---: | ---: |
| English | Original | 30/387 (7.8%) | 28/387 (7.2%) | 48 → 48 of 48 |
| English | All harder clips | 75/387 (19.4%) | 74/387 (19.1%) | 47 → 47 of 48 |
| Korean | Original | 220/630 (34.9%) | 124/630 (19.7%) | 23 → 24 of 24 |
| Korean | All harder clips | 362/630 (57.5%) | 233/630 (37.0%) | 21 → 23 of 24 |

| Challenge | English word error, 1.8 → 1.9 | Korean character error, 1.8 → 1.9 |
| --- | ---: | ---: |
| Faster | 10.4% → 9.0% | 43.6% → 20.7% |
| Noise and echo | 23.7% → 22.9% | 56.0% → 34.0% |
| Faster with noise and echo | 24.6% → 26.2% | 69.4% → 52.1% |

**How to read this.** Lower is better. Word and character error rates sum substitutions, insertions and deletions over all reference words or characters. Unrecognised turns count. English ignores case and most punctuation, but digits and spelled-out numbers differ. Korean counts Hangul syllables, Latin letters and digits, ignoring spaces and punctuation. Korean is scored before translating. The units differ across languages. Neither metric measures Mandarin accuracy.

**Scope.** The English set uses one audiobook passage per speaker, from both test-clean and test-other. Original rates span approximately 95–258 words per minute. The Korean set uses the 24 shortest distinct validation prompts with parallel translations. The speaker metadata labels 20 recordings male and four female. These are read voices with no regional dialect labels in this test. They do not establish performance on spontaneous dialogue, overlapping speakers or a particular drama.

**Selection and limitations.** Odd recording numbers in the first set were used for tuning. On the 12 even Korean clips reserved for validation, character errors fell from 142 to 84 out of 324 on originals and from 183 to 150 out of 324 on challenges. Repeated English sentences prompted further changes after the even English clips and a second set of 24 speakers were checked. All English results are therefore development measurements. On the second set, original English errors went from 9 to 6 out of 199 words, but challenge errors rose from 37 to 43. There is no consistent English improvement across conditions.

## Did the Mandarin preserve the meaning?

One AI reviewer per language compared outputs in shuffled order without version labels, using the original text as the reference. Full credit required the central claim, negation, relationships and material details to survive. Partial means some information survived with a material error or omission. Missing or misleading output scored zero. Each row shows **full / partial / lost**. These are qualitative judgments on small paired subsets, with no independent human rating.

| Source subset | Condition | 1.8 | 1.9 |
| --- | --- | ---: | ---: |
| 24 additional English speakers | Original | 16 / 6 / 2 | 15 / 8 / 1 |
| Same English speakers | Harder | 9 / 7 / 8 | 8 / 6 / 10 |
| 12 reserved Korean recordings | Original | 0 / 5 / 7 | 0 / 6 / 6 |
| Same Korean recordings | Harder | 0 / 1 / 11 | 0 / 3 / 9 |

For instance, a Korean sentence about an explosion **caused by** a collision became a statement that both events were large. Names and numbers were especially fragile. Korean passes through English on its way to Mandarin, so errors can compound. The presence of characters and pinyin was checked separately. Pronunciation accuracy was not scored.

## Short dialogue and accents

A separate local check used 40 synthetic English lines across seven macOS voices for US, UK, Australian, Irish, Indian and South African English. Rates ranged from 165 to 240 words per minute. Twelve lines had added noise. Word errors went from 41 to 40 across 375 words. The harder subset stayed at 33/273. The voices read different material, so their results cannot rank accents.

On 24 short synthetic Korean lines, character errors fell from 10/198 to 4/198. In 1.9, 23 of 24 were detected as Korean. A question about lying became **你为什么要骗我？** and a request to wait became **稍等一下。** A short negative reply was mistaken for a name and a question about the time was wrong. The dialogue samples are easier than the human recordings and include familiar expressions. They were evaluated as isolated PCM clips.

## Real-time playback

A 39.5-second video alternated four English and four Korean recordings across the four conditions. AVFoundation decoded the MP4. The Swift runner delivered its samples at playback speed through Lantern's normal worker pipe on Apple silicon. The 1.8 baseline covered all eight turns in both runs, with median delays of 2.83 and 0.98 seconds. The maximum delays were 5.07 and 1.13 seconds. This variation makes narrow speed comparisons unreliable. The [1.9 release notes](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.9.0) include live checks of the release worker.

Delays are measured per caption from the worker's estimate of speech end. They exclude startup, system audio capture and drawing the window. The runner reads only the MP4, with no private media or microphone input.

## What changed

Quiet audio gets bounded gain before speech detection and recognition. The worker leaves digital silence alone. It keeps short hesitations together and looks for a quiet boundary after roughly three seconds of uninterrupted speech, allowing up to 4.35 seconds before a cut. This can delay the first caption during a monologue. Silence before and after speech is represented at the model's log-Mel noise floor. The English model uses a consistent 1,200-frame input. Shorter inputs caused repetitions in testing.

If playback is already behind, the worker can reuse the multilingual model's analysis of the same audio for English, saving a second encoder pass. On the 48 English recordings, deliberately forcing this fallback on every clip resulted in 44/387 original and 98/387 challenge word errors. The 1.8 overload path produced 32/387 and 83/387 respectively. For this reason 1.9 checks the live queue and elapsed time after detection. A slow detection step alone no longer switches models while the overall budget is available. Once the audio pipe closes, the worker uses the dedicated model for remaining English speech. The main table above uses normal recognition in both versions.

## Reproduce the video checks

Use the [source setup](../README.md#install-from-source-on-apple-silicon) on a Mac. Run from the repository root. The optional download retrieves public speech for testing. The app itself never downloads these recordings. Use fresh local folders. Fixture manifests, audio and optional reports include the test material and belong under the ignored `.build` directory.

```sh
T=.build/video-evaluation
Tests/video/bench download "$T"
.venv/bin/python Tests/video/video_sets.py "$T"
Tests/video/bench download "$T/extra" --language confirm
.venv/bin/python Tests/video/video_sets.py "$T/extra" --language en

.venv/bin/python Tests/video/score.py --out "$T/results.json" \
  "$T/en-original" "$T/en-challenge" "$T/ko-original" "$T/ko-challenge"
.venv/bin/python Tests/video/score.py --out "$T/extra/results.json" \
  "$T/extra/en-original" "$T/extra/en-challenge"
Tests/video/bench play "$T/mixed/test.mp4" .build/Lantern.app/Contents/Resources
```

For the baseline, use `--resources` with a trusted 1.8 app's `Contents/Resources` directory and a different output name for each score command. Use `--split odd` or `--split even` to repeat the split. The offline scorer imports each worker with the development environment and the matching model files. It uses decoded AAC clips, resets context between clips and disables clock-based degradation so machine load does not select a different decoder. It counts edits over the whole clip even if the worker splits it. Combine sets by summing edits and units before dividing. The timed test uses the actual isolated interpreter and live queue, with no forced quality settings.

**Attribution.** English excerpts come from [LibriSpeech](https://www.openslr.org/12/) by Panayotov and colleagues. South Korean speech and parallel references come from [Google FLEURS](https://huggingface.co/datasets/google/fleurs) by Conneau and colleagues. Both are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The tools convert recordings to mono 16 kHz PCM, apply the variations described above and encode videos with an original level meter. [The downloader](../Tests/video/download.py) pins the data and verifies the resulting manifests.
