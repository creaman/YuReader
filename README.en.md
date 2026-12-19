# YuReader · 柚读

**1.0.0 · Build 99**　 Apple Silicon · macOS 14+ · AGPL-3.0-only

[Website](https://yureader.xueqiusoft.com/) · [中文](README.md) · [User guide](Docs/GUIDE.md) · [Build](Docs/BUILD.md) · [Privacy](Docs/PRIVACY.md) · [Third-party notices](Docs/THIRD_PARTY.md)

A native macOS paper reader for Apple Silicon. Skim a paper, read the Chinese translation beside the original, then follow citations back to the PDF. The interface and detailed guides are in Chinese.

## Get YuReader

Build 99 is available as source. To try it now, follow the [local build steps](#build-from-source). Signed installers and SHA-256 checksums will be published on [GitHub Releases](https://github.com/creaman/YuReader/releases). Choose the .dmg file when available. GitHub’s source archives contain the project files.

![Original and Chinese PDFs in YuReader, using a purpose-written example](Docs/images/reading.png)

## First session

1. Drop a PDF into the library. Press ⌘K to switch papers and ⌘F to find text. Select text to highlight or leave a comment. Reading and annotation work offline.
2. For AI features, open Settings with ⌘, and add your own endpoint and API key under 模型服务. Choose, test and save models under 模型分配. Your provider may charge for usage.
3. Choose 速读 for a short overview or 精读 for a detailed explanation. Ask SideChat about a selection and follow its citations. Choose 仅当前论文 to restrict retrieval to this paper.
4. Choose 翻译 for a translated PDF. Install the optional components when prompted. Scans may need 高级文档解析 for OCR.

Online services may receive text, images, questions and context. Check automatic indexing and provider terms before importing sensitive documents. Verify equations, quantities and claims against the original.

## Build from source

Building YuReader requires macOS 14 or later on Apple Silicon and Xcode Command Line Tools. If you already have a checkout, run the last two commands from its root.

```sh
git clone https://github.com/creaman/YuReader.git
cd YuReader
./build.sh --app
open build/1.0.0/YuReader.app
```

Local builds use an ad hoc signature. The first build fetches a checksum-verified private runtime archive. No system Python or Docker installation is required to build or use the app. Back up your library before testing. Backups exclude API keys.

## Project

[Report a bug](https://github.com/creaman/YuReader/issues) · [Changes](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Acceptance criteria](Docs/TESTING.md)

YuReader's own code, icon, documentation, website and original screenshots are copyright Hangzhou Xueyou Technology Co., Ltd., authored by Creaman Xu, and released under [AGPL-3.0-only](LICENSE). Third-party packages, fonts and weights have their own terms. See the [distribution checklist](Docs/DISTRIBUTION.md).

Privacy requests · [privacy@xueqiusoft.com](mailto:privacy@xueqiusoft.com)
