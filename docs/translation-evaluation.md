# Translation checks for Lantern 1.17.1

We compared the final assembled English and Mandarin captions with 1.17.0 on an M1 MacBook Air. We supplied written speech in place of the recogniser, with the normal offline models and full translation time available. The original source and the pinyin generated from the final Mandarin were checked on every item. These checks do not measure live video accuracy or independently verify each pronunciation.

## Multiple sentences in one caption

Two AI reviewers scored shuffled pairs independently, without version labels. A pass required both to accept the meaning, roles, names, timing, question or answer, negation and other key details. Korean required both English and Mandarin to pass. The reviewers allowed natural paraphrases and minor awkwardness.

| Source | Development, 1.17.0 → 1.17.1 | Fresh examples, 1.17.0 → 1.17.1 |
| --- | ---: | ---: |
| Mandarin | 16 → 16 of 28 | 10 → 11 of 20 |
| Korean | 11 → 13 of 28 | 2 → 3 of 20 |
| English | 22 → 22 of 28 | 14 → 14 of 20 |
| **Total** | **49 → 51 of 84** | **26 → 28 of 60** |

Both sets used invented dialogue. The first informed development. A separate author produced the second set without seeing the code or earlier data. It emphasised multiple sentences, professional titles, brand names, Korean courtesies and meals, English negatives and time expressions. A final correction to the alternative-selection rules changed one development caption, which both reviewers rescored. All 60 fresh outputs stayed unchanged.

The improvement on the fresh sample was small. Most outputs were identical, including all 20 English examples. Korean could still lose a question or misinterpret a request to pay the bill. The results do not establish a general accuracy increase. The [assembly tests](../engine/tests/test_caption_assembly.py) exercise failure cases that this sample rarely triggered.

Median translation time on the 20 fresh Mandarin examples rose from 67 to 84 ms. The Korean median went from 125 to 119 ms and English stayed around 63 ms. These are single-run measurements of the translation stage with loaded models. Recognition, capture and drawing add time. Run the [packaged checks](../README.md#verification) for reproducible mixed-caption and playback tests.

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
