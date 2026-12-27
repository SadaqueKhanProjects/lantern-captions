"""Download and verify the local inference models at setup time. Requires Python 3.11+."""

import argparse
import hashlib
from pathlib import Path
import shutil
import tarfile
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
MULTILINGUAL = (
    "https://huggingface.co/Systran/faster-whisper-base/resolve/"
    "ebe41f70d5b6dfa9166e2c581c45c9c0cfc57b66/"
)
MULTILINGUAL_FILES = {
    "config.json": "56a6d8110d311f19c8f0471e562832c7527f146b567275bfca59fcf7c184da9a",
    "tokenizer.json": "fb7b63191e9bb045082c79fd742a3106a12c99513ab30df4a0d47fa6cb6fd0ab",
    "vocabulary.txt": "34ce3fe1c5041027b3f8d42912270993f986dbc4bb34cf27f951e34a1e453913",
    "model.bin": "d01c3014881c9c6f3133c182f3d2887eb6ca1c789a7538c5c007196857a0a6a9",
}
KOREAN = (
    "https://huggingface.co/manancode/opus-mt-ko-en-ctranslate2-android/resolve/"
    "c4244f86b2e687bc6c66d55ea188e217bf304a9d/"
)
KOREAN_FILES = {
    "config.json": "8f6496adfc930cbfecbe8281112197705c488fab47d34b4829b06d7f478909af",
    "model.bin": "777822da53524112be3b198dfbe59026d4de04f68175d1ba1ddfd9d0361c4cca",
    "shared_vocabulary.json": "598510ee69f4cbdaeed42f5a583f0a1260b175199a277ef79b2504ffac1565de",
    "source.spm": "c9496f7c2be9aecb84c751ae9f35a875915dde8e3892f652a5c76811ab2a0f49",
    "README.md": "0d20c49fe1276f5b932abfdf3fca9e97b1a1d14cef02b31b512dfdd077811a8e",
}
X_ASR = "sherpa-onnx-x-asr-960ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05"
X_ASR_URL = f"https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/{X_ASR}.tar.bz2"
X_ASR_SHA = "0a92b798bd6801c333c7ce8aebf5ba769bfe7f3f3511699a67837b2288428603"
X_ASR_FILES = {
    "encoder.int8.onnx": "017e3cf23097302dbc57ebd72cf4a209cf55c367920669e2d9ce9c0381a96ddd",
    "decoder.onnx": "a1cbc9eac2d5e3fb6617a218c67ad6daaa7f4e0fd225f08b2c22ab0413c8c257",
    "joiner.int8.onnx": "aedb7fa697b2ab43f20499826fff7c997eea7d67db77be97769aeeeb726e63b3",
    "tokens.txt": "b818a60878b9aae978cbb8ad594acbd403d76d1af2e31ef4197c84e2dbdba27c",
}
HUB_MODELS = {
    "whisper": (WHISPER, WHISPER_FILES),
    "multilingual": (MULTILINGUAL, MULTILINGUAL_FILES),
    "korean": (KOREAN, KOREAN_FILES),
    "sherpa-licenses": ("https://raw.githubusercontent.com/microsoft/onnxruntime/v1.28.2/", {
        "LICENSE": "2f07c72751aed99790b8a4869cf2311df85a860b22ded05fa22803587a48922c",
        "ThirdPartyNotices.txt": "0e07b95f3a8d6230037707c5c4a2b554d12c4cb67369669ac255635528ffcee2",
    }),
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
MANDARIN_FILES = {
    "sentencepiece.model": "72600ea476b3e3b76763919c3a30ef5104d9b473b19567d45251f56034264f54",
    "model/config.json": "b28e3136fc7a103e29585c10c8124849fb01d649531f58e00cbe240111560cd7",
    "model/shared_vocabulary.json": "c980413009e8041fc42c81730ad4b72ab6cb1313b3b89b1ced261fe5e177b024",
    "model/model.bin": "edd8c8a6863d36959613ff291074627a1635fab2f51b872ef437e924d238921a",
    "README.md": "1bb7a1261520b8f7d1f94b7fd108c0ccfd7333a3e40a2256df274df0a2ff1cc8",
}
ARGOS_MODELS = {
    "translate": (ARGOS, ARGOS_SHA, ARGOS_FILES),
    "mandarin": ("translate-zh_en-1_9", "62e7af5a3a48b530e47b7b3e5c78c2de79073ecd815750d2bf3ab35b4a67da2d",
                 MANDARIN_FILES),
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


def install_mandarin_speech(destination, temp):
    if all(verified(destination / name, digest) for name, digest in X_ASR_FILES.items()):
        return
    archive = temp / "x-asr.tar.bz2"
    download(X_ASR_URL, archive, X_ASR_SHA)
    # Stream only the four regular files. Exclude links, examples and arbitrary paths.
    allowed = {f"{X_ASR}/{name}": name for name in X_ASR_FILES}
    with tarfile.open(archive, "r|bz2") as package:
        for entry in package:
            if entry.isfile() and entry.name in allowed:
                with package.extractfile(entry) as src, (temp / allowed[entry.name]).open("wb") as out:
                    shutil.copyfileobj(src, out)
    for name, digest in X_ASR_FILES.items():
        if not verified(temp / name, digest):
            raise ValueError(f"Unexpected SHA-256 checksum for X-ASR {name}")
    destination.mkdir(exist_ok=True)
    for name in X_ASR_FILES:
        (temp / name).replace(destination / name)


def install(root):
    # Stage on the same volume. An interruption never exposes a partial file,
    # and a rerun skips completed files even without an internet connection.
    root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as staging:
        temp = Path(staging)
        install_mandarin_speech(root / "x-asr", temp)
        for group, (base, files) in HUB_MODELS.items():
            folder = root / group
            folder.mkdir(exist_ok=True)
            for name, digest in files.items():
                if not verified(folder / name, digest):
                    download(base + name, temp / name, digest)
                    (temp / name).replace(folder / name)

        for group, (identifier, checksum, files) in ARGOS_MODELS.items():
            translation = root / group
            if all(verified(translation / name, digest) for name, digest in files.items()):
                continue
            archive = temp / f"{identifier}.argosmodel"
            download(f"https://argos-net.com/v1/{archive.name}", archive, checksum)
            # Unpack only the runtime files and upstream attribution, skipping Stanza.
            (temp / "model").mkdir(exist_ok=True)
            with ZipFile(archive) as package:
                for name, digest in files.items():
                    with package.open(f"{identifier}/{name}") as source, (temp / name).open("wb") as out:
                        shutil.copyfileobj(source, out)
                    if not verified(temp / name, digest):
                        raise ValueError(f"Unexpected SHA-256 checksum for {identifier}/{name}")
            (translation / "model").mkdir(parents=True, exist_ok=True)
            for name in files:
                (temp / name).replace(translation / name)


def bundle(root, destination):
    """Copy only checksum-pinned runtime files and model credits on both Macs."""
    install(root)
    groups = {group: files for group, (_, files) in HUB_MODELS.items()}
    groups["x-asr"] = X_ASR_FILES
    groups.update({group: files for group, (_, _, files) in ARGOS_MODELS.items()})
    manifest = {Path(group) / name: digest
                for group, files in groups.items() for name, digest in files.items()}
    # Reused development bundles may contain unexpected or stale assets.
    # Leave unknown files untouched and keep them out of signed builds.
    if destination.is_symlink():
        raise ValueError(f"Unexpected models directory symlink: {destination}")
    for path in destination.rglob("*"):
        if path.is_symlink() or (not path.is_dir() and path.relative_to(destination) not in manifest):
            raise ValueError(f"Unexpected bundled model file: {path}. Use a fresh build directory.")
    for relative, digest in manifest.items():
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / relative, target)
        if not verified(target, digest):
            raise ValueError(f"Unexpected SHA-256 checksum for {relative}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, help="Directory for speech and translation models")
    parser.add_argument("--bundle", type=Path, help="Copy verified files into the app's models directory")
    args = parser.parse_args()
    root = args.root.expanduser()
    try:
        if args.bundle:
            bundle(root, args.bundle.expanduser())
        else:
            install(root)
    except (OSError, ValueError, BadZipFile, tarfile.TarError) as exc:
        raise SystemExit(f"Model setup failed: {exc}. Rerun setup to retry.") from exc
    print("Verified Whisper base.en and base, X-ASR, Korean to English OPUS-MT and both Chinese/English Argos models.")
