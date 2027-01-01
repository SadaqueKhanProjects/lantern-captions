Lantern Captions for Mac

OpenAI Whisper and Silero VAD

Lantern uses Whisper base.en and multilingual base converted by SYSTRAN.
https://huggingface.co/Systran/faster-whisper-base.en
https://huggingface.co/Systran/faster-whisper-base
Silero VAD is distributed with faster-whisper 1.2.1. The MIT licences are
included in Whisper-LICENSE.txt and Silero-VAD-LICENSE.txt.

Mandarin speech

Lantern uses the unmodified 960 ms punctuated INT8 X-ASR model, dated
2026-06-05, from the k2-fsa sherpa-onnx model releases.
https://huggingface.co/GilgameshWind/X-ASR-zh-en
https://github.com/Gilgamesh-J/X-ASR
https://github.com/k2-fsa/sherpa-onnx/releases/tag/v2.0.4
X-ASR and sherpa-onnx use the Apache License 2.0, included at
../packages/sherpa_onnx-2.0.4.dist-info/licenses/LICENSE.
The portable build links the Python extension directly to its bundled
ONNX Runtime and omits the unused C and C++ API libraries.
For Microsoft's ONNX Runtime 1.28.2, see ../models/sherpa-licenses/LICENSE
and ../models/sherpa-licenses/ThirdPartyNotices.txt.

Korean to English

QuickMT Korean to English by quickmt, converted to CTranslate2 INT8
by value-productions. Lantern distributes the conversion unchanged.
https://huggingface.co/quickmt/quickmt-ko-en
https://huggingface.co/value-productions/quickmt-ko-en-int8
https://creativecommons.org/licenses/by/4.0/
See ../models/quickmt-ko-en/README.md for conversion details.

Bilingual translation for names and optional repairs

QingYi-MT-140M by maximeIci. Unmodified CTranslate2 INT8 model
and SentencePiece tokenizer. See QingYi-LICENSE.txt for the MIT licence.
https://huggingface.co/maximeIci/QingYi-MT-140M

Chinese and English translation

Argos Translate distributes the English to Chinese and Chinese to English models.
https://argos-net.com/v1/translate-en_zh-1_9.argosmodel
https://argos-net.com/v1/translate-zh_en-1_9.argosmodel
The models and tokenizers are unchanged.
See ../models/translate/README.md and ../models/mandarin/README.md
for attribution to Jörg Tiedemann and Santhosh Thottingal. The original
OPUS models are licensed under Creative Commons Attribution 4.0 International.
https://creativecommons.org/licenses/by/4.0/

SentencePiece is distributed under Apache 2.0. See SentencePiece-LICENSE.txt.

Simplified Chinese

OpenCC-Python by Yichen Huang and contributors includes dictionary data
and configurations from OpenCC. See ../packages/opencc/NOTICE.txt and
../packages/opencc_python_reimplemented-0.1.7.dist-info/LICENSE.txt.
https://github.com/yichen0831/opencc-python
https://github.com/BYVoid/OpenCC

Portable distributions

Both Mac downloads include Python 3.11 and its bundled dependencies from
python-build-standalone. Their notices are in ../runtime/licenses.
Individual Python package notices are retained under ../packages,
including onnxruntime/ThirdPartyNotices.txt. The staged faster-whisper
audio.py is adapted for PCM arrays. File decoding and PyAV are omitted.
See SOURCES.txt for additional licence sources and original file hashes.
