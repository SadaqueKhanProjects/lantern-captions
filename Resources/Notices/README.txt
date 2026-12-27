Lantern Captions for Mac

OpenAI Whisper and Silero VAD

Lantern uses Whisper base.en and multilingual base converted by SYSTRAN.
https://huggingface.co/Systran/faster-whisper-base.en
https://huggingface.co/Systran/faster-whisper-base
Silero VAD is distributed with faster-whisper 1.2.1. The MIT licences are
included in Whisper-LICENSE.txt and Silero-VAD-LICENSE.txt.

Korean to English

Lantern uses the Helsinki-NLP OPUS-MT Korean to English model in the
CTranslate2 INT8 conversion published by manancode. Lantern redistributes
the converted weights unchanged. See ../models/korean/README.md.
https://huggingface.co/Helsinki-NLP/opus-mt-ko-en
https://huggingface.co/manancode/opus-mt-ko-en-ctranslate2-android
The model and SentencePiece share the Apache License, Version 2.0.
The full licence text for both is included in SentencePiece-LICENSE.txt.

English to Chinese

The English to Chinese translation model is distributed by Argos Translate
https://argos-net.com/v1/translate-en_zh-1_9.argosmodel
The model and tokenizer are unchanged. See ../models/translate/README.md
for attribution to Jörg Tiedemann and Santhosh Thottingal. The original
OPUS model is licensed under Creative Commons Attribution 4.0 International
https://creativecommons.org/licenses/by/4.0/

Intel distribution

On Intel Macs, Python 3.11 and its bundled dependencies come from
python-build-standalone. Their notices are in ../runtime/licenses.
Individual Python package notices are retained under ../packages,
including onnxruntime/ThirdPartyNotices.txt. The staged faster-whisper
audio.py is adapted for PCM arrays. File decoding and PyAV are omitted.
See SOURCES.txt for additional licence sources and original file hashes.
