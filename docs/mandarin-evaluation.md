# Mandarin input in Lantern 1.11

Lantern identifies the spoken language of each phrase. For Mandarin, the on-screen characters follow the recognised speech, with Simplified Chinese spelling. The English line is a translation. Translating back into Mandarin could replace the very words the viewer is trying to learn.

## Recorded speech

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
