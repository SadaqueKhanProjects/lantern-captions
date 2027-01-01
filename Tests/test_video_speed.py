"""Speed report checks using invented worker events, without running models."""
import json
import unittest
from unittest.mock import patch

from Tests.video import speed


def caption(lag, **changes):
    line = dict(type="caption", lagMs=lag, sourceLanguage="en", sourceText="Hi", english="Hi",
                chinese="你好", pinyin="nǐ hǎo", recognizer="base.en", mergedPhrases=1)
    return {**line, **changes}


def playback(*events):
    return "\n".join(map(json.dumps, (*events, {"type": "finished"}))).encode()


class SpeedTests(unittest.TestCase):
    def test_nearest_rank_p95_and_threshold(self):
        lines = [caption(100 * n) for n in range(1, 21)]
        lines[0]["mergedPhrases"] = 3
        report = speed.summarize(playback({"type": "warning"}, *reversed(lines)))
        self.assertEqual(report.metrics, dict(captions=20, medianLagMs=1050, p95LagMs=1900,
                                             overOneSecond=10, warnings=1, merges=2))

    def test_no_false_agreement_on_missing_evidence(self):
        incomplete = caption(50)
        del incomplete["sourceText"]
        for output in [b"", json.dumps(caption(50)), playback(), playback(incomplete),
                       playback(caption(50), {"type": "error"})]:
            with self.assertRaises(ValueError):
                speed.summarize(output)

    @patch("Tests.video.speed.subprocess.run")
    def test_compare_sequences_ignores_timing_and_run_order(self, run):
        builds = [("after", "new"), ("before", "old")]
        for change, field in [({}, None), ({"sourceText": "Hey"}, "sameCaptions"),
                              ({"literal": "You good"}, "sameCaptions"),
                              ({"recognizer": "multilingual"}, "sameRecognizers"),
                              ({"mergedPhrases": 2}, "sameGrouping")]:
            outputs = iter([playback(caption(300, **change)), playback(caption(500))])
            run.side_effect = lambda *args, **kwargs: speed.subprocess.CompletedProcess([], 0, next(outputs))
            result = speed.compare("fixture.mp4", builds)
            self.assertEqual(result["before"]["medianLagMs"], 500)
            for key in ["sameCaptions", "sameRecognizers", "sameGrouping"]:
                self.assertEqual(result[key], key != field)
