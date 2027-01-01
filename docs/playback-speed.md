# Measuring Lantern at different playback speeds

Start with normal speed when studying dialogue. Faster playback compresses both syllables and the gaps between speakers. Even a caption that arrives promptly can contain a misheard word. See the [1.17.2 release measurements](https://github.com/SadaqueKhanProjects/lantern-captions/releases/tag/v1.17.2) for the sample, hardware and limitations.

## Compare two builds

Use the [source setup](../README.md#install-from-source-on-apple-silicon) and a short MP4 with speech. Use only trusted app bundles because this command runs their workers. Keep recordings outside Git. The [speech evaluation guide](speech-evaluation.md#reproduce-the-video-checks) describes a public fixture with a known transcript.

```sh
Tests/video/bench speed .build/video-evaluation/mixed/test.mp4 \
  ".build/previous/Lantern.app/Contents/Resources" \
  ".build/Lantern.app/Contents/Resources" \
  --speeds 1 1.25 1.5 2
```

The four speeds shown are the defaults. The command accepts values from 0.5 through 2. AVFoundation decodes the input. The runner adjusts tempo with pitch preserved, including the pauses, and makes one H.264/AAC test video per speed. Each worker receives the same decoded samples through the Swift bridge on a 10 ms schedule. The first build alternates at each speed. Temporary video and PCM files are removed when the tool exits normally.

## Read the results

Each JSON line summarises one speed. Compare both builds at the **same speed**.

- `medianLagMs` and `p95LagMs` measure time from the last detected voiced frame until the worker produces the caption. The 95th percentile uses nearest rank. With fewer than 20 captions this is the slowest line. `overOneSecond` counts delays above 1,000 ms.
- A long utterance still takes time to speak. To estimate delay from its first voiced frame, add `speechDurationMs` to `lagMs` in the individual events from `bench play`. Neither measure includes screen capture, video rendering, app startup or drawing the caption.
- Check `captions`, `warnings` and `merges` together. Merges count extra phrases folded into a caption. A missing warning cannot prove all speech was recognised. Pauses and segmentation change across speeds.
- `sameCaptions` compares ordered source language, transcript, English, Chinese, pinyin and literal text. `sameRecognizers` compares decoder labels. `sameGrouping` compares the per-caption counts of merged phrases. Text agreement alone does not establish translation quality.
- Use reference transcripts to count English word edits and Korean and Mandarin character edits separately. See [normalisation](../Tests/video/score.py). Review translations separately with the preceding dialogue. The speed command deliberately prints no transcript.

Repeat with reversed order if results vary. Keep the Mac's power state and background load similar. The [live quality budget](architecture.md) can change which recognition and translation passes finish in time. Comparing the same builds under different workloads can therefore change both text and delay.
