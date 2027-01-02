"""One caption can contain direct replies and several neural translations."""
from types import SimpleNamespace
import unittest
from unittest.mock import Mock

from engine import korean
from engine.rendering import TranslationPart, translate
from engine.worker import MandarinSpeech, english_candidate


def result(*texts, scores=None):
    return SimpleNamespace(hypotheses=[[t] for t in texts], scores=scores or [-0.2] * len(texts))


class MandarinAssemblyTests(unittest.TestCase):
    def setUp(self):
        self.speech = speech = MandarinSpeech.__new__(MandarinSpeech)
        speech.tokenizer, speech.qingyi_tokenizer = Mock(), Mock()
        for tokenizer in (speech.tokenizer, speech.qingyi_tokenizer):
            tokenizer.encode.side_effect = lambda text, out_type: [text]
            tokenizer.decode.side_effect = lambda pieces: pieces[0]
        speech.translator, speech.qingyi = Mock(), Mock()
        self.general = speech.translator.translate_batch
        self.names = speech.qingyi.translate_batch

    def test_mixed_turns_use_two_batches_and_preserve_order(self):
        self.names.return_value = [result("Professor Li left."), result("Dr. Wang stayed.")]
        self.general.return_value = [result("I want to go home.")]
        line = self.speech.gloss("李教授走了。我想回家了。王医生留下了。", "", 3)
        self.assertEqual(line, "Professor Li left. I want to go home. Dr. Wang stayed.")
        self.assertEqual(self.names.call_args.args[0],
                         [["<2en>", "李教授走了。"], ["<2en>", "王医生留下了。"]])
        self.assertEqual(self.general.call_args.args[0], [["我想回家了。"]])
        self.assertEqual(self.names.call_count, 1)

    def test_second_required_batch_can_switch_to_greedy_but_never_try_a_third(self):
        self.names.return_value = [result("Mr. Gao is here.")]
        self.general.return_value = [result("<unk>")]
        line = self.speech.gloss("高先生来了。我先出去了。", "", 3, can_retry=lambda: False)
        self.assertIsNone(line)
        self.assertEqual(self.general.call_args.kwargs["beam_size"], 1)
        self.assertEqual(self.names.call_count, 1)

    def test_only_retry_the_broken_turn_when_spare_time_remains(self):
        self.general.return_value = [result("Where are you?"), result("<unk>")]
        self.names.return_value = [result("I'm at the airport.")]
        for available in (False, True):
            line = self.speech.gloss("你在哪儿？我在机场呢。", "", 3, can_retry=lambda: available)
            self.assertEqual(line, "Where are you? I'm at the airport." if available else None)
        self.assertEqual(self.names.call_count, 1)
        self.assertEqual(self.names.call_args.args[0], [["<2en>", "我在机场呢。"]])

    def test_empty_repair_keeps_the_original_and_the_next_turn_in_place(self):
        self.speech.simplify = SimpleNamespace(convert=str)
        self.names.return_value = [result(), result("我昨天买了票")]
        self.general.return_value = [result("我们有时间。"), result("我买了票。")]
        line, _ = translate("We've got time tomorrow. I bought tickets yesterday.",
                            self.speech.tokenizer, self.speech.translator, repair=self.speech.repair_chinese)
        self.assertEqual(line, "我们有时间。我昨天买了票。")


class SelectionTests(unittest.TestCase):
    def test_nearby_english_beams_retain_questions_times_and_numbers(self):
        candidates = result("I'll go.", "Can I go tomorrow at 6?", scores=[-0.2, -0.27])
        self.assertEqual(english_candidate(candidates, source="내일 6시에 갈까요?"),
                         "Can I go tomorrow at 6?")
        self.assertEqual(english_candidate(candidates, source="明天六点去吗？"),
                         "Can I go tomorrow at 6?")
        candidates.scores[1] = -0.8
        self.assertEqual(english_candidate(candidates, source="내일 6시에 갈까요?"), "I'll go.")

    def test_a_specific_night_is_not_replaced_by_a_less_precise_day(self):
        for source in ("我昨晚走了。", "어제 밤에 떠났어요."):
            candidates = result("I left last night.", "I left yesterday.")
            self.assertEqual(english_candidate(candidates, source=source), "I left last night.")

    def test_an_alternative_must_not_lose_a_number_or_reverse_a_negative(self):
        for source, first, other in [
            ("No buses tomorrow.", "没车。", "明天有车。"),
            ("I paid 1,000 yuan.", "我付了1000元。", "我付了钱。"),
            ("I paid 30 yuan.", "我付了20元。", "我付了钱。"),
        ]:
            model = Mock()
            model.translate_batch.return_value = [result(first, other, scores=[-0.2, -0.22])]
            self.assertEqual(translate(source, Mock(), model, refine=False), (first, None))
        english = result("I can't go.", "I can go tomorrow.")
        self.assertEqual(english_candidate(english, source="내일 못 가요."), "I can't go.")

    def test_prefer_intact_mandarin_beams_before_using_more_time(self):
        for source, first, better in [
            ("I can't come tomorrow.", "我明天能来。", "我明天不能来。"),
            ("I'm free tomorrow.", "我有空。", "我明天有空。"),
            ("I bought 30 tickets.", "我买了3张票。", "我买了30张票。"),
        ]:
            model, retry = Mock(), Mock()
            model.translate_batch.return_value = [result(first, better, scores=[-0.2, -0.24])]
            self.assertEqual(translate(source, Mock(), model, repair=retry), (better, None))
            retry.assert_not_called()

    def test_unresolved_garbage_cannot_leave_a_false_partial_caption(self):
        parts = [TranslationPart("Welcome!", "欢迎！"), TranslationPart("He bought a train ticket.")]
        for broken in ("<unk>", "기차표", "�", "<2zh>", "..."):
            model = Mock()
            model.translate_batch.return_value = [result(broken)]
            self.assertEqual(translate(parts, Mock(), model, refine=False), (None, None))
            retry = Mock(return_value=["他买了一张火车票。"])
            self.assertEqual(translate(parts, Mock(), model, repair=retry), ("欢迎！他买了一张火车票。", None))

    def test_retry_uses_the_same_idiom_expansion(self):
        model = Mock()
        model.translate_batch.return_value = [result("<unk>")]
        retry = Mock(return_value=["他透露了计划的秘密。"])
        translate("He spilled the beans about the plan.", Mock(), model, repair=retry)
        retry.assert_called_once_with(["He revealed the secret about the plan."])

    def test_ambiguous_korean_offer_requires_meal_context(self):
        self.assertEqual(korean.interpret("다음에는 제가 살게요.", "잘 먹었어요!"),
                         ("It's on me next time.", "下次我请客。"))
        self.assertIsNone(korean.interpret("제가 살게요.", "어디서 살 거예요?"))
        self.assertIsNone(korean.interpret("제가 살게요?", "잘 먹었어요!"))
        self.assertEqual(len(korean.plan("저기요? 자리 있어요?", "")), 2)
        self.assertEqual(len(korean.plan("지금 2.5도예요. 밖이 춥네요.", "")), 1)
