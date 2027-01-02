"""Language-specific decisions and the boundary between captions."""
from types import SimpleNamespace
import unittest
from unittest.mock import Mock

from engine.conversation import interpret
from engine.rendering import model_input, to_pinyin, translate
from engine.worker import KoreanSpeech, MandarinSpeech, Models, Reading, english_candidate


def fake_result(text):
    return SimpleNamespace(hypotheses=[[text]], scores=[-0.2])


class RouteTests(unittest.TestCase):
    def setUp(self):
        model = self.model = Models.__new__(Models)
        model.speech = Mock(previous=None)
        model.fast_english = Mock()
        model.mandarin = Mock()
        model.tokenizer, model.translator = Mock(), Mock()
        model.korean = KoreanSpeech.__new__(KoreanSpeech)
        model.korean.decoder = Mock()
        model.korean.tokenizer, model.korean.target, model.korean.translator = Mock(), Mock(), Mock()
        model.korean.tokenizer.encode.return_value = ["source"]
        model.korean.target.decode.side_effect = lambda pieces: pieces[0]
        model.korean.translator.translate_batch.return_value = [fake_result("Thank you very much.")]
        model.previous_turn = ""
        model.language = None

    def korean(self, text, *, continuous=True, score=-0.1, clear=True):
        self.model.detect = Mock(return_value=("ko", None))
        self.model.korean.decoder.decode.return_value = [Reading(text, score, clear)]
        return self.model.caption(None, continuous=continuous, can_refine=lambda: True)

    def test_korean_question_and_answer_do_not_need_a_pivot(self):
        self.korean("어디세요?")
        line = self.korean("집이에요.")
        self.assertEqual(line["english"], "I'm at home.")
        self.assertEqual(line["chinese"], "我在家。")
        self.assertEqual(line["pinyin"], to_pinyin(line["chinese"]))
        self.assertEqual(line["sourceText"], "집이에요.")
        self.assertIsNone(line["literal"])
        self.model.translator.translate_batch.assert_not_called()
        self.model.korean.translator.translate_batch.assert_not_called()

    def test_only_a_clear_adjacent_turn_can_supply_an_omitted_subject(self):
        for options in ({"score": -1.1}, {"clear": False}):
            self.korean("어디세요?", **options)
            self.assertEqual(self.model.previous_turn, "")
            self.assertNotEqual(self.korean("집이에요.")["chinese"], "我在家。")
        self.korean("어디세요?")
        self.assertNotEqual(self.korean("집이에요.", continuous=False)["chinese"], "我在家。")
        self.korean("어디세요?")
        self.assertIsNone(self.korean("invalid"))
        self.assertEqual(self.model.previous_turn, "")
        self.korean("어디세요?")
        self.assertNotEqual(self.korean("집이에요.", clear=False)["chinese"], "我在家。")

    def test_mixed_korean_batches_only_unresolved_turns_and_preserves_both_lines(self):
        speech = self.model.korean
        speech.tokenizer.encode.side_effect = lambda text, out_type: [text]
        speech.translator.translate_batch.return_value = [
            fake_result("It's raining."), fake_result("I have to go."),
        ]
        self.model.translator.translate_batch.return_value = [
            fake_result("下雨了。"),
        ]
        original = "비가 와요. 잘 먹었습니다. 가야 해요."
        line = self.korean(original)
        self.assertEqual(line["sourceText"], original)
        self.assertEqual(line["english"], "It's raining. Thanks for the meal. I have to go.")
        self.assertEqual(line["chinese"], "下雨了。谢谢招待。我得走了。")
        self.assertEqual(line["pinyin"], to_pinyin(line["chinese"]))
        self.assertIsNone(line["literal"])
        self.assertEqual(speech.translator.translate_batch.call_args.args[0],
                         [["비가 와요.", "</s>"], ["가야 해요.", "</s>"]])
        self.assertEqual(self.model.translator.translate_batch.call_count, 1)
        self.assertEqual(self.model.previous_turn, "가야 해요.")

    def test_korean_question_can_be_in_the_same_caption_or_the_last_turn(self):
        joined = self.korean("안녕하세요. 지금 어디세요? 집이에요.")
        self.assertEqual(joined["english"], "Hello. Where are you now? I'm at home.")
        self.assertEqual(joined["chinese"], "您好。您现在在哪儿？我在家。")
        self.korean("안녕하세요. 지금 어디세요?")
        self.assertEqual(self.korean("회사예요.")["chinese"], "我在公司。")
        self.model.korean.translator.translate_batch.assert_not_called()
        self.model.translator.translate_batch.assert_not_called()

    def test_a_broken_korean_pivot_cannot_leave_only_the_greeting(self):
        self.model.korean.translator.translate_batch.return_value = [fake_result("<unk>")]
        self.assertIsNone(self.korean("안녕하세요. 눈이 옵니다."))
        self.assertEqual(self.model.previous_turn, "")
        self.model.translator.translate_batch.assert_not_called()

    def test_korean_pivot_requires_one_result_per_unresolved_turn(self):
        for results in ([], [fake_result("It's snowing."), fake_result("Extra.")]):
            with self.subTest(count=len(results)):
                self.model.korean.translator.translate_batch.return_value = results
                self.model.translator.translate_batch.return_value = [fake_result("下雪了。")]
                self.assertIsNone(self.korean("안녕하세요. 눈이 옵니다."))
                self.assertEqual(self.model.previous_turn, "")

    def test_short_clear_english_guides_translation_without_seeding_recognition(self):
        self.model.detect = Mock(return_value=("en", None))
        self.model.translator.translate_batch.return_value = [fake_result("你还好吗")]

        def utterance(text, score):
            def decode(*args, trace):
                trace.readings = [Reading(text, score)]
                return text
            self.model.speech.recognize.side_effect = decode
            return self.model.caption(None, continuous=True, can_refine=lambda: True)
        utterance("You okay?", -0.1)
        self.assertIsNone(self.model.speech.previous)
        self.assertEqual(utterance("I'm good.", -0.1)["chinese"], "我很好。")
        utterance("You okay?", -0.95)
        self.assertEqual(self.model.previous_turn, "")
        self.model.translator.translate_batch.return_value = [fake_result("好")]
        self.assertEqual(utterance("I'm good.", -0.1)["chinese"], "好。")

    def test_language_switch_forgets_both_the_question_and_the_pivot(self):
        self.korean("어디세요?")
        self.model.detect = Mock(return_value=("en", None))
        self.model.speech.recognize.return_value = "Thank you very much."
        self.model.caption(None, continuous=True, can_refine=lambda: True)
        self.assertNotEqual(self.korean("집이에요.")["chinese"], "我在家。")
        self.assertEqual(self.model.previous_turn, "집이에요.")

    def test_unknown_symbols_and_emojis_do_not_reach_the_study_line(self):
        tokenizer = Mock()
        tokenizer.decode.side_effect = lambda pieces: pieces[0]
        result = SimpleNamespace(hypotheses=[["<unk>"], ["<2en>"], ["中文"], ["⁇"], ["Thank you! 😊"]])
        self.assertEqual(english_candidate(result, tokenizer), "Thank you!")


class MeaningTests(unittest.TestCase):
    def test_permission_and_transport_questions(self):
        self.assertEqual(interpret("Not at all.", "Do you mind if I sit here?")[0], "不介意。")
        self.assertEqual(interpret("I'm good.", "Need a ride?")[0], "不用了，谢谢。")
        self.assertEqual(interpret("I'm good.", "You okay?")[0], "我很好。")
        self.assertIsNone(interpret("I'm good.", "Need a ride to town? Are you hurt?"))
        self.assertIsNone(interpret("Not at all.", "Do you mind if we leave? Is anyone hurt?"))
        self.assertEqual(model_input("If I were you, I'd sleep on it."), "If I were you, I'd think it over.")
        self.assertEqual(model_input("This bed looks fine. I'll sleep on it."), "This bed looks fine. I'll sleep on it.")

    def test_korean_dative_keeps_the_professional_role(self):
        from engine.korean import interpret as korean
        self.assertEqual(korean("김 변호사님께 여쭤볼게요."), ("I'll ask Attorney Kim.", "我去问问金律师。"))
        self.assertIsNone(korean("김 변호사님께 여쭤볼까요?"))

    def test_reverse_direction_requires_a_real_repair(self):
        def attempt(en, first, other, allowed=True):
            translator = Mock()
            translator.translate_batch.return_value = [fake_result(first)]
            repair = Mock(return_value=[other])
            output, _ = translate(en, Mock(), translator, repair=repair, can_retry=lambda: allowed)
            return output, repair.call_count
        self.assertEqual(attempt("We've got time tomorrow.", "我们有时间。", "我们明天有时间。"),
                         ("我们明天有时间。", 1))
        self.assertEqual(attempt("I cannot go tomorrow.", "我不能去。", "我明天能去。"), ("我不能去。", 1))
        self.assertEqual(attempt("No buses tomorrow.", "没车。", "明天有车。"), ("没车。", 1))
        self.assertEqual(attempt("I'll go the day after tomorrow.", "后天去。", "明天去。"), ("后天去。", 0))
        self.assertEqual(attempt("2 meetings tomorrow.", "两次会。", "明天有3次会。"), ("两次会。", 1))
        self.assertEqual(attempt("We met yesterday.", "我们见面了。", "昨天见的。", False), ("我们见面了。", 0))
        self.assertEqual(attempt("I'd rather stay.", "我想留下 I'd rather stay.", "我宁愿留下。"),
                         ("我宁愿留下。", 1))

    def test_repair_uses_one_reverse_batch_and_simplified_output(self):
        m = MandarinSpeech.__new__(MandarinSpeech)
        m.qingyi_tokenizer, m.qingyi, m.simplify = Mock(), Mock(), Mock()
        m.qingyi_tokenizer.encode.side_effect = lambda x, out_type: [x]
        m.qingyi_tokenizer.decode.side_effect = lambda x: x[0]
        m.simplify.convert.return_value = "明天下雨"
        m.qingyi.translate_batch.return_value = [fake_result("明天下雨"), fake_result("<2zh>")]
        self.assertEqual(m.repair_chinese(["Rain tomorrow?", "Unknown."]), ["明天下雨？", None])
        self.assertEqual(m.qingyi.translate_batch.call_args.args[0],
                         [["<2zh>", "Rain tomorrow?"], ["<2zh>", "Unknown."]])
