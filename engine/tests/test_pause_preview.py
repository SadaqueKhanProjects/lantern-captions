"""An early pause may save work, but only confirmed speech owns a caption."""
import queue
import threading
import unittest
from unittest.mock import Mock, patch

import numpy as np

from engine.audio_frames import FRAME, RATE, Segmenter, phrases
from engine.worker import LiveQueue, Models


class PauseTests(unittest.TestCase):
    def test_preview_matches_confirmed_samples_across_pause_threshold(self):
        # Include the transition to the shorter wait at frame 44.
        for voiced, quiet, remaining in [(5, 7, 3), (35, 7, 2), (37, 4, 3), (50, 6, 1)]:
            with self.subTest(voiced=voiced):
                segment = Segmenter()
                frame = np.arange(FRAME, dtype=np.float32)
                for i in range(voiced + quiet):
                    self.assertIsNone(segment.push(frame + i, int(i < voiced), i))
                samples = segment.preview()
                self.assertIsNotNone(samples)
                for i in range(remaining):
                    phrase = segment.push(frame, 0, voiced + quiet + i)
                np.testing.assert_array_equal(phrase.samples, samples)
                self.assertEqual(len(segment.frames), 3)

    def test_skip_noise_short_hesitation_and_forced_cut(self):
        for voiced, quiet in [(0, 9), (4, 7), (7, 6), (131, 4)]:
            segment = Segmenter()
            for i in range(voiced + quiet):
                segment.push(np.ones(FRAME), int(i < voiced), i)
            self.assertIsNone(segment.preview())

    def test_stream_keeps_same_samples_and_times_when_speech_resumes(self):
        def stream(callback):
            blocks = [(np.full(4 * FRAME, i, dtype='<i2').tobytes(), i, i == 6)
                      for i in range(1, 7)]
            predictions = iter([[1] * 4] * 2 + [[0] * 4] * 2 + [[1] * 4] * 2)
            return list(phrases(blocks, lambda _: np.array(next(predictions)), on_pause=callback))

        offered = []
        expected, = stream(None)
        actual, = stream(offered.append)
        self.assertEqual(len(offered), 1)
        self.assertLess(len(offered[0]), len(actual.samples))
        np.testing.assert_array_equal(actual.samples, expected.samples)
        self.assertEqual((actual.started, actual.ended), (expected.started, expected.ended))


class PreparationTests(unittest.TestCase):
    def setUp(self):
        self.models = Models.__new__(Models)
        self.models.multilingual = Mock()
        self.models._first_window = Mock(return_value=(None, "prepared", {"<|zh|>": 0.99}))
        self.audio = np.ones(RATE, dtype=np.float32)

    def test_only_one_matching_confirmation_can_use_preparation(self):
        self.models.prepare(self.audio)
        self.assertEqual(self.models.detect(self.audio.copy(), None), ("zh", "prepared"))
        self.models._first_window.assert_called_once()
        self.models.detect(self.audio, None)
        self.assertEqual(self.models._first_window.call_count, 2)

    def test_language_tie_uses_context_at_confirmation(self):
        audio = self.audio[:RATE // 2]
        self.models._first_window.return_value = (None, "tie", {"<|ko|>": 0.32, "<|zh|>": 0.23})
        self.models.prepare(audio)
        self.assertEqual(self.models.detect(audio, "zh"), ("zh", "tie"))
        self.models._first_window.assert_called_once()

    def test_same_duration_different_samples_require_fresh_detection(self):
        self.models.prepare(self.audio)
        self.models._first_window.return_value = (None, "fresh", {"<|ko|>": 0.98})
        changed = self.audio.copy()
        changed[-1] = 0
        self.assertEqual(self.models.detect(changed, None), ("ko", "fresh"))
        self.assertEqual(self.models.detect(self.audio, None), ("ko", "fresh"))

    def test_optional_failure_does_not_prevent_confirmation(self):
        self.models._first_window.side_effect = [RuntimeError(), (None, "fresh", {"<|en|>": 1})]
        self.models.prepare(self.audio)
        self.assertEqual(self.models.detect(self.audio, None), ("en", "fresh"))


class LiveQueueTests(unittest.TestCase):
    def test_real_work_takes_priority_and_preview_never_counts_as_backlog(self):
        prepare = Mock()
        pending = LiveQueue(threading.Event(), prepare)
        # Simulate both arrivals before the waiting consumer regains the lock.
        pending._waiting = True
        pending.offer(np.ones(1))
        self.assertIsNotNone(pending._preview)
        self.assertTrue(pending.empty())
        with self.assertRaises(queue.Empty):
            pending.get_nowait()
        pending.put_nowait("first")
        pending.put_nowait("next")
        self.assertEqual(pending.get(), "first")
        self.assertEqual(pending.get_nowait(), "next")
        self.assertIsNone(pending._preview)
        prepare.assert_not_called()

    def test_reader_can_enqueue_during_preparation_and_drain_on_stop(self):
        waiting, preparing, release = (threading.Event() for _ in range(3))

        released = []

        def prepare(_):
            preparing.set()
            released.append(release.wait(2))

        eof = threading.Event()
        pending = LiveQueue(eof, prepare)
        result = []
        original_wait = pending.not_empty.wait

        def wait(*args):
            waiting.set()
            return original_wait(*args)

        with patch.object(pending.not_empty, "wait", side_effect=wait):
            consumer = threading.Thread(target=lambda: result.append(pending.get()), daemon=True)
            consumer.start()
            self.assertTrue(waiting.wait(1))
            pending.offer(np.ones(1))
            self.assertTrue(preparing.wait(1))
            pending.offer(np.ones(2))
            self.assertIsNone(pending._preview)
            eof.set()
            pending.put_nowait("final")
            pending.put_nowait(None)
            release.set()
            consumer.join(1)
        self.assertEqual(released, [True])
        self.assertEqual(result, ["final"])
        self.assertIsNone(pending.get_nowait())
