import os
import queue
import threading
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, call, patch

import numpy as np

from engine.worker import BATCH, FRAME, Segmenter, feed, join_tokens, pcm_blocks, phrases, run, to_pinyin, translate


class RenderingTests(unittest.TestCase):
    def test_join_sentencepiece_tokens(self):
        text = join_tokens(["▁你今天", "▁怎么样", "▁?"])
        self.assertEqual(text, "你今天怎么样？")
        self.assertEqual(to_pinyin(text), "Nǐ jīn tiān zěn me yàng？")

    def test_mixed_text(self):
        text = join_tokens(["▁票价", "▁20.5", "元", ".", "▁New", "▁York"])
        self.assertEqual(text, "票价 20.5元。 New York")
        self.assertEqual(to_pinyin(text), "Piào jià 20.5 yuán。 New York")

    def test_contextual_pronunciation(self):
        self.assertEqual(to_pinyin("银行，音乐！"), "Yín háng， yīn yuè！")


    def test_erhua_does_not_change_daughter(self):
        self.assertEqual(to_pinyin("女儿去哪儿？"), "Nǚ ér qù nǎr？")
        self.assertEqual(to_pinyin("这儿那儿"), "Zhèr nàr")
        self.assertEqual(to_pinyin("一会儿"), "Yī huìr")

    def test_one_translation_input_per_sentence(self):
        tokenizer = Mock()
        tokenizer.encode.side_effect = lambda text, out_type: [text]
        translator = Mock()
        translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["早安，你好吗？"]]),
            SimpleNamespace(hypotheses=[["李先生到了。"]]),
        ]
        self.assertEqual(translate("Good morning! Mr. Li is here.", tokenizer, translator), "早上好！李先生到了。")
        self.assertEqual(translator.translate_batch.call_args.args[0], [["Good morning!"], ["Mr. Li is here."]])


class StreamTests(unittest.TestCase):
    def test_silence_and_short_clicks_do_not_build_up(self):
        detector = Segmenter()
        quiet = np.zeros(FRAME)
        for i in range(3000):
            self.assertIsNone(detector.push(quiet, float(i % 25 == 0), i))
            self.assertLess(len(detector.frames), 17)
        self.assertIsNone(detector.finish())

    def test_pause_returns_last_speech_time(self):
        detector = Segmenter()
        for i in range(40):
            phrase = detector.push(np.ones(FRAME), float(i < 30), i)
        self.assertEqual(phrase.ended, 29)
        self.assertIsNone(detector.finish())

    def test_continuous_speech_cuts_at_dip_without_sample_loss(self):
        detector = Segmenter()
        output = []
        for i in range(112):
            sample = 0.01 if i in (91, 92) else 0.5
            phrase = detector.push(np.full(FRAME, sample), 1, i)
            if phrase:
                output.append(phrase)
        self.assertEqual(output[0].ended, 91)
        output.append(detector.finish())
        self.assertEqual(sum(p.samples.size for p in output), 112 * FRAME)

    def test_pcm_scaling_and_flush_on_gap_or_eof(self):
        raw = np.full(BATCH, -16384, dtype="<i2").tobytes()
        blocks = [(raw, 1.0, False), (raw[:1700], 1.1, True)] * 2

        def vad(context):
            self.assertLessEqual(len(context), BATCH * 2)
            context[:] = 0  # emulate the wrapper mutating the end of its input
            return np.ones(len(context) // FRAME)

        results = list(phrases(blocks, vad))
        self.assertEqual(len(results), 2)
        for phrase in results:
            self.assertEqual(phrase.ended, 1.1)
            self.assertTrue(np.all(phrase.samples[:BATCH + 850] == -0.5))

    def test_pipe_goes_idle_then_resumes(self):
        read_fd, write_fd = os.pipe()
        try:
            eof = threading.Event()
            blocks = pcm_blocks(read_fd, eof)
            os.write(write_fd, b"AB")
            data, _, boundary = next(blocks)
            self.assertEqual((data, boundary), (b"AB", True))
            self.assertFalse(eof.is_set())
            os.write(write_fd, b"CD")
            os.close(write_fd)
            write_fd = None
            data, _, boundary = next(blocks)
            self.assertEqual((data, boundary), (b"CD", True))
            self.assertTrue(eof.is_set())
            self.assertEqual(list(blocks), [])
        finally:
            if write_fd is not None:
                os.close(write_fd)
            os.close(read_fd)

    def test_stop_keeps_final_phrase_even_if_inference_is_behind(self):
        models = Mock()
        models.vad.side_effect = lambda audio: np.ones(len(audio) // FRAME)
        models.caption.return_value = {"english": "Last words"}
        read_fd, write_fd = os.pipe()
        try:
            with os.fdopen(write_fd, "wb") as writer:
                writer.write(bytes(6 * FRAME * 2))
            # Two PCM reads followed by a four-second delay before inference.
            with patch("engine.worker.monotonic", side_effect=[1.0, 1.1, 5.1, 5.1]), \
                    patch("engine.worker.emit") as emit:
                run(models, read_fd)
            self.assertEqual(emit.call_args_list, [
                call("ready"), call("caption", english="Last words", lagMs=4000),
            ])
        finally:
            os.close(read_fd)

    def test_backlog_drops_oldest_while_live_then_drains_in_order(self):
        pending = queue.Queue(maxsize=2)
        eof = threading.Event()

        def source():
            yield from range(10)
            eof.set()
            yield 10  # The final buffered phrase must not evict 8 or 9.

        thread = threading.Thread(target=feed, args=(source(), pending, eof), daemon=True)
        thread.start()
        self.assertTrue(eof.wait(2))
        self.assertEqual(pending.get(timeout=1), (8, True))
        self.assertEqual(pending.get(timeout=1), (9, True))
        self.assertEqual(pending.get(timeout=1), (10, False))
        self.assertIsNone(pending.get(timeout=1))
        thread.join(1)
        self.assertFalse(thread.is_alive())


if __name__ == "__main__":
    unittest.main()
