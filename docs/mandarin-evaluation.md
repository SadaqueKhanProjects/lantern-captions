# Mandarin input in Lantern 1.11

Lantern identifies the spoken language of each phrase. For Mandarin, the on-screen characters follow the recognised speech, with Simplified Chinese spelling. The English line is a translation. Translating back into Mandarin could replace the very words the viewer is trying to learn.

## How often is a whole caption right?

On 24 short synthetic dialogue lines at normal speed, 23 had the correct Chinese characters and 16 passed every check. On 48 longer human recordings, 22 had the correct characters and 8 passed every check. The samples differ in length, topic and voice, so this comparison cannot isolate the effect of any one factor.

The expanded check used the installed Apple silicon version of [Lantern 1.11](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.11.0). The first 24 human recordings match the original evaluation below. Another 24 came next in the same archive under the same selection rules. Two macOS voices read 24 new everyday lines. All 144 audio trials produced Chinese, pinyin and English, with every caption labelled Mandarin.

| Input | Characters | Pinyin with tones | Faithful English | All checks passed |
| --- | ---: | ---: | ---: | ---: |
| Human recordings, normal speed | 95.4% | 95.3% | 14/48 | 8/48 |
| Human recordings, 1.25× with noise and echo | 90.1% | 90.7% | 6/48 | 2/48 |
| Same human prompts, correct text supplied | Given | 98.7% | 30/48 | 27/48 |
| Synthetic dialogue, normal speed | 99.5% | 96.5% | 22/24 | 16/24 |
| Synthetic dialogue, 1.25× with noise and echo | 99.0% | 97.0% | 21/24 | 16/24 |
| Same dialogue, correct text supplied | Given | 97.0% | 22/24 | 17/24 |

**Why the scores differ.** The percentages measure individual characters or syllables. Each is 100 × (1 − total edit distance / reference length). The recordings contain 1,325 reference characters and the dialogue contains 201. Punctuation, case and spacing are ignored. The final column requires a complete line with no character or pinyin edits and agreement that the English is faithful. The text control uses the entire reference, including punctuation, in the same pinyin and translation stages. It bypasses both recognition and the division into captions.

**Pinyin.** A separate AI reviewer wrote the reading key from the references without seeing Lantern's outputs. The main score accepts selected full and neutral tones, contextual tone changes for 一 and 不, and joined 儿 in 点儿. The strict score uses one reading per character after splitting joined 儿. On normal-speed human recordings the strict score was 93.7%, compared with 95.3% after accepting variants. These scores measure the displayed reading against a text key. They do not measure the pitch of the recorded speech.

**English.** Two AI reviewers independently graded 160 unique Chinese reference and English output pairs in different shuffled orders, without the test condition or recognised text. They agreed on 152 pairs. Faithful (F) allows paraphrases that keep meaning, tone and material details. Partial (P) preserves the gist but loses or adds important information. Lost (L) substantially changes or misses the central claim. Only two F ratings count as faithful. On the 48 normal-speed recordings the reviewers agreed on 14 faithful, 24 partial and 7 lost translations. They differed on 3. No human panel verified these ratings.

### Where errors arose

- **H40, hearing the words.** 白烟 (white smoke) became 白岩 (white rock). One character changed the English meaning.
- **D04, reading the characters.** 我得接个电话 was transcribed correctly. The app showed dé for 得, which should be děi in this use of “have to”.
- **D16, translating the sentence.** 换点钱 became “get some money” even with the correct text. The specific intent was to exchange money.
- **Sentence boundaries.** Of the 22 normal-speed human clips with exact characters, 9 had faithful English. Supplying the full reference increased that to 15. Each of the six recovered lines originally spanned two captions. Punctuation and formatting changed too, so this comparison cannot attribute the gain to splitting alone.

### Continuous playback

The 24 new recordings also ran as one 200.62-second MP4 at normal speed. The installed worker received the decoded audio in real time. It returned 47 Mandarin captions with no skip warnings. Median processing delay after speech was 758 ms and the maximum was 2,733 ms. Five captions exceeded two seconds. Across the continuous stream, 43 character edits and 48 pinyin edits in 681 units gave scores of 93.7% and 93.0%. Timing excludes startup, system audio capture and drawing. The worker can still miss or change words without issuing a warning.

### Review data

The [line-level scores](mandarin-scores.csv) contain no audio or viewer data. H01–H48 identify [Google FLEURS](https://huggingface.co/datasets/google/fleurs/tree/70bb2e84b976b7e960aa89f1c648e09c59f894dd/data/cmn_hans_cn) test recordings by filename. Attribution and licence are below. Added fields include readings, generated translations, edit counts and AI judgements. D01–D24 are original dialogue, alternating Tingting and Binbin at a requested rate of 172. The `clean` and `hard` audio conditions use the same AAC and challenge settings as the original evaluation. Each clip ran separately without a playback deadline. The `text` rows have zero audio captions. The `accepted_variants` column lists alternatives by one-based character position after removing punctuation. The CSV joins the outputs from each clip in order.

## Original recorded speech check

The offline check used public Mandarin read speech from [Google FLEURS, cmn_hans_cn](https://huggingface.co/datasets/google/fleurs/tree/70bb2e84b976b7e960aa89f1c648e09c59f894dd/data/cmn_hans_cn), [Conneau et al., 2022](https://arxiv.org/abs/2205.12446), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). No viewer recordings were used or included. Each set used short, unique prompts of up to ten seconds with Chinese text and ordinary punctuation, in archive order. The 24 test prompts did not occur in the development or synthetic sets.

The original speech was converted to mono 16 kHz PCM and encoded as MP4 with AAC audio. We decoded the videos, split the audio at known clip boundaries and passed each clip through the app's speech segmentation, language detection, transcription and translation. Character error rate (CER) counts insertions, deletions and substitutions in the displayed Chinese divided by the reference character count. It ignores punctuation and spacing. A line translated from a different input language gets no transcription credit.

| Test condition | Clips entirely identified as Mandarin | Character errors | CER |
| --- | ---: | ---: | ---: |
| Original recording through AAC | 24/24 | 25/644 | 3.9% |
| Same speech at 1.25× with noise and echo | 24/24 | 67/644 | 10.4% |

Each difficult clip combines faster tempo without pitch shift, filtered noise at 12 dB signal-to-noise ratio and a 25% echo delayed by 105 ms. All 48 trials produced English, characters and pinyin. The error rates measure the Mandarin transcription only. These clips are short read sentences. They do not establish accuracy on drama dialogue, overlapping voices, other Chinese languages, dialects, names or background music. Language detection is measured on Mandarin speech here, so the table cannot tell you how often English or Korean might be mistaken for Mandarin.

## Model choice

On 12 separate development clips (292 characters), multilingual Whisper with script conversion produced 59 character errors at normal speed. [X-ASR](https://huggingface.co/GilgameshWind/X-ASR-zh-en) with enough trailing silence to complete the final decoding windows produced 14. On 12 paired variants, four sped up, four with noise and echo, and four combining both, the counts were 92 and 30. The worker feeds zero samples immediately after each phrase to flush the decoder without waiting for silence in real time. When catching up, Lantern can reuse Whisper's existing audio features for a faster single pass.

These checks run without the live playback deadline. To score a local fixture, supply a folder with headerless signed little-endian 16 kHz mono PCM files and a `manifest.json` array. Each row needs `file`, `language` set to `zh`, and a Simplified Chinese reference in `text`. The script also accepts a SHA-256 digest in `sha256`.

```sh
.venv/bin/python Tests/video/score.py /path/to/fixture --resources .build/Lantern.app/Contents/Resources
```

## Switching and translation

The separate `scripts/test-korean` check sends eight synthetic phrases at playback speed through one packaged worker, without closing the audio stream between languages. It covers all six switch directions and checks the Mandarin source, English meaning and tone marks on selected words. It excludes system capture and drawing.

Twelve additional everyday phrases from two macOS Mandarin voices highlighted limitations. For example, the spoken pronoun tā can be written as 他 or 她. The recogniser selected the wrong written pronoun in one clip. The English model sometimes guessed a currency for a price. It also dropped the eating verb in a question ending in 吃什么？. Lantern now leaves the question mark off the translation model input for this pattern while preserving the original text in the caption and export. Flag doubtful lines and use original-language subtitles or matching audio to check them.
