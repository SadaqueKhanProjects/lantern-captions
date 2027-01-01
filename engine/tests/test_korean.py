"""Invented Korean dialogue. Unknown or ambiguous turns stay with the models."""
import unittest

from engine.korean import interpret
from engine.rendering import to_pinyin


class KoreanDialogueTests(unittest.TestCase):
    def test_meal_and_departure_formulas_keep_their_social_meaning(self):
        self.assertEqual(interpret("잘 먹겠습니다!"), ("Thanks for the food!", "谢谢，我开动了。"))
        self.assertEqual(interpret("잘먹었습니다."), ("Thanks for the meal.", "谢谢招待。"))
        self.assertEqual(interpret("안녕히 가세요."), ("Take care on your way.", "您慢走。"))
        self.assertEqual(interpret("안녕히 계세요."), ("Goodbye.", "再见。"))
        self.assertEqual(interpret("저 먼저 갈게요."), ("I'll head out first.", "我先走了。"))

    def test_honorifics_preserve_roles_without_inventing_gender(self):
        self.assertEqual(interpret("김 변호사님, 안녕하세요."),
                         ("Hello, Attorney Kim.", "金律师，您好。"))
        self.assertEqual(interpret("김 변호사님, 안녕하세요?"),
                         ("Hello, Attorney Kim.", "金律师，您好。"))
        self.assertIsNone(interpret("배고파요?"))
        english, chinese = interpret("윤교수님 잠시만요!")
        self.assertEqual((english, chinese), ("Professor Yoon, one moment, please.", "尹教授，请稍等。"))
        self.assertTrue(to_pinyin(chinese).startswith("Yǐn jiào shòu"))
        self.assertEqual(interpret("최 판사님，감사합니다."), ("Thank you, Judge Choi.", "崔法官，谢谢您。"))
        for text in ("김 선생님, 안녕하세요.", "박 교수님, 안녕하세요.", "윤 교수님이 질문이 있습니다.",
                     "김 변호사님, 안녕하세요. 저예요."):
            self.assertIsNone(interpret(text))

    def test_location_needs_an_implied_person_and_a_matching_question(self):
        self.assertEqual(interpret("지금 어디 계세요?"), ("Where are you now?", "您现在在哪儿？"))
        self.assertEqual(interpret("집이에요.", "어디세요?"), ("I'm at home.", "我在家。"))
        self.assertEqual(interpret("회사예요", "지금 어디에 계세요."), ("I'm at work.", "我在公司。"))
        for previous in ("", "어디 가세요?", "어디예요?", "김 교수님은 어디 계세요?", "네. 어디세요?"):
            self.assertIsNone(interpret("집이에요.", previous))

    def test_negative_question_confirmation_and_disagreement(self):
        for question in ("안 가요?", "안 가세요?", "가지 않아요？", "가지 않으세요?"):
            self.assertEqual(interpret("네.", question), ("That's right.", "对，不去。"))
            self.assertEqual(interpret("아니요.", question), ("No, that's not right.", "不是的。"))
            self.assertEqual(interpret("네, 안 가요.", question), ("That's right, I'm not going.", "对，我不去。"))
            self.assertEqual(interpret("아니요, 가요.", question), ("Actually, I'm going.", "不，我去。"))
        for previous in ("", "안 가요.", "왜 안 가요?", "안 가요? 가요?", "가요?"):
            self.assertIsNone(interpret("네.", previous))
        for reply in ("네?", "아니요？", "네, 내일 가요.", "네 명이에요.", "네. 뭐라고요?"):
            self.assertIsNone(interpret(reply, "안 가요?"))

    def test_short_answers_retain_the_relevant_predicate(self):
        self.assertEqual(interpret("없어요.", "증거가 있어요?"), ("No.", "没有。"))
        self.assertEqual(interpret("네.", "시간 있으세요?"), ("Yes.", "有。"))
        self.assertEqual(interpret("괜찮아요.", "괜찮으세요?"), ("I'm fine.", "我没事。"))
        self.assertIsNone(interpret("괜찮아요.", "커피 드실래요?"))
        self.assertIsNone(interpret("없어요.", "증거가 없어요?"))
        self.assertIsNone(interpret("없어요.", "증거가 있어요."))

    def test_other_utterances_stay_with_the_models(self):
        for text in ("", "...", "English", "커피 드시겠어요.", "정말 감사합니다.",
                     "안녕히 가세요?", "제가 더 잘 먹겠습니다.", "연락드릴게요. 내일 봐요."):
            self.assertIsNone(interpret(text))
