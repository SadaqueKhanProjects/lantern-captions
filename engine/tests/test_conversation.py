import unittest

from engine.conversation import _LINES, interpret


class ConversationTests(unittest.TestCase):
    def test_unfinished_pronouns_and_hesitations_stay_unfinished(self):
        self.assertEqual(interpret("  he... "), ("他……", "He…"))
        self.assertEqual(interpret("I …"), ("我……", "I…"))
        self.assertEqual(interpret("She……"), ("她……", "She…"))
        self.assertEqual(interpret("Um..."), ("嗯……", "Um…"))
        for phrase in ("He?", "You.", "They left...", "She... really?", "It's..."):
            self.assertIsNone(interpret(phrase))

    def test_core_examples(self):
        for phrase, zh, en in (
            ("It’s a piece of cake.", "这太简单了！", "This is so easy!"),
            ("Can you give me a hand?", "你能帮我一下吗？", "Can you help me for a moment?"),
            ("I'm running late.", "我快迟到了。", "I'm about to be late."),
            ("It's up to you.", "你决定吧。", "You decide."),
        ):
            with self.subTest(phrase=phrase):
                self.assertEqual(interpret(phrase), (zh, en))

    def test_replies_do_not_take_over_questions_or_sarcasm(self):
        self.assertEqual(interpret("Yeah, totally!"), ("没错！", "That's right!"))
        self.assertEqual(interpret("Oh, oh."), ("哦。", "Oh."))
        self.assertEqual(interpret("Yeah.", "Would you like some tea?"), ("好啊。", "Yes, please."))
        self.assertEqual(interpret("Okay..."), ("好……", "Okay…"))
        self.assertEqual(interpret("Mm-hmm."), ("嗯。", "Mm-hmm."))
        for text in ("Yeah?", "All right?", "Oh dear.", "Yes, but not now.", "Yeah, right."):
            self.assertIsNone(interpret(text))
        self.assertEqual(interpret("Yeah, right.", "I can fly.")[0], "我才不信呢。")

    def test_address_register_and_tone(self):
        self.assertEqual(interpret("  TOM, could you please   lend me a hand? "),
                         ("汤姆，能麻烦你帮我一下吗？", "Tom, could I trouble you to help me for a moment?"))
        self.assertEqual(interpret("Will you give us a hand here?"),
                         ("你能在这儿帮我们一下吗？", "Can you help us here?"))
        self.assertEqual(interpret("Sorry, I’m running late!"),
                         ("对不起，我快迟到了！", "Sorry, I'm about to be late!"))
        self.assertEqual(interpret("I’m knackered."), interpret("I'm beat."))
        self.assertEqual(interpret("Are you having a laugh?"), interpret("Are you kidding me?"))
        self.assertEqual(interpret("Good morning!"), ("早上好！", "Good morning!"))
        self.assertNotEqual(interpret("I miss you."), interpret("I really miss you!"))

    def test_nonliteral_phrases_and_negation(self):
        self.assertEqual(interpret("It's not the end of the world.")[0], "没那么严重。")
        self.assertEqual(interpret("It's not that I don't care.")[0], "我不是不在乎。")
        self.assertEqual(interpret("Why don't we leave now?")[0], "我们现在就走吧，好吗？")
        self.assertEqual(interpret("I'm not running late.")[0], "我不会迟到。")
        self.assertEqual(interpret("I couldn't agree more.")[0], "我完全同意。")

    def test_whole_utterance_match_only(self):
        for phrase in (
            "", "It isn't a piece of cake.", "It's a piece of cake with icing.",
            "It's up to you to save us.", "Can you give me a hand grenade?",
            "Do not give me a hand.", "I'm running late for work.",
            "You're running late.", "I'm running late?   ", "I'm running late. Your call.",
            'He said, "Give me a hand."', "She said, it's up to you.",
        ):
            with self.subTest(phrase=phrase):
                self.assertIsNone(interpret(phrase))

    def test_literal_food_and_shopping(self):
        self.assertEqual(interpret("It's a piece of cake.", "What are you eating?")[0], "这是一块蛋糕。")
        self.assertEqual(interpret("A piece of cake.", "Was it difficult?")[0], "这太简单了！")
        self.assertIsNone(interpret("A piece of cake."))
        self.assertIsNone(interpret("A piece of cake?"))
        self.assertIsNone(interpret("I'm not buying it.", "Do you know the price?"))
        self.assertEqual(interpret("I'm not buying it.", "It was an accident.")[0], "我不信。")

    def test_reply_uses_only_supplied_context(self):
        self.assertEqual(interpret("I'm good.", "Would you like some tea?"), ("不用了，谢谢。", "No, thank you."))
        self.assertEqual(interpret("I'm good.", "How are you?"), ("我很好。", "I'm fine."))
        self.assertIsNone(interpret("I'm good.", "Do you want a fight?"))
        self.assertIsNone(interpret("I'm good."))
        self.assertEqual(interpret("I'm down.", "Wanna come with us?")[0], "我也参加。")
        self.assertIsNone(interpret("I'm down."))
        self.assertEqual(interpret("Break a leg!", "I've got an audition.")[0], "祝你演出顺利！")
        self.assertIsNone(interpret("Break a leg!"))

    def test_sarcasm_requires_a_strong_cue(self):
        for phrase in ("Oh, great!", "Great, just what I needed.", "Yeah, right.", "Brilliant!"):
            self.assertIsNone(interpret(phrase))
            self.assertIsNone(interpret(phrase, "The train wasn't cancelled."))
        self.assertEqual(interpret("Oh, great.", "We missed the last train.")[0], "这下可好了！")
        self.assertEqual(interpret("[sarcastically] Great!")[0], "这下可好了！")
        self.assertEqual(interpret("Yeah, right.", "I can fly.")[0], "我才不信呢。")

    def test_aliases_are_unique_and_reachable(self):
        seen = set()
        for alternatives, zh, en in _LINES:
            self.assertIn(zh[-1], "。！？")
            self.assertIn(en[-1], ".!?")
            for phrase in alternatives.split("|"):
                with self.subTest(phrase=phrase):
                    self.assertNotIn(phrase, seen)
                    self.assertEqual(interpret(phrase), (zh, en))
                    seen.add(phrase)


if __name__ == "__main__":
    unittest.main()
