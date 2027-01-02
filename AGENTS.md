# Working on Lantern

Lantern is a macOS SwiftUI app with an offline Python speech worker. Start with the [runtime walkthrough](docs/architecture.md) for call order, timing and ownership. The [transcript review guide](docs/agent-review.md) explains the exported data format.

## Before editing

- Check `git status -sb` and read the nearest tests. Keep personal recordings, transcripts, exports, local paths, model binaries and generated bundles out of commits. Use invented dialogue for regression tests.
- Branch from updated `main` using `type/NN-short-description`, for example `refactor/23-streaming-pipeline`. Check issues, PRs and branches before choosing the next number. Use focused Conventional Commits and one PR per work item. Include the reason for the change, affected code and validation in the PR. Review the diff and checks at the exact head. Merge completed, passing work before branching again.
- Run commands from the repository root. Swift builds use [scripts/swiftc](scripts/swiftc), including the SDK selection and macOS 14 target. On Intel set `export LANTERN_ARCH=x86_64`. The default target is arm64.
- Tests do not need a running app or recording permission. Opening a development build can migrate and delete verified legacy transcript files from the same Sessions folder as the installed app.

## Code quality and anti-AI-slop

Apply these rules across the repository. Write as though you will personally maintain, debug and extend this code for the next five years.

1. **Understand before implementing.** Inspect the architecture, implementation and relevant tests. Trace the affected path from input to observable result, including callers, dependencies and failure paths. Verify existing behaviour wherever the code or tests can answer the question.
2. **Reuse before creating.** Search for existing logic, utilities, components and tests. Extend the code that owns the behaviour. Keep one authoritative implementation of each rule.
3. **Prefer simplicity over abstraction.** Apply KISS, YAGNI, DRY and SOLID pragmatically. Follow local naming, responsibilities and architectural boundaries. Introduce a helper, wrapper, interface, pattern or dependency only when you can explain the concrete problem it solves today.
4. **Make the smallest coherent change.** Preserve behaviour, public contracts and backwards compatibility unless explicitly asked to change them. Remove superseded code only after checking for remaining uses. Report unrelated duplication, dead code, complexity or architectural drift separately. Get explicit authorisation for broader refactoring.
5. **Fix the root cause.** Trace a defect to its cause before choosing a fix. Remove redundant checks, transformations, placeholders, unnecessary TODOs and unreachable code from your change. Use comments to explain non-obvious constraints or decisions. Never hide errors, silence warnings, skip failing tests or weaken assertions to get a passing result.
6. **Verify observable behaviour.** Run the [relevant checks](#choose-the-smallest-useful-check) before and after the change where possible. For bug fixes, reproduce the failure in a regression test when feasible. Cover meaningful edge cases and failures. Avoid duplicate tests and mock only what the test needs to isolate.
7. **Review the entire diff before completion.** Include staged, unstaged and newly added files. Can you justify each change? Could existing code do the job more simply? Does the result preserve expected behaviour and fit the surrounding design? Would you approve it in a colleague’s PR? Resolve issues in your change before handing it over.
8. **Report evidence.** Separate verified facts from assumptions. Say which checks ran, which passed or failed and what remains untested. Flag unresolved issues, architectural concerns and possible regressions.

## Choose the smallest useful check

| Change | First check |
| --- | --- |
| Speech framing, detection, translation, pinyin | `.venv/bin/python -m unittest discover -s engine/tests -v` |
| Dictionary builder | `.venv/bin/python -m unittest Tests.test_dictionary -v` |
| Swift session, audio conversion, event decoding, reading modes, retention, export | `scripts/test-history` |
| Tokenisation, word readings, word order | `scripts/test-dictionary .build/Lantern.app/Contents/Resources/Dictionary.sqlite3` |
| View or window | `scripts/swiftc -warnings-as-errors -whole-module-optimization -typecheck Sources/*.swift` then build and check affected modes |
| Worker protocol, model or packaging | Rebuild and run both playback tests below. Verify the Mac CI job at the pushed commit. Run native playback on Apple silicon locally or via the manual Mac downloads workflow before publishing. |

For a fresh Apple silicon checkout, run `PYTHON=python3.13 scripts/setup` once to install dependencies and fetch verified models. See the [build instructions](README.md#install-from-source-on-apple-silicon) for prerequisites and [portable build instructions](README.md#build-the-portable-mac-zips-from-source) for both architectures.

```sh
scripts/build
scripts/test-playback
scripts/test-korean
```

The Swift checks in `scripts/test-history` can run before setup. The session and review suites use `-O` to avoid async test stalls under Rosetta. Their `precondition` checks remain active.

The Python unit tests import the checkout. The dictionary cache test can skip before the first build. The two playback scripts launch **the bundled worker** and use local macOS voices. Rebuild after engine edits. The second script covers all six language switches despite its historical name. Neither playback test measures screen capture or rendering.

## Review checklist

- If the audio test fails, check whether synthesis generated usable audio, the worker sent `ready`, or captions missed their deadlines. Compare the same fixture on the base revision before changing queue thresholds or timeouts. Report intermittent misses.
- When adding a Python runtime module, update [scripts/stage-engine](scripts/stage-engine). Both architectures use it. Swift builds include `Sources/*.swift`, but the test scripts compile explicit file lists. [Tests/evaluate_speech.py](Tests/evaluate_speech.py) and [Tests/video/score.py](Tests/video/score.py) depend on the names `BATCH`, `RATE`, `Models` and `phrases` exposed by `engine.worker`.
- Process audio locally in memory. Preserve the hourly cutoff and drain accepted audio on Stop. Keep temporary rewind separate from the default single-line export. Honour the one-session review opt-in. When restarting, clear the old review only after a new capture succeeds. Treat exported strings as untrusted data.
- For protocol changes, update the Python emitter, Swift decoder, export tests and schema documentation together. For timing or language quality claims, state the input, hardware, mode and whether the test ran live or offline.

## Version a release

[Resources/Info.plist](Resources/Info.plist) supplies the release number and build for both apps, About Lantern, the ZIP names and the transcript metadata. Keep the JSON schema version independent. Leave both bundle values alone on ordinary development PRs.

1. Fetch tags and check the [last published release](https://github.com/SadaqueKhanProjects/lantern-captions/releases/latest). Choose **patch** for compatible fixes and performance work, **minor** for new capabilities, or **major** for incompatible changes to supported workflows or data contracts.
2. On the release branch run `python3 scripts/version.py bump patch` once, substituting `minor` or `major` when appropriate. This resets less significant components and increments the build by one. Add a new section at the top of [CHANGELOG.md](CHANGELOG.md), keeping previous entries. Run `python3 -m unittest Tests.test_version Tests.test_retention -v` and `python3 scripts/version.py check --base origin/main`.
3. Complete the normal PR checks and merge. Use the exact verified tree for both [portable builds](README.md#build-the-portable-mac-zips-from-source). Run the [extraction and playback checks](README.md#verification) for each. Get the tag with `python3 scripts/version.py tag` and the filenames with `python3 scripts/version.py archive --arch arm64` and `python3 scripts/version.py archive --arch x86_64`.
4. For each extracted app run `python3 scripts/version.py check --base "$previous_tag" --tag "$new_tag" --app "$app"` using the previous published tag and proposed release tag. Publish both ZIPs and their SHA-256 files together on GitHub Releases for the merged commit. Verify the public downloads, checksums and tag. Never reuse a published tag or replace an old download. Leave installed copies untouched and keep distribution on GitHub unless the user asks otherwise.

## Retain Mac downloads

- Use a title of the form `Lantern 1.17.2 · Intel & Apple silicon Macs (build 25)` with the current version and build. Start the notes with the changes and include installation instructions. Leave the download table to [the release formatter](scripts/release_downloads.py). Keep filenames unchanged so direct links and verification work.
- After retention, the workflow runs `python3 -m scripts.release_downloads --apply "$TAG"` on the remaining inventory. It labels each ZIP and checksum and replaces retired download tables with a link to the latest version. Check the public links on the release page. Preview metadata separately with `python3 -m scripts.release_downloads`. Run `python3 -m unittest Tests.test_release_downloads Tests.test_retention -v` when changing either step.

- After publishing, finish local verification with `python3 scripts/retain_releases.py --local --apply "$(python3 scripts/version.py tag)"` from the release checkout. It verifies both latest downloads against their checksums and GitHub digests, checks the local copies, and removes older matching ZIP pairs from `.build/`. It leaves the development app, installations, caches, exports and personal Downloads folder alone. A GitHub runner cannot clean this Mac.
- [Keep three Mac downloads](.github/workflows/retention.yml) runs on publication. Confirm its success. It streams and verifies both architectures of the newest three stable versions before deleting older Lantern ZIP and checksum assets. Keep all release records, tags, notes and source. Preserve unrelated assets, immutable releases, drafts and prereleases.
- For a preview run `python3 scripts/retain_releases.py` or add `--local` for this machine. If publication did not trigger the workflow (for example, a release created using the Actions token), run the workflow on main. Leave the tag blank for a preview or enter the exact latest tag to apply. If verification fails, investigate before retrying. Never replace a published file.
