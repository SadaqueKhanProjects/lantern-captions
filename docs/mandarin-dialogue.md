# When the Mandarin is right but the English is wrong

The English translator in Lantern 1.16.0 saw just one audio window at a time. A reply could lose its question, and two speakers could be translated as one. Lantern 1.16.1 uses a small set of rules and the same offline translation model. It has no knowledge of a show's plot or cast.

## What changed in the sample

On 34 deliberately challenging blocks from *All Rise* episode 6, correct Chinese still left plenty of room for English errors. The counts below require **both** reviewers to accept a block. The two rows use the same dialogue with different punctuation, each reviewed separately.

| Chinese supplied to the translator | 1.16.0 | 1.16.1 | Both preferred the update |
| --- | ---: | ---: | ---: |
| Without punctuation | 10/34 | 15/34 | 10/34 |
| With subtitle punctuation | 16/34 | 20/34 | 9/34 |

Across all 453 blocks without punctuation, **18 English outputs changed**. In eight, removing the previous turn changed the new result. The other ten improvements came from separating turns within one block. Both reviewers preferred all 18 changes. The other 435 outputs were unchanged. On the 223 additional cues and 116 market cues, only three changed. This is a targeted fix, and most of the gains came from the original development sample.

The initial attempt split short asides away from the sentences they qualified. Reviewers preferred the old translation on six punctuated blocks. Keeping those asides together resolved the regressions on this sample. Names, who did what to whom, and legal terms still caused errors, especially in long multi-speaker blocks.

An example from [All Rise, episode 6, around 23:20](https://www.youtube.com/watch?v=WnopDCzwGl4&t=1400s) concerned someone leaving a competition. With the preceding turn available, the English used *leave* instead of *walk*. In a [student interview](https://mandarincorner.org/university-student-talks-about-her-life-and-her-future/), the previous line about shopping helped distinguish having enough to spend from having lots of flowers.

## How to interpret the numbers

- **Input.** The comparison used 453 timed blocks from ten videos. We supplied the Chinese text directly to isolate translation from recognition. A block can contain several speakers or last longer than Lantern's live audio window. The subtitle tracks can also paraphrase the speech.
- **Method.** On an Apple M1 MacBook Air, both versions used the bundled Mandarin tokenizer and int8 CPU translator with beam size three and two threads. We removed common punctuation and spaces to stress dialogue boundaries, then repeated the drama sample with punctuation retained. We reset the previous turn on gaps of at least three seconds, omitted sections and video changes. We also ran the new translation without the previous turn to distinguish its effect from splitting the current line.
- **Review.** For each comparison, two AI reviewers independently saw randomized A/B translations, the Chinese, the adjacent turn where available and the publisher's English where available. They scored all 34 drama blocks under both conditions and only changed outputs elsewhere. A pass requires understandable English preserving the essential meaning, roles, polarity and replies. Minor spelling differences are acceptable when the speaker or referent is clear. A preference for a translation can still mean it has errors.
- **Limits.** This is a development sample. We inspected failures and refined the rules on these clips, including a market exchange in which splitting the line reversed who offered a discount. Unchanged outputs outside the drama were not graded. These numbers cannot estimate overall accuracy or live playback speed. The reviewers are not independent human translators.

## Sample locations

| Source | Selection |
| --- | --- |
| [Tencent Video, All Rise episode 6](https://www.youtube.com/watch?v=WnopDCzwGl4) | 17 adjacent pairs matching Chinese and English time boundaries, favouring dialogue and questions. Pair starts in seconds were 128, 246, 373, 572, 618, 806, 914, 966, 1187, 1215, 1391, 1452, 1754, 1830, 1924, 2108 and 2253. |
| [Leaving a job](https://mandarincorner.org/i-quit-my-job-2/), [family expectations](https://mandarincorner.org/leftover-woman-2/), [marriage](https://mandarincorner.org/my-friend-got-married-2/), [time and life](https://mandarincorner.org/talking-about-time-and-life-2/), [student interview](https://mandarincorner.org/university-student-talks-about-her-life-and-her-future/) | 16 consecutive bilingual cues each starting at 77.458, 415.566, 99.847, 3.201 and 441.066 seconds respectively. Includes repeated speech. |
| [Health](https://mandarincorner.org/my-friend-likes-getting-her-period-2/), [divorce](https://mandarincorner.org/she-wants-divorce-because-no-sex-in-marriage/), [dating](https://mandarincorner.org/ten-things-chinese-girls-find-attractive-in-guys/) and different segments of the student and marriage interviews | 223 further bilingual cues in 29 runs of three or more, with each cue at most six seconds. No overlaps with the first sample. |
| [Market conversation](https://mandarincorner.org/a-walk-to-a-chinese-wet-market/) | 116 cues from 43.867 to 334.919 seconds. Excluded missing or unintelligible lines and one aside. Judged directly against the Chinese. |

## Speech check

We separately streamed 15 invented clips (33.7 seconds including pauses) from the macOS Tingting voice at 164 words per minute in real time into each checkout's worker. Both returned 16 Mandarin captions before the stream closed. All 16 had identical recognition text, Simplified Chinese and pinyin across versions. Eight English lines changed. In two windows the new version recovered a negative reply that the earlier version dropped.

On this M1 the final run had 550 ms median and 644 ms maximum reported caption lag, measured from the end of each speech segment. During an earlier run with concurrent translation work, median lag was 737 ms and the maximum reached 982 ms. It is not a speed comparison or a test of live YouTube capture. The recogniser still heard a spoken 她 as the identical-sounding 他. The translation followed the recognised pronoun.

For repeatable examples without third-party transcripts, run `.venv/bin/python -m unittest engine.tests.test_mandarin engine.tests.test_worker.MandarinTests`. The [earlier speech benchmarks](mandarin-evaluation.md) measured a different release and different inputs.
