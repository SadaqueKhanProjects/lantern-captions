import json
import os
import queue
import threading
import unittest
from types import SimpleNamespace
from unittest.mock import ANY, Mock, call, patch

import numpy as np

from engine.audio_frames import BATCH, FRAME, RATE, Phrase, Segmenter, lift_quiet_speech, pcm_blocks, phrases
from engine.rendering import TranslationPart, join_tokens, model_input, to_pinyin, translate
from engine.worker import (
    KoreanSpeech, MandarinSpeech, Models, Reading, SpeechDecoder, close_alternatives,
    context_gap, feed, input_language, live_phrases, run,
)


def fake_models():
    model = Models.__new__(Models)
    model.speech, model.tokenizer, model.translator = Mock(), Mock(), Mock()
    model.korean, model.mandarin = Mock(), Mock()
    model.fast_english = Mock()
    model.detect = Mock(return_value=("en", None))
    model.language = None
    model.previous_turn = ""
    return model


class BilingualTests(unittest.TestCase):
    def test_only_a_live_backlog_reuses_the_multilingual_encoding(self):
        for available, stopping in [(True, False), (False, False), (False, True)]:
            model = fake_models()
            model.language = "en"
            model.speech.previous = Reading("Please sit down.", -0.1)
            encoded = object()
            model.detect.return_value = "en", encoded
            model.fast_english.decode.return_value = [Reading("Thank you very much.", -0.1)]
            model.speech.recognize.return_value = "Thank you very much."
            with patch("engine.worker.monotonic", side_effect=[0, 0.5]):
                line = model.caption(None, continuous=True, can_refine=lambda: available,
                                     finishing=lambda: stopping)
            self.assertEqual((line["sourceLanguage"], line["chinese"]), ("en", "太感谢你了！"))
            if available or stopping:
                model.speech.recognize.assert_called_once()
                model.fast_english.decode.assert_not_called()
            else:
                model.fast_english.decode.assert_called_once_with(encoded, 3)
                model.speech.recognize.assert_not_called()
                self.assertIsNone(model.speech.previous)

    def test_english_shares_only_compatible_features_for_the_current_phrase(self):
        model = fake_models()
        del model.detect
        detector = model.multilingual = Mock()
        detector.feat_kwargs = {}
        detector.model.detect_language.return_value = [[("<|en|>", 0.99)]]
        decoder = model.speech = SpeechDecoder.__new__(SpeechDecoder)
        decoder.previous = None
        decoder.decode = Mock(return_value=[Reading("Thank you very much.", -0.1)])
        english = decoder.whisper = Mock()
        for compatible in (True, False):
            with self.subTest(compatible=compatible):
                english.feat_kwargs = {} if compatible else {"feature_size": 128}
                detector.feature_extractor.return_value = np.ones((80, 100), dtype=np.float32)
                english.feature_extractor.return_value = np.zeros((128, 100), dtype=np.float32)
                line = model.caption(np.zeros(RATE), continuous=False, can_refine=lambda: True)
                self.assertEqual(line["recognizer"], "base.en")
                self.assertNotIn("features", line)
                detector.feature_extractor.assert_called_once()
                self.assertEqual(detector.encode.call_args.args[0].shape, (80, 800))
                window = english.encode.call_args.args[0]
                self.assertEqual(window.shape, (80 if compatible else 128, 1200))
                np.testing.assert_array_equal(window[:, :100], int(compatible))
                self.assertEqual(english.feature_extractor.called, not compatible)
                decoder.decode.assert_called_with(english.encode.return_value, 3)
                detector.reset_mock()
                english.reset_mock()

    def test_no_caption_or_context_from_invalid_fast_readings(self):
        for readings in [[], [Reading("영어 hi", -0.1)], [Reading("中文 hi", -0.1)], [Reading("...", -0.1)]]:
            model = fake_models()
            model.speech.previous = Reading("Please sit down.", -0.1)
            model.fast_english.decode.return_value = readings
            self.assertIsNone(model.caption(None, continuous=True, can_refine=lambda: False))
            self.assertIsNone(model.language)
            self.assertIsNone(model.speech.previous)

    def test_warm_up_never_sets_language_or_decodes_a_caption(self):
        model = fake_models()
        model.language = None
        model.warm_up()
        self.assertIsNone(model.language)
        self.assertFalse(model.detect.call_args.args[0].any())
        self.assertFalse(model.speech.encode_english.call_args.args[0].any())
        model.speech.recognize.assert_not_called()
        model.korean.read.assert_not_called()

    def test_backlog_limits_beam_search_without_shortening_english_input(self):
        for available, width in [(True, 3), (False, 1)]:
            whisper = Mock()
            whisper.feature_extractor.return_value = np.zeros((80, 210), dtype=np.float32)
            decoder = SpeechDecoder.__new__(SpeechDecoder)
            decoder.whisper = whisper
            decoder.decode = Mock(return_value=[])
            decoder.recognize(np.ones(2 * RATE), False, lambda: available)
            decoder.decode.assert_called_once_with(whisper.encode.return_value, width)
            self.assertEqual(whisper.encode.call_args.args[0].shape, (80, 1200))

    def test_switches_on_clear_speech_and_uses_context_for_short_replies(self):
        def detect(en, ko, prior, seconds=1):
            return input_language({"<|en|>": en, "<|ko|>": ko}, prior, seconds)

        self.assertEqual(detect(0.01, 0.97, "en"), "ko")
        self.assertEqual(detect(0.94, 0.05, "ko"), "en")
        self.assertEqual(detect(0.3, 0.1, "ko", 0.5), "ko")
        self.assertEqual(detect(0.3, 0.1, None, 0.5), "en")
        self.assertEqual(detect(0.3, 0.1, "ko", 2.4), "en")
        self.assertEqual(detect(0.47, 0.006, "ko"), "en")

    def test_korean_reuses_encoder_and_translates_only_into_study_languages(self):
        model = fake_models()
        korean = model.korean = KoreanSpeech.__new__(KoreanSpeech)
        korean.decoder, korean.tokenizer, korean.translator = Mock(), Mock(), Mock()
        korean.target = Mock()
        korean.target.decode.side_effect = join_tokens
        del model.detect
        whisper = model.multilingual = korean.decoder.whisper
        whisper.feature_extractor.return_value = np.zeros((80, 420), dtype=np.float32)
        whisper.model.detect_language.return_value = [[("<|ko|>", np.float32(0.96)), ("<|en|>", 0.01)]]
        korean.decoder.decode.return_value = [
            Reading("정말 감사합니다.", -0.15), Reading("정말 감사합니다.", -0.21),
            Reading("정말 감사했습니다.", -0.3),
        ]
        korean.tokenizer.encode.return_value = ["▁정말", "▁감사합니다", "."]
        korean.translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["▁Thank", "▁you", "▁very", "▁much", "."]])
        ]
        caption = model.caption(np.ones(RATE), continuous=False, can_refine=lambda: True)
        self.assertEqual(caption["sourceLanguage"], "ko")
        self.assertEqual(caption["sourceText"], "정말 감사합니다.")
        self.assertEqual(caption["recognizer"], "base.multilingual")
        self.assertEqual(caption["alternatives"], ["정말 감사했습니다."])
        self.assertFalse(caption["contextAdjusted"])
        self.assertAlmostEqual(caption["koreanScore"], 0.96)
        self.assertAlmostEqual(caption["englishScore"], 0.01)
        json.dumps(caption, allow_nan=False)
        self.assertEqual(caption["english"], "Thank you very much.")
        self.assertEqual(caption["chinese"], "太感谢你了！")
        self.assertEqual(caption["pinyin"], "Tài gǎn xiè nǐ le！")
        self.assertEqual(caption["literal"], "Thank you so much!")
        model.speech.recognize.assert_not_called()
        whisper.encode.assert_called_once()
        features = whisper.encode.call_args.args[0]
        self.assertEqual(features.shape, (80, 800))
        np.testing.assert_array_equal(features[:, 420:], -1.5)
        whisper.model.detect_language.assert_called_once_with(whisper.encode.return_value)
        korean.decoder.decode.assert_called_once_with(whisper.encode.return_value, 3)
        korean.tokenizer.encode.assert_called_once_with("정말 감사합니다.", out_type=str)
        self.assertEqual(korean.translator.translate_batch.call_args.args[0],
                         [["▁정말", "▁감사합니다", ".", "</s>"]])

    def test_review_preserves_original_korean_punctuation_and_resets_on_next_caption(self):
        model = fake_models()
        korean = model.korean = KoreanSpeech.__new__(KoreanSpeech)
        korean.decoder, korean.tokenizer, korean.translator = Mock(), Mock(), Mock()
        korean.target = Mock()
        korean.target.decode.side_effect = join_tokens
        del model.detect
        whisper = model.multilingual = korean.decoder.whisper
        whisper.feature_extractor.return_value = np.zeros((80, 420), dtype=np.float32)
        whisper.model.detect_language.side_effect = [
            [[("<|ko|>", 0.95)]], [[("<|en|>", 0.9), ("<|ko|>", float("nan"))]],
        ]
        korean.decoder.decode.return_value = [Reading("커피 드시겠어요.", -0.14), Reading("커피 드실래요?", -0.21)]
        korean.tokenizer.encode.return_value = ["커피"]
        korean.translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["▁Would you like some coffee?"]])
        ]
        with patch("engine.worker.translate", return_value=("你想喝咖啡吗？", None)):
            ko = model.caption(np.ones(RATE), continuous=False, can_refine=lambda: True)
        korean.tokenizer.encode.assert_called_once_with("커피 드시겠어요?", out_type=str)
        self.assertEqual(ko["sourceText"], "커피 드시겠어요.")
        self.assertNotIn("englishScore", ko)
        model.fast_english.decode.return_value = [Reading("Thank you very much.", -0.1)]
        en = model.caption(np.ones(RATE), continuous=True, can_refine=lambda: False)
        self.assertEqual(en["recognizer"], "base.multilingual")
        self.assertEqual(en["sourceText"], "Thank you very much.")
        self.assertEqual(en["alternatives"], [])
        self.assertFalse(en["contextAdjusted"])
        self.assertNotIn("koreanScore", en)

    def test_korean_translation_variants_keep_the_same_mandarin_meaning(self):
        model = fake_models()
        model.detect.return_value = ("ko", None)
        for text in ("There's a lot of rain out here.", "There's a lot of rain out there.",
                     "It's raining heavily outside."):
            with self.subTest(text=text):
                model.korean.read.return_value = [TranslationPart(text)]
                caption = model.caption(None, continuous=True, can_refine=lambda: True)
                self.assertEqual(caption["english"], text)
                self.assertEqual(caption["chinese"], "外面雨下得很大。")
                self.assertEqual(caption["pinyin"], "Wài miàn yǔ xià de hěn dà。")
                self.assertEqual(caption["literal"], "It's raining hard outside.")
        model.translator.translate_batch.assert_not_called()

    def test_uncertain_korean_cannot_leak_into_english_or_next_prompt(self):
        korean = KoreanSpeech.__new__(KoreanSpeech)
        korean.decoder, korean.tokenizer, korean.translator = Mock(), Mock(), Mock()
        korean.target = Mock()
        korean.target.decode.side_effect = join_tokens
        for readings in ([], [Reading("noise", -0.4)]):
            korean.decoder.decode.return_value = readings
            self.assertIsNone(korean.read("enc", lambda: True))
        korean.translator.translate_batch.assert_not_called()
        korean.decoder.decode.return_value = [Reading("커피 드시겠어요.", -0.14)]
        korean.tokenizer.encode.return_value = ["커피"]
        korean.translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["커피", "▁please"], ["<unk>"], ["…"]])
        ]
        self.assertIsNone(korean.read("enc", lambda: False))
        korean.tokenizer.encode.assert_called_with("커피 드시겠어요?", out_type=str)
        korean.decoder.decode.assert_called_with("enc", 1)
        self.assertEqual(korean.translator.translate_batch.call_args.kwargs["beam_size"], 1)

    def test_switch_gap_and_rejected_line_reset_context(self):
        model = fake_models()
        model.language = "en"
        model.speech.previous = Reading("Look at the menu.", -0.05)
        model.speech.recognize.return_value = "I'm running late."
        model.detect.side_effect = [("ko", 1), ("en", 2), ("ko", 3), ("ko", 4)]
        model.korean.read.side_effect = [
            [TranslationPart("It's a piece of cake.")], None, [TranslationPart("It's up to you.")],
        ]
        budget = lambda: True
        ko = model.caption(None, continuous=True, can_refine=budget)
        self.assertEqual(ko["chinese"], "这太简单了！")
        self.assertIsNone(model.speech.previous)
        en = model.caption(None, continuous=True, can_refine=budget)
        model.speech.recognize.assert_called_once_with(None, False, budget, trace=ANY)
        self.assertEqual(en["sourceLanguage"], "en")
        self.assertIsNone(model.caption(None, continuous=False, can_refine=budget))
        self.assertIsNone(model.language)
        self.assertEqual(model.caption(None, continuous=True, can_refine=budget)["sourceLanguage"], "ko")
        self.assertEqual(model.detect.call_args_list,
                         [call(None, language, trace=ANY, can_refine=budget)
                          for language in ("en", "ko", None, None)])


class MandarinTests(unittest.TestCase):
    def setUp(self):
        from opencc import OpenCC
        self.model = fake_models()
        self.model.language = "en"
        self.model.speech.previous = Reading("Do you want to go?", -0.1)
        self.model.detect.return_value = "zh", "encoded"
        speech = self.speech = self.model.mandarin = MandarinSpeech.__new__(MandarinSpeech)
        speech.recognizer, speech.decoder = Mock(), Mock()
        speech.tail = np.zeros(round(2.2 * RATE), dtype=np.float32)
        speech.simplify = OpenCC("t2s")
        speech.recognizer.get_result.return_value = "今天天气很好"
        speech.recognizer.is_ready.side_effect = [True, True, False]
        speech.tokenizer, speech.translator = Mock(), Mock()
        speech.tokenizer.encode.return_value = ["▁今天", "天气", "很好"]
        speech.translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["▁It", "'s", "▁a", "▁nice", "▁day", "."]])
        ]
        self.audio = np.full(RATE, 0.4, dtype=np.float32)

    def test_decide_between_three_languages_for_each_phrase(self):
        def detect(en, ko, zh, previous=None, seconds=1):
            return input_language({"<|en|>": en, "<|ko|>": ko, "<|zh|>": zh}, previous, seconds)

        self.assertEqual(detect(0.01, 0.15, 0.8, "ko"), "zh")
        self.assertEqual(detect(0.04, 0.32, 0.23, "zh"), "ko")
        self.assertEqual(detect(0.04, 0.19, 0.4, "ko"), "zh")
        self.assertEqual(detect(0.87, 0.02, 0.08, "zh"), "en")
        self.assertEqual(detect(0.31, 0.04, 0.11, "zh"), "zh")
        self.assertEqual(detect(0.31, 0.04, 0.11, "zh", 2), "en")
        self.assertEqual(detect(0.31, 0.04, 0.11), "en")
        self.assertEqual(detect(0.02, float("nan"), 0.96), "zh")
        self.assertEqual(detect(0.03, 0.10, 0.13, "ko", 0.48), "ko")
        self.assertEqual(detect(0.03, 0.13, 0.10, "zh", 0.48), "zh")
        self.assertEqual(detect(0.03, 0.10, 0.81, "ko", 0.48), "zh")

    def test_brief_cross_script_disagreement_preserves_supported_context(self):
        for prior, other in [("ko", "zh"), ("zh", "ko")]:
            with self.subTest(prior=prior):
                scores = {f"<|{prior}|>": 0.22, f"<|{other}|>": 0.51, "<|en|>": 0.02}
                self.assertEqual(input_language(scores, prior, 0.9), prior)
                self.assertEqual(input_language(scores, None, 0.9), other)
                self.assertEqual(input_language(scores, prior, 1.3), other)
                scores[f"<|{prior}|>"] = 0.14
                self.assertEqual(input_language(scores, prior, 0.9), other)

    def test_quiet_continuation_requires_more_evidence_than_english(self):
        scores = {"<|en|>": 0.01, "<|zh|>": 0.04, "<|ko|>": 0.02}
        self.assertEqual(input_language(scores, "zh", 1.4), "zh")
        self.assertEqual(input_language(scores, "ko", 1.4), "en")
        self.assertEqual(input_language(scores, "zh", 2.0), "en")
        self.assertEqual(input_language(scores, None, 1.4), "en")
        scores["<|en|>"] = 0.12
        self.assertEqual(input_language(scores, "zh", 1.4), "en")

    def test_recheck_competing_languages_only_with_time_and_a_clear_result(self):
        del self.model.detect
        audio = np.tile(self.audio, 3)
        for available, second_score, expected in [(True, 0.71, "ko"), (True, 0.4, "zh"), (False, 0.71, "zh")]:
            with self.subTest(available=available, second_score=second_score):
                whisper = self.model.multilingual = Mock()
                features = np.ones((80, 330), dtype=np.float32)
                whisper.feature_extractor.return_value = features
                whisper.encode.side_effect = ["short", "full"]
                whisper.model.detect_language.side_effect = [
                    [[("<|zh|>", 0.80), ("<|ko|>", 0.14)]],
                    [[("<|ko|>", second_score), ("<|zh|>", 0.17)]],
                ]
                trace = SimpleNamespace()
                language, encoded = self.model.detect(audio, None, trace=trace, can_refine=lambda: available)
                self.assertEqual(language, expected)
                self.assertEqual(encoded, "full" if expected == "ko" else "short")
                self.assertEqual(trace.scores["<|ko|>"], second_score if expected == "ko" else 0.14)
                whisper.feature_extractor.assert_called_once()
                for encoded_window in whisper.encode.call_args_list:
                    window = encoded_window.args[0]
                    np.testing.assert_array_equal(window[:, :330], features)
                    np.testing.assert_array_equal(window[:, 330:], -1.0)
                self.assertEqual([c.args[0].shape[1] for c in whisper.encode.call_args_list],
                                 [800, 3000] if available else [800])

    def test_uncertain_korean_ending_does_not_replace_the_previous_line(self):
        def ending(encoded, can_refine, *, previous, trace):
            trace.readings = [Reading("다.", -0.5)]
            trace.scores = {"<|ko|>": 0.10, "<|zh|>": 0.13}
            return [TranslationPart("All of it.")]

        self.model.detect.return_value = "ko", "encoded"
        self.model.language = "ko"
        self.model.korean.read.side_effect = ending
        audio = self.audio[:RATE // 2]
        self.assertIsNone(self.model.caption(audio, continuous=True, can_refine=lambda: True))
        self.model.translator.translate_batch.assert_not_called()
        with patch("engine.worker.translate", return_value=("全部。", None)):
            line = self.model.caption(audio, continuous=False, can_refine=lambda: True)
        self.assertEqual(line["sourceText"], "다.")

    def test_direct_study_line_and_english_translation_use_one_reading(self):
        del self.model.detect
        whisper = self.model.multilingual = Mock()
        whisper.feature_extractor.return_value = np.zeros((80, 210), dtype=np.float32)
        whisper.model.detect_language.return_value = [[("<|zh|>", 0.95), ("<|ko|>", 0.03), ("<|en|>", 0.01)]]
        with patch("engine.worker.translate", side_effect=AssertionError("Back translation")):
            line = self.model.caption(self.audio, continuous=True, can_refine=lambda: True)
        self.assertEqual(line["sourceLanguage"], "zh")
        self.assertEqual(line["recognizer"], "x-asr.zh-en")
        self.assertEqual(line["sourceText"], line["chinese"])
        self.assertEqual(line["chinese"], "今天天气很好")
        self.assertEqual(line["pinyin"], "Jīn tiān tiān qì hěn hǎo")
        self.assertEqual(line["english"], "It's a nice day.")
        self.assertEqual(line["chineseScore"], 0.95)
        self.assertEqual(line["alternatives"], [])
        self.assertFalse(line["contextAdjusted"])
        self.assertIsNone(line["literal"])
        self.assertIsNone(self.model.speech.previous)
        self.assertEqual(self.model.language, "zh")
        self.speech.tokenizer.encode.assert_called_once_with(line["chinese"], out_type=str)
        self.speech.decoder.decode.assert_not_called()
        stream = self.speech.recognizer.create_stream.return_value
        self.assertEqual(stream.accept_waveform.call_count, 2)
        tail = stream.accept_waveform.call_args.args[1]
        self.assertGreaterEqual(len(tail), 2 * RATE)
        self.assertFalse(tail.any())
        stream.input_finished.assert_called_once()
        self.assertEqual(self.speech.recognizer.decode_stream.call_count, 2)
        self.model.korean.read.assert_not_called()
        self.model.speech.recognize.assert_not_called()

    def recognise(self, text, continuous=True):
        self.speech.recognizer.is_ready.side_effect = None
        self.speech.recognizer.is_ready.return_value = False
        self.speech.recognizer.get_result.return_value = text
        return self.model.caption(self.audio, continuous=continuous, can_refine=lambda: True)

    def test_only_the_last_successful_turn_can_inform_a_reply(self):
        self.recognise("你会跳舞吗")
        line = self.recognise("不会")
        self.assertEqual(line["english"], "No.")
        self.assertEqual(line["sourceText"], "不会")
        self.assertEqual(line["chinese"], "不会")
        self.assertEqual(line["pinyin"], to_pinyin("不会"))
        self.speech.translator.translate_batch.assert_called_once()
        self.assertEqual(self.model.previous_turn, "不会")
        self.recognise("不会")
        self.assertEqual(self.speech.translator.translate_batch.call_count, 2)

    def test_only_english_can_use_a_split_sentence(self):
        self.recognise("我一直希望")
        line = self.recognise("有更多时间")
        self.speech.tokenizer.encode.assert_called_with("我一直希望有更多时间", out_type=str)
        self.assertEqual(self.model.previous_turn, "有更多时间")
        self.assertEqual(line["sourceText"], line["chinese"])
        self.assertEqual(line["chinese"], "有更多时间")
        self.assertEqual(line["pinyin"], to_pinyin("有更多时间"))

    def test_gap_failed_caption_or_language_change_breaks_mandarin_context(self):
        for interruption in ("gap", "failure", "switch"):
            self.recognise("你会跳舞吗")
            if interruption == "failure":
                self.assertIsNone(self.recognise("invalid"))
            if interruption == "switch":
                self.model.detect.return_value = "ko", "encoded"
                self.model.korean.read.return_value = [TranslationPart("Thank you very much.")]
                self.model.caption(self.audio, continuous=True, can_refine=lambda: True)
                self.model.detect.return_value = "zh", "encoded"
            self.recognise("不会", continuous=interruption != "gap")
            self.speech.tokenizer.encode.assert_called_with("不会", out_type=str)

    def test_backlog_preserves_traditional_source_and_never_translates_hanzi_twice(self):
        self.speech.decoder.decode.return_value = [Reading("今天 天氣很好", -0.3)]
        line = self.model.caption(self.audio, continuous=True, can_refine=lambda: False)
        self.assertEqual(line["sourceText"], "今天 天氣很好")
        self.assertEqual(line["chinese"], "今天天气很好")
        self.assertEqual(line["recognizer"], "base.multilingual")
        self.speech.recognizer.create_stream.assert_not_called()
        self.speech.decoder.decode.assert_called_once_with("encoded", 1)
        self.assertEqual(self.speech.translator.translate_batch.call_args.kwargs["beam_size"], 1)
        self.model.translator.translate_batch.assert_not_called()

    def test_question_keeps_original_punctuation_in_study_and_review(self):
        self.speech.recognizer.get_result.return_value = "你今天想吃什么？"
        self.speech.translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["▁What", "▁do", "▁you", "▁want", "▁to", "▁eat", "▁today?"]])
        ]
        line = self.model.caption(self.audio, continuous=False, can_refine=lambda: True)
        self.speech.tokenizer.encode.assert_called_once_with("你今天想吃什么", out_type=str)
        self.assertEqual(line["sourceText"], "你今天想吃什么？")
        self.assertEqual(line["chinese"], line["sourceText"])
        self.assertEqual(line["english"], "What do you want to eat today?")

    def test_stop_uses_regular_mandarin_recognizer_and_filters_damaged_english(self):
        self.speech.translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["今天天气很好"], ["<unk>"], ["날씨"], ["▁Nice", "▁weather!"]])
        ]
        line = self.model.caption(self.audio, continuous=False, can_refine=lambda: False, finishing=lambda: True)
        self.assertEqual(line["recognizer"], "x-asr.zh-en")
        self.assertEqual(line["english"], "Nice weather!")
        self.assertEqual(self.speech.translator.translate_batch.call_args.kwargs["beam_size"], 3)
        self.speech.decoder.decode.assert_not_called()

    def test_invalid_readings_do_not_leak_context_or_appear_in_another_language(self):
        self.speech.recognizer.is_ready.side_effect = None
        self.speech.recognizer.is_ready.return_value = False
        for text in ("", "hello", "中文 한국어"):
            self.speech.recognizer.get_result.return_value = text
            self.assertIsNone(self.model.caption(self.audio, continuous=True, can_refine=lambda: True))
            self.assertIsNone(self.model.language)
            self.assertIsNone(self.model.speech.previous)
        self.speech.translator.translate_batch.assert_not_called()
        self.speech.decoder.decode.return_value = []
        self.assertIsNone(self.model.caption(self.audio, continuous=False, can_refine=lambda: False))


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
        self.assertEqual(to_pinyin("我得走了。"), "Wǒ děi zǒu le。")
        self.assertEqual(to_pinyin("我得到了。"), "Wǒ dé dào le。")
        self.assertEqual(to_pinyin("你做得太棒了！"), "Nǐ zuò de tài bàng le！")

    def test_erhua_does_not_change_daughter(self):
        self.assertEqual(to_pinyin("女儿去哪儿？"), "Nǚ ér qù nǎr？")
        self.assertEqual(to_pinyin("这儿那儿"), "Zhèr nàr")
        self.assertEqual(to_pinyin("一会儿"), "Yī huìr")
        self.assertEqual(to_pinyin("没事儿，快点儿！"), "Méi shìr， kuài diǎnr！")

    def test_natural_english_and_literal_meaning_stay_distinct(self):
        model = fake_models()
        model.speech.recognize.return_value = "I'm running late."
        caption = model.caption(None, continuous=False, can_refine=lambda: True)
        self.assertEqual(caption, {"sourceLanguage": "en", "english": "I'm running late.", "chinese": "我快迟到了。",
                                   "sourceText": "I'm running late.", "recognizer": "base.en",
                                   "alternatives": [], "contextAdjusted": False,
                                   "pinyin": "Wǒ kuài chí dào le。", "literal": "I'm about to be late."})
        model.translator.translate_batch.assert_not_called()

    def test_combined_expressions_have_a_complete_literal_explanation(self):
        chinese, literal = translate("I'm running late. It's up to you.", None, None)
        self.assertEqual(chinese, "我快迟到了。你决定吧。")
        self.assertEqual(literal, "I'm about to be late. You decide.")
        chinese, _ = translate("I'm running late, can you give me a hand?", None, None)
        self.assertEqual(chinese, "我快迟到了。你能帮我一下吗？")

    def test_longer_idioms_keep_their_subject_and_details(self):
        for english, meaning in [
            ("She was over the moon when I got home.", "She was extremely happy when I got home."),
            ("He spilled the beans about the plan.", "He revealed the secret about the plan."),
            ("Don't spill the beans about dinner!", "Don't reveal the secret about dinner!"),
            ("It costs an arm and a leg.", "It costs a fortune."),
            ("Can you lend us a hand with this?", "Can you help us with this?"),
            ("I should hit the sack.", "I should go to bed."),
        ]:
            self.assertEqual(model_input(english), meaning)
        for literal in ["The ship flew over the moon when it turned.", "She spilled the beans on the floor.",
                        "I hit the hay with my shovel.", "I hurt an arm and a leg."]:
            self.assertEqual(model_input(literal), literal)

    def test_one_translation_input_per_sentence(self):
        tokenizer = Mock()
        tokenizer.encode.side_effect = lambda text, out_type: [text]
        translator = Mock()
        translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["<unk>来了。"], ["李先生到了。"]], scores=[-0.3, -0.4]),
        ]
        # No partial gloss when only the greeting has an explanation.
        self.assertEqual(translate("Good morning! Mr. Li is here.", tokenizer, translator),
                         ("早上好！李先生到了。", None))
        self.assertEqual(translator.translate_batch.call_args.args[0], [["Mr. Li is here."]])

    def test_unfinished_translation_keeps_a_single_ellipsis(self):
        for end in ("，", "、", "...", "。。。"):
            translator = Mock()
            translator.translate_batch.return_value = [
                SimpleNamespace(hypotheses=[["后来" + end]], scores=[-0.3])]
            self.assertEqual(translate("Later,", Mock(), translator), ("后来……", None))
        self.assertEqual(join_tokens(["价格是", "20.5", "元", "."]), "价格是20.5元。")

    def test_retry_changes_only_model_punctuation_and_preserves_batch_order(self):
        def result(text):
            return SimpleNamespace(hypotheses=[[text]], scores=[-0.8])

        tokenizer = Mock()
        tokenizer.encode.side_effect = lambda text, out_type: [text]
        translator = Mock()
        translator.translate_batch.side_effect = [
            [result("他亦修习。"), result("走吧。"), result("奉请。")],
            [result("他也在练习。"), result("请进。")],
        ]
        zh, gloss = translate("He practises too. Okay. Let's go. Please come in.", tokenizer, translator)
        self.assertEqual(zh, "他也在练习。好的。走吧。请进。")
        self.assertIsNone(gloss)
        self.assertEqual([c.args[0] for c in translator.translate_batch.call_args_list], [
            [["He practises too."], ["Let's go."], ["Please come in."]],
            [["He practises too"], ["Please come in"]],
        ])

    def test_keep_first_translation_when_retry_is_unsafe_or_unavailable(self):
        first = [SimpleNamespace(hypotheses=[["奉请。"]], scores=[-0.6])]
        for sentence, previous, options, calls in [
            ("Please come in.", "", {"refine": False}, 1),
            ("Please come in.", "", {"can_retry": lambda: False}, 1),
            ("Please come in.", "This is a temple.", {}, 1),
            ("We are reading a sutra.", "", {}, 1),
            ("The monks came in.", "", {}, 1),
            ("Please do not come in.", "", {}, 1),
            ("Please take 2 boxes.", "", {}, 1),
            ("Can we enter?", "", {}, 1),
            ("Please come in.", "", {}, 2),
        ]:
            with self.subTest(sentence=sentence, options=options):
                translator = Mock()
                translator.translate_batch.side_effect = [first, RuntimeError("unavailable")]
                self.assertEqual(translate(sentence, Mock(), translator, previous, **options),
                                 ("奉请。", None))
                self.assertEqual(translator.translate_batch.call_count, calls)

    def test_ordinary_words_and_damaged_retries_keep_original_reading(self):
        for first, count in [("改善根本问题。", 1), ("奉请。", 2)]:
            translator = Mock()
            translator.translate_batch.side_effect = [
                [SimpleNamespace(hypotheses=[[s]], scores=[-0.6])] for s in [first, "<unk>改变"]
            ]
            self.assertEqual(translate("Make a change.", Mock(), translator), (first, None))
            self.assertEqual(translator.translate_batch.call_count, count)

    def test_model_prefers_close_conversational_wording(self):
        t = Mock()
        t.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["请勿打开窗户"], ["别开窗"]], scores=[-0.5, -0.55])
        ]
        self.assertEqual(translate("Don't open the window!", Mock(), t, refine=False), ("别开窗！", None))
        self.assertEqual(t.translate_batch.call_args.kwargs["beam_size"], 2)

    def test_avoid_translation_loops_and_extra_punctuation(self):
        translator = Mock()
        translator.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[["你在哪里，你在哪里"], ["你在哪里?。"]], scores=[-0.2, -0.3])
        ]
        self.assertEqual(translate("Where are you?", Mock(), translator), ("你在哪里？", None))
        self.assertEqual(translate("Where are you, where are you?", Mock(), translator),
                         ("你在哪里，你在哪里？", None))

    @patch("engine.rendering.interpret")
    def test_translation_context_uses_only_the_previous_clear_phrase(self, interpret):
        model = fake_models()
        model.language = "en"
        model.speech.previous = Reading("Look at the menu.", -0.1)
        model.previous_turn = "Look at the menu."
        model.speech.recognize.return_value = "What's that? It's a piece of cake."
        interpret.side_effect = [("那是什么？", "What is that?"), ("那是块蛋糕。", "It's a slice of cake.")] * 2
        for continuous, expected in [(True, "Look at the menu."), (False, "")]:
            interpret.reset_mock()
            model.caption(None, continuous=continuous, can_refine=lambda: True)
            self.assertEqual(interpret.call_args_list,
                             [call("What's that?", expected), call("It's a piece of cake.", "What's that?")])

    def test_translation_keeps_numeric_and_quoted_replies(self):
        tokenizer = Mock()
        tokenizer.encode.side_effect = lambda text, out_type: [text]
        translator = Mock()
        translator.translate_batch.return_value = [SimpleNamespace(hypotheses=[["句子"]], scores=[-0.1])] * 3
        translate('How long? 5 minutes. "Wait here."', tokenizer, translator)
        self.assertEqual(translator.translate_batch.call_args.args[0],
                         [["How long?"], ["5 minutes."], ['"Wait here."']])


class RecognitionTests(unittest.TestCase):
    previous = Reading("The brakes are squeaking.", -0.12)
    first = Reading("Check the breaks again.", -0.18)
    alternative = Reading("Check the brakes again.", -0.21)

    def setUp(self):
        self.audio = np.ones(RATE, dtype=np.float32)
        self.whisper = Mock()
        self.whisper.feature_extractor.return_value = np.zeros((80, 3000))
        self.decoder = SpeechDecoder.__new__(SpeechDecoder)
        self.decoder.whisper = self.whisper
        self.decoder.previous = self.previous
        self.decoder.decode = Mock(return_value=[self.first, self.alternative])

    def test_padding_preserves_the_longest_merged_phrase(self):
        features = np.ones((80, 481), dtype=np.float32)
        self.whisper.feature_extractor.return_value = features
        audio = np.ones(round(RATE * 4.5), dtype=np.float32)
        self.decoder.encode_english(audio)
        waveform = self.whisper.feature_extractor.call_args.args[0]
        np.testing.assert_array_equal(waveform[RATE // 5:-RATE // 10], audio)
        padded = self.whisper.encode.call_args.args[0]
        self.assertEqual(padded.shape, (80, 1200))
        self.assertEqual(padded.dtype, np.float32)
        np.testing.assert_array_equal(padded[:, :481], features)
        np.testing.assert_array_equal(padded[:, 481:], -1.0)

    def test_gain_is_bounded_and_leaves_silence_and_loud_audio_alone(self):
        for peak, expected in [(0, 0), (0.001, 0.001), (0.01, 0.12), (0.12, 0.35), (0.8, 0.8)]:
            samples = np.array([-peak, 0.0, peak / 2], dtype=np.float32)
            result = lift_quiet_speech(samples)
            np.testing.assert_allclose(result, [-expected, 0.0, expected / 2])
            self.assertAlmostEqual(samples[0], -peak)

    def test_close_homophone_requires_independent_audio_and_context_agreement(self):
        self.decoder.decode.side_effect = [[self.first, self.alternative], [self.alternative]]
        self.assertEqual(self.decoder.recognize(self.audio, True, lambda: True), self.alternative.text)
        self.whisper.encode.assert_called_once()
        encoded = self.whisper.encode.return_value
        self.assertEqual(self.decoder.decode.call_args_list, [call(encoded, 3), call(encoded, 2, self.previous)])
        self.assertIsNone(self.decoder.previous)

    def test_review_reports_context_change_and_only_unprompted_alternatives(self):
        model = fake_models()
        model.language = "en"
        model.speech = self.decoder
        third = Reading("Check the brace again.", -0.32)
        self.decoder.decode.side_effect = [
            [self.first, self.alternative, third],
            [self.alternative, Reading("Only in the prompted pass.", -0.31)],
        ]
        with patch("engine.worker.translate", return_value=("再检查一次刹车。", None)):
            line = model.caption(self.audio, continuous=True, can_refine=lambda: True)
        self.assertTrue(line["contextAdjusted"])
        self.assertEqual(line["sourceText"], self.alternative.text)
        self.assertEqual(line["english"], self.alternative.text)
        self.assertEqual(line["alternatives"], [self.first.text, third.text])
        self.assertEqual(line["recognizer"], "base.en")
        self.assertEqual(self.decoder.decode.call_count, 2)

    def test_prompt_cannot_introduce_an_unheard_line_or_echo(self):
        for suggestion in [self.previous, Reading("Check the tires again.", -0.01), Reading(self.alternative.text, -0.9)]:
            self.decoder.previous = self.previous
            self.decoder.decode.side_effect = [[self.first, self.alternative], [suggestion]]
            self.assertEqual(self.decoder.recognize(self.audio, True, lambda: True), self.first.text)

    def test_failed_retry_keeps_original_without_reusing_context(self):
        self.decoder.decode.side_effect = [[self.first, self.alternative], RuntimeError("decoder failed")]
        self.assertEqual(self.decoder.recognize(self.audio, True, lambda: True), self.first.text)
        self.assertIsNone(self.decoder.previous)

    def test_context_budget_and_silence_filters(self):
        self.decoder.tokens = Mock()
        self.decoder.tokens.encode.return_value = list(range(80))
        self.decoder.tokens.decode.return_value = "Unexpected speech."
        self.decoder.suppressed = []
        self.whisper.get_prompt.return_value = [1, 2]
        for score, silence in [(-0.1, 0.8), (-1.4, 0.7), (-2.0, 0.05)]:
            self.whisper.model.generate.return_value = [
                SimpleNamespace(scores=[score], sequences_ids=[[7, 8, 9]], no_speech_prob=silence),
            ]
            self.assertEqual(SpeechDecoder.decode(self.decoder, "audio", 2, self.previous), [])
            self.whisper.get_prompt.assert_called_with(self.decoder.tokens, list(range(48, 80)),
                                                        without_timestamps=True)

    def test_skip_context_for_material_changes_and_poor_matches(self):
        for first, second in [
            ("You can leave.", "You can't leave."), ("Never go back.", "Please go back."),
            ("Pay me 15.", "Pay me 50."), ("Pay me nine.", "Pay me five."),
            ("I called Ana.", "I called Anna."), ("Try this.", "Try these."),
            ("Joan is home.", "john is home."), ("The brakes are great.", "the brakes are squeaking."),
            ("I was driving.", "I am walking."), ("The brakes are great.", self.previous.text),
            ("Check the brakes.", "Check all the brakes."),
        ]:
            choices = [Reading(first, -0.2), Reading(second, -0.23)]
            self.assertEqual(list(close_alternatives(choices, self.previous)), [], first)
        far = Reading(self.alternative.text, -0.6)
        self.assertEqual(list(close_alternatives([self.first, far], self.previous)), [])

    def test_quiet_or_uncertain_result_does_not_seed_the_next_line(self):
        for result in [[], [Reading("I might be wrong.", -0.72)], [Reading("Yes.", -0.04)],
                       [Reading("Heard over noise.", -0.1, False)]]:
            self.decoder.previous = self.previous
            self.decoder.decode.return_value = result
            self.decoder.recognize(self.audio, True, lambda: True)
            self.assertIsNone(self.decoder.previous)

    def test_gap_short_audio_and_backlog_avoid_extra_inference(self):
        for audio, continuous, budget, width in [
            (self.audio, False, [True], 3),
            (self.audio[:RATE // 3], True, [True], 3),
            (self.audio, True, [False], 1),
            (self.audio, True, [True, False], 3),
        ]:
            self.decoder.previous = self.previous
            self.decoder.decode.reset_mock()
            self.decoder.decode.return_value = [self.first, self.alternative][:width]
            self.assertEqual(self.decoder.recognize(audio, continuous, Mock(side_effect=budget)), self.first.text)
            self.decoder.decode.assert_called_once_with(self.whisper.encode.return_value, width)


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
        for i in range(136):
            sample = 0.01 if i in (110, 111) else 0.5
            phrase = detector.push(np.full(FRAME, sample), 1, i)
            if phrase:
                output.append(phrase)
        self.assertEqual(output[0].ended, 110)
        output.append(detector.finish())
        self.assertEqual(sum(p.samples.size for p in output), 136 * FRAME)

    def test_long_turn_closes_at_a_deep_pause_without_losing_audio(self):
        for scale in (0.01, 0.8):
            with self.subTest(scale=scale):
                detector = Segmenter()
                frames = []
                output = []
                for i in range(120):
                    talking = not 100 <= i < 103
                    sample = np.full(FRAME, scale if talking else 0.05 * scale)
                    frames.append(sample)
                    if phrase := detector.push(sample, float(talking), i):
                        self.assertEqual(i, 102)
                        self.assertEqual(phrase.ended, 99)
                        output.append(phrase.samples)
                self.assertEqual(len(output), 1)
                tail = detector.finish()
                self.assertEqual(tail.ended, 119)
                np.testing.assert_array_equal(np.concatenate(output + [tail.samples]),
                                              np.concatenate(frames))

    def test_short_or_noisy_pause_needs_more_context(self):
        for start, levels in [(60, [0, 0, 0]), (100, [0, 0.2, 0]), (100, [0, 0])]:
            detector = Segmenter()
            for i in range(start):
                self.assertIsNone(detector.push(np.ones(FRAME), 1, i))
            for i, value in enumerate(levels, start):
                self.assertIsNone(detector.push(np.full(FRAME, value), 0, i))
            self.assertIsNone(detector.push(np.ones(FRAME), 1, start + len(levels)))

    def test_longer_phrase_survives_a_six_frame_hesitation(self):
        detector = Segmenter()
        for i in range(60):
            self.assertIsNone(detector.push(np.ones(FRAME), float(i < 54), i))
        self.assertEqual(detector.push(np.zeros(FRAME), 0.0, 60).ended, 53)

    def test_equal_energy_cut_keeps_the_trailing_pause_for_the_next_phrase(self):
        detector = Segmenter()
        frame = np.ones(FRAME)
        for i in range(136):
            first = detector.push(frame, float(i < 130), i)
        self.assertEqual(first.ended, 93)
        # The 42 retained frames end with six quiet ones. At 44 frames the
        # shorter pause threshold applies, counting silence from before the cut.
        self.assertIsNone(detector.push(frame, 0.0, 136))
        second = detector.push(frame, 0.0, 137)
        self.assertEqual(second.ended, 129)
        self.assertEqual(len(detector.frames), 3)
        self.assertIsNone(detector.finish())
        for i in range(5):
            self.assertIsNone(detector.push(frame, 1, i))
        self.assertEqual(detector.finish().samples.size, 5 * FRAME)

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
            with patch("engine.audio_frames.monotonic", side_effect=[1.0, 1.1]), \
                    patch("engine.worker.monotonic", side_effect=[5.1, 5.1]), \
                    patch("engine.worker.emit") as emit:
                run(models, read_fd)
            self.assertTrue(models.caption.call_args.kwargs["finishing"]())
            self.assertEqual(emit.call_args_list, [
                call("ready"), call("caption", english="Last words", lagMs=4000,
                                    mergedPhrases=1, speechDurationMs=228),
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
        self.assertEqual(pending.get(timeout=1), (8, 8))
        self.assertEqual(pending.get(timeout=1), (9, 9))
        self.assertEqual(pending.get(timeout=1), (10, 10))
        self.assertIsNone(pending.get(timeout=1))
        thread.join(1)
        self.assertFalse(thread.is_alive())

    def test_only_language_hints_bridge_a_longer_speaker_pause(self):
        for language in ("ko", "zh"):
            self.assertEqual(context_gap(language), 3)
        for language in ("en", None):
            self.assertEqual(context_gap(language), 2)

    def test_context_resets_on_first_survivor_gap_stale_and_empty(self):
        models = Mock()
        models.caption.side_effect = [{"english": "Line"}] * 4 + [None, {"english": "End"}]
        pending = Mock()
        pending.empty.return_value = True
        pending.get_nowait.side_effect = queue.Empty
        # Same clock as live playback, with item 2 lost and item 5 too late.
        items = [(i, Phrase(np.ones(RATE), end - 1, end))
                 for i, end in [(0, 1), (1, 2), (3, 3), (4, 10), (5, 11), (6, 14), (7, 15)]]
        pending.get.side_effect = items + [None]
        with patch("engine.worker.LiveQueue", return_value=pending), \
                patch("engine.worker.threading.Thread"), patch("engine.worker.emit") as emit, \
                patch("engine.worker.monotonic", side_effect=[1, 1, 2, 2, 3, 3, 10, 10, 14, 14, 15, 15]):
            run(models, 0)
        self.assertEqual([c.kwargs["continuous"] for c in models.caption.call_args_list],
                         [False, True, False, False, False, False])
        self.assertEqual(sum(c.args[0] == "warning" for c in emit.call_args_list), 2)
        self.assertEqual(models.discard_preview.call_count, 2)  # Stale phrase and shutdown.

    def test_slow_caption_limits_only_optional_work_until_caught_up_or_reset(self):
        models = Mock()
        models.language = "zh"
        attempts = []

        def caption(audio, *, continuous, can_refine, finishing):
            attempts.append(can_refine())
            return {"english": "A reply"}

        models.caption.side_effect = caption
        # Each pair is the age at the refinement check and at completion.
        # The fifth caption comes after a long pause, despite a late fourth.
        times = [(1, 0.8, 1.7), (3, 0.9, 1.6), (5, 0.5, 0.6),
                 (7, 0.9, 1.9), (13, 0.9, 1.1)]
        stream = [(i, i, Phrase(np.zeros(RATE), end - 1, end), end + 0.4)
                  for i, (end, _, _) in enumerate(times)]
        clock = [end + delay for end, check, finish in times for delay in (check, finish)]
        with patch("engine.worker.live_phrases", return_value=stream), \
                patch("engine.worker.threading.Thread"), patch("engine.worker.emit") as emit, \
                patch("engine.worker.monotonic", side_effect=clock):
            run(models, 0)
        self.assertEqual(attempts, [True, False, True, True, True])
        self.assertEqual([c.kwargs["lagMs"] for c in emit.call_args_list[1:]],
                         [1700, 1600, 600, 1900, 1100])

    def test_missing_neighbour_does_not_stop_a_live_stream(self):
        pending = Mock()
        first = Phrase(np.ones(RATE), 0, 1)
        later = Phrase(np.ones(RATE), 3, 4)
        pending.get.side_effect = [(0, first), (2, later), None]
        pending.get_nowait.side_effect = queue.Empty
        with patch("engine.worker.monotonic", side_effect=[3.0, 4.1]):
            batches = list(live_phrases(pending, threading.Event()))
        self.assertEqual(batches, [(0, 0, first, 3.0), (2, 2, later, 4.1)])
        pending.get_nowait.assert_called_once()

    def test_combine_two_waiting_neighbours_in_order_when_behind(self):
        pending = queue.Queue()
        pending.put((3, Phrase(np.ones(RATE), 1.0, 2.0)))
        pending.put((4, Phrase(np.zeros(RATE), 2.25, 3.25)))
        pending.put(None)
        with patch("engine.worker.monotonic", return_value=4.0):
            [(first, last, phrase, now)] = list(live_phrases(pending, threading.Event()))
        self.assertEqual((first, last, phrase.started, phrase.ended, now), (3, 4, 1.0, 3.25, 4.0))
        np.testing.assert_array_equal(phrase.samples, np.r_[np.ones(RATE), np.zeros(RATE)])

    def test_review_measures_merged_phrase_span_including_short_pause(self):
        models = Mock()
        models.caption.return_value = {"english": "Two parts"}
        merged = Phrase(np.ones(2 * RATE), 1.0, 3.25)
        with patch("engine.worker.live_phrases", return_value=[(0, 1, merged, 4.0)]), \
                patch("engine.worker.threading.Thread"), patch("engine.worker.emit") as emit, \
                patch("engine.worker.monotonic", return_value=4.0):
            run(models, 0)
        emit.assert_called_with("caption", english="Two parts", lagMs=750,
                                mergedPhrases=2, speechDurationMs=2250)

    def test_never_group_across_drops_pauses_long_clips_or_on_time_playback(self):
        for index, start, duration, now in [(3, 2.1, 1, 4), (2, 3.5, 1, 5), (2, 2.1, 3, 5.5), (2, 2.1, 1, 3.2)]:
            pending = queue.Queue()
            pending.put((1, Phrase(np.ones(RATE * 2), 0, 2)))
            pending.put((index, Phrase(np.ones(RATE * duration), start, start + duration)))
            pending.put(None)
            with patch("engine.worker.monotonic", return_value=now):
                results = list(live_phrases(pending, threading.Event()))
            self.assertEqual([(first, last) for first, last, _, _ in results], [(1, 1), (index, index)])


if __name__ == "__main__":
    unittest.main()
