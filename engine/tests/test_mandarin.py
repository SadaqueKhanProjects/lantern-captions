"""Invented dialogue. No recordings, model downloads or user sessions."""
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, call

from engine.mandarin import clarify_titles, model_input, short_reply, translation_parts, turns
from engine.rendering import to_pinyin
from engine.worker import MandarinSpeech


class DialogueTests(unittest.TestCase):
    def test_title_and_pinyin_use_the_same_surname_reading(self):
        self.assertEqual(clarify_titles("曾教授来了", "曾教授在吗"), "Professor Zeng来了")
        self.assertEqual(clarify_titles("我曾教授英语", "曾教授在吗"), "我曾教授英语")
        self.assertTrue(to_pinyin("曾教授来了").startswith("Zēng jiào shòu"))
        self.assertIn("rén lǜ shī", to_pinyin("谢谢任律师"))
        self.assertTrue(to_pinyin("我曾教授英语").startswith("Wǒ céng"))
        self.assertTrue(to_pinyin("我的责任").endswith("zé rèn"))

    def test_answers_to_negative_questions_preserve_the_action(self):
        self.assertEqual(short_reply("对，我不去了。", "你今天不去吗？"), "No, I'm not going.")
        self.assertEqual(short_reply("我来", "你不来了吗"), "Yes, I am coming.")
        for answer in ("我不去吗？", "她不去了。", "不喝了。", "不去医院。"):
            self.assertIsNone(short_reply(answer, "你今天不去吗？"))
        self.assertIsNone(short_reply("不去。", "他不去吗？"))

    def test_answers_need_a_matching_question(self):
        for question, answer, english in [
            ("你会游泳吗", "不会", "No."),
            ("她回来了吗？", "还没有", "Not yet."),
            ("你有没有看过", "嗯，没有！", "No."),
            ("你有门票吗", "有", "Yes, I do."),
            ("你有零钱吗", "没有", "No."),
            ("你有没有听到我说话", "听到了。", "I heard you."),
            ("你知道他有没有票吗", "不知道", "I don't know."),
        ]:
            with self.subTest(question=question, answer=answer):
                self.assertEqual(short_reply(answer, question), english)
                self.assertIsNone(short_reply(answer, "我昨天去了公园"))
        for reply in ("没有？", "没有吗", "没有时间", "还有", "不会", "听到了"):
            self.assertIsNone(short_reply(reply, "你有零钱吗"))

    def test_ambiguous_or_incomplete_frames(self):
        self.assertEqual(model_input("很害怕", "我当时"), "我当时很害怕")
        self.assertEqual(model_input("有更多机会", "我们一直希望"), "我们一直希望有更多机会")
        for prior, current in [("我当时", "他很害怕"), ("我准备", "别说了"),
                               ("我希望", "明天见"), ("我准备。", "学会游泳"),
                               ("我刚才", "真的很贵吗"), ("我当时很紧张", "觉得很累")]:
            self.assertEqual(model_input(current, prior), current)

    def test_location_replies_resolve_only_a_matching_subject(self):
        self.assertEqual(model_input("去图书馆", "你去哪儿？"), "我去图书馆")
        self.assertEqual(model_input("回家了", "她去哪里了"), "她回家了")
        self.assertEqual(model_input("在办公室", "他现在在哪"), "他在办公室")
        for question, reply in [("他在哪", "在哪儿"), ("你去哪", "我去学校"),
                                ("她去哪儿", "回忆一下"), ("你们去哪", "去商店")]:
            self.assertEqual(model_input(reply, question), reply)

    def test_topic_sensitive_word_senses(self):
        self.assertEqual(model_input("还是不够花", "这个月的收入很低"), "还是不够用")
        self.assertEqual(model_input("还是你打工的", "这些钱谁给你的"), "还是你打工赚的")
        self.assertEqual(model_input("他不走走的是我", "她刚刚辞职"), "他不离开，离开的是我")
        for previous, current in [("去花店", "有足够花吗"), ("我们去散步", "他不走走的是我"),
                                  ("买一束花", "不够花"), ("我送你的", "还是你打工的")]:
            self.assertEqual(model_input(current, previous), current)

    def test_adjacent_titles_keep_the_surname_without_guessing_gender(self):
        self.assertEqual(clarify_titles("高医生不在", "请问高医生到了吗"), "Doctor Gao不在")
        self.assertEqual(clarify_titles("高老师不在", "请问高医生到了吗"), "高老师不在")
        self.assertEqual(clarify_titles("一位老教授", "一位老教授"), "一位老教授")
        self.assertEqual(clarify_titles("高律师", ""), "高律师")

    def test_descriptions_do_not_introduce_a_companion(self):
        self.assertEqual(model_input("她去了车站一个女的头发很长", ""), "她去了车站，一个女的，头发很长")
        self.assertEqual(model_input("她看到一个女的头发很长", ""), "她看到一个女的头发很长")

    def test_short_punctuated_asides_keep_their_sentence(self):
        for text in ("坐好。小明。", "我不明白。为什么？", "天亮了。没错。我们该回去了。"):
            self.assertEqual(translation_parts(text), [text])
        self.assertEqual(translation_parts("票买了吗？没有"), ["票买了吗？", "没有"])
        self.assertEqual(translation_parts("明天去吗？我不去"), ["明天去吗？", "我不去"])

    def test_leave_ambiguous_boundaries_alone(self):
        for text in ("你有没有伞", "他走了以后", "你干吗跑这么快", "医生用了止痛的吗啡",
                     "我不能告诉你为什么", "明天呢我们再说", "太贵了是吧帮我问问", "你今天想吃什么？"):
            self.assertEqual(turns(text), [text])
        self.assertEqual(turns("你会滑雪吗？ 不会"), ["你会滑雪吗？", "不会"])
        self.assertEqual(turns("你要去吗我还没决定"), ["你要去吗", "我还没决定"])
        self.assertEqual(turns("他回来了对吧是的他在楼上"), ["他回来了对吧", "是的", "他在楼上"])
        self.assertEqual(turns("我不应该离开为什么"), ["我不应该离开", "为什么"])
        self.assertEqual(turns("你们有车对吧有没有迟到一般不会"), ["你们有车对吧", "有没有迟到", "一般不会"])
        self.assertEqual(turns("他走了。她留下了。"), ["他走了。", "她留下了。"])
        crowded = "一！二！三！四！"
        self.assertEqual(turns(crowded), [crowded])


class GlossTests(unittest.TestCase):
    def setUp(self):
        self.speech = MandarinSpeech.__new__(MandarinSpeech)
        self.speech.tokenizer = Mock()
        self.speech.tokenizer.encode.side_effect = lambda text, out_type: [text]
        self.speech.translator = Mock()
        self.batch = self.speech.translator.translate_batch

    def test_named_references_keep_one_model_for_the_whole_caption(self):
        self.speech.qingyi_tokenizer = tokenizer = Mock()
        self.speech.qingyi = model = Mock()
        tokenizer.encode.side_effect = lambda text, out_type: [text]
        tokenizer.decode.side_effect = lambda pieces: pieces[0]
        model.translate_batch.return_value = [
            SimpleNamespace(hypotheses=[[text]]) for text in ["Is Attorney Ma here?", "Not yet."]
        ]
        self.assertEqual(self.speech.gloss("马律师在吗？他还没到呢。", "", 3), "Is Attorney Ma here? Not yet.")
        self.batch.assert_not_called()
        model.translate_batch.assert_called_once_with(
            [["<2en>", "马律师在吗？"], ["<2en>", "他还没到呢。"]],
            beam_size=2, num_hypotheses=2, max_decoding_length=80, return_scores=True,
            repetition_penalty=1.05, no_repeat_ngram_size=4,
        )

    def test_batch_restores_turn_order_and_skips_resolved_answers(self):
        self.batch.return_value = [
            SimpleNamespace(hypotheses=[["He's back, right?"]]),
            SimpleNamespace(hypotheses=[["<unk>"], ["He's upstairs."]]),
        ]
        result = self.speech.gloss("他回来了对吧是的他在楼上", "", 3)
        self.assertEqual(result, "He's back, right? That's right. He's upstairs.")
        self.batch.assert_called_once_with([["他回来了对吧"], ["他在楼上"]], beam_size=3,
                                           num_hypotheses=3, max_decoding_length=80, return_scores=True, no_repeat_ngram_size=5)

    def test_never_publish_a_half_translated_exchange(self):
        self.batch.return_value = [
            SimpleNamespace(hypotheses=[["Are you coming?"]]),
            SimpleNamespace(hypotheses=[["<unk>"], ["没想好"]]),
        ]
        self.assertIsNone(self.speech.gloss("你来吗我没想好", "", 3))

    def test_backlog_uses_one_input_or_no_inference(self):
        self.assertEqual(self.speech.gloss("不会", "你会开车吗", 1), "No.")
        self.batch.assert_not_called()
        self.batch.return_value = [SimpleNamespace(hypotheses=[["Coming? No."]])]
        self.speech.gloss("你来吗我不来", "", 1)
        self.assertEqual(self.speech.tokenizer.encode.call_args_list, [call("你来吗我不来", out_type=str)])
        self.assertEqual(self.batch.call_args.kwargs["beam_size"], 1)
