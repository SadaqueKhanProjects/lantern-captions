"""Download the two local inference models at setup time. Requires Python 3.11+."""

import argparse
import hashlib
from pathlib import Path
import shutil
import tempfile
from urllib.request import Request, urlopen
from zipfile import BadZipFile, ZipFile

WHISPER = (
    "https://huggingface.co/Systran/faster-whisper-base.en/resolve/"
    "3d3d5dee26484f91867d81cb899cfcf72b96be6c/"
)
WHISPER_FILES = {
    "config.json": "f3bc3821e9fc76a27bae538e11ae5b677dcdd352b4600429ce7951d398569aeb",
    "tokenizer.json": "929c5252409436dce1b38a75d1abbcb5e132d170d8e324e4e04ed915fa2d22df",
    "vocabulary.txt": "ff77588746d3a2595d32ab5b69ffd7b95ce2441ac57533cb66fc3eb575a115cf",
    "model.bin": "2a166925539a16005f14ff328359f9b9adb9dc4fb631bb3b227526862e93e2ef",
}
ARGOS = "translate-en_zh-1_9"
ARGOS_SHA = "433e7c4f034d87fbe2353161e05f18646d7999452f801a4e1f0378522b9850ab"
ARGOS_FILES = {
    "sentencepiece.model": "872224b85a11edc9d769a94949fd387b67ea85b50708db9f91f32f5b497a9af3",
    "model/config.json": "3a8660f12559a223969532ff191e5e6f50d4ff24164517edbd6a5090dc5144c6",
    "model/shared_vocabulary.json": "c0b6e24705ec0489d5b810de365959c1013aecd644cfeca161b54ea1df6a7dc0",
    "model/model.bin": "1a039114d9456b6528fabb65b455b6f156319634a0f984b1f6018f7737d67598",
    "README.md": "050e546664f0e70d80b6f83aa1da5f04ee85335f4a1b62d1c89184f76100b5dc",
}


def verified(path, digest):
    if not path.is_file():
        return False
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest() == digest


def download(url, path, digest):
    print(f"Downloading {path.name}…", flush=True)
    request = Request(url, headers={"User-Agent": "Lantern-Captions/1.0"})
    with urlopen(request, timeout=90) as response, path.open("wb") as output:
        shutil.copyfileobj(response, output)
    if not verified(path, digest):
        raise ValueError(f"Unexpected SHA-256 checksum for {path.name}")


def install(root):
    # Stage on the same volume. An interruption never exposes a partial file,
    # and a rerun skips completed files even without an internet connection.
    speech = root / "whisper"
    translation = root / "translate"
    speech.mkdir(parents=True, exist_ok=True)
    (translation / "model").mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as staging:
        temp = Path(staging)
        for name, digest in WHISPER_FILES.items():
            if not verified(speech / name, digest):
                download(WHISPER + name, temp / name, digest)
                (temp / name).replace(speech / name)

        if all(verified(translation / name, digest) for name, digest in ARGOS_FILES.items()):
            return
        archive = temp / f"{ARGOS}.argosmodel"
        download(f"https://argos-net.com/v1/{archive.name}", archive, ARGOS_SHA)
        # Unpack only the runtime files and upstream attribution, skipping Stanza.
        (temp / "model").mkdir()
        with ZipFile(archive) as package:
            for name, digest in ARGOS_FILES.items():
                with package.open(f"{ARGOS}/{name}") as source, (temp / name).open("wb") as out:
                    shutil.copyfileobj(source, out)
                if not verified(temp / name, digest):
                    raise ValueError(f"Unexpected SHA-256 checksum for {name}")
        for name in ARGOS_FILES:
            (temp / name).replace(translation / name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, help="Directory to hold whisper/ and translate/")
    try:
        install(parser.parse_args().root.expanduser())
    except (OSError, ValueError, BadZipFile) as exc:
        raise SystemExit(f"Model setup failed: {exc}. Rerun setup to retry.") from exc
    print("Verified Whisper base.en and Argos English to Chinese 1.9.")
