# Translation checks for Lantern 1.17.0

The biggest gain in this test was in a legal drama with recurring names. Results for unscripted Mandarin were unchanged. Korean dialogue is still difficult, especially when recognition loses a title or two translations must preserve an implied subject.

## What counted as a pass

On an M1 MacBook Air running macOS 14.4, we supplied text in place of speech recognition and ran the actual offline caption worker with full translation time available. The baseline was 1.16.1. We checked that the original source stayed intact, spoken Mandarin stayed on the study line and the emitted pinyin matched the renderer. This checks consistency. It cannot establish whether each pronunciation was correct.

Two AI reviewers independently scored shuffled pairs without version labels. Both had to accept the meaning, speaker roles, key details, question or answer and polarity. Natural paraphrases, minor spelling differences and appropriate fragments were allowed. A Korean item required **both English and Mandarin** to pass. These are small, deliberately difficult samples. They are unsuitable for estimating accuracy across all videos.

### Fresh examples

A separate author generated these 64 original captions without seeing the code or test results. We froze the translation rules before scoring them with a new pair of reviewers. The sample emphasises names, professional roles, implied meaning and conversational replies.

| Source and output | 1.16.1 | 1.17.0 |
| --- | ---: | ---: |
| Mandarin → English | 11/32 | 13/32 |
| Korean → English and Mandarin | 1/16 | 3/16 |
| English → Mandarin | 6/16 | 6/16 |

Some occupational titles were misread and specific Korean offers still turned into unrelated statements. A score of 3/16 on the Korean challenges warrants more testing before relying on the app for nuanced dialogue.

### Development examples

These examples informed model selection and the routing rules. The final outputs were compared by exact text with previously blinded alternatives and inherited the scores of identical text. This gives a useful regression check but favours decisions made on these examples.

| Source | 1.16.1 | 1.17.0 |
| --- | ---: | ---: |
| [All Rise, episode 6](https://www.youtube.com/watch?v=WnopDCzwGl4), Mandarin | 19/34 | 26/34 |
| Mandarin Corner, previously studied sections | 12/29 | 12/29 |
| Mandarin Corner, additional sections | 43/77 | 43/77 |
| Original Korean examples | 6/24 | 13/24 |
| Original English examples | 14/24 | 15/24 |

We used the [17 timed pairs](mandarin-dialogue.md) from the drama with punctuation, resetting context between pairs. The interview cues came from [Marriage](https://mandarincorner.org/my-friend-got-married-2/) (32–39 and 102–106, then 59–64) and [University life](https://mandarincorner.org/university-student-talks-about-her-life-and-her-future/) (110–125, then 53–71, 73–94, 204–216 and 250–266). Each contiguous run started with empty context. The two sets share speakers. The English and Korean development examples were separate lines. No show audio or subtitles are distributed with Lantern.

## Why more than one model

An initial comparison on the drama favoured [QingYi](https://huggingface.co/maximeIci/QingYi-MT-140M) by 21 to 19. In a subsequent blind review of complete caption outputs, selecting QingYi for every Mandarin line scored 17/34 compared with 19/34 for the baseline. On the 77 additional interview cues it scored 34/77 compared with 43/77. Reviewer judgements varied across rounds. We retained Argos for ordinary speech and limited QingYi to cues such as titles and possible names. One name repeated across a caption was more consistent. Incorrect speaker attribution still occurred.

[QuickMT](https://huggingface.co/quickmt/quickmt-ko-en) improved Korean-to-English translation in the initial comparison. Direct Korean-to-Mandarin trials with [M2M100](https://huggingface.co/jncraton/m2m100_418M-ct2-int8) were slower and sometimes introduced unrelated people. Only supported Korean expressions skip the English step. For English input there was no clear reason to replace Argos. A second pass with QingYi is limited to specific detectable problems and the live time budget.

## Streaming check

We fed the same 45.2 seconds of synthetic English, Korean and Mandarin speech at normal speed to the two local workers. Both emitted all 20 captions, identified the language on all 20 and matched 18 source lines ignoring case, spacing and punctuation. Two Korean phrases were misheard, including a professional title. Neither translator could reliably recover those words.

| Worker delay after the speech segment | 1.16.1 | 1.17.0 |
| --- | ---: | ---: |
| Median | 580 ms | 564 ms |
| Longest | 754 ms | 782 ms |

This single run excludes system capture and screen drawing. Timing varies with hardware and load. It cannot establish a speed improvement or live YouTube performance. Run [the packaged checks](../README.md#verification) for reproducible, invented dialogue and model smoke tests. The [engine tests](../engine/tests/test_language_routes.py) cover question context, language changes, rejected phrases, repairs and preserving the source.
