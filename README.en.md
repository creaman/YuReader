# YuReader · 柚读

**1.1.0 · Build 111**　 Apple Silicon · macOS 14+ · AGPL-3.0-only

[Website](https://yureader.xueqiusoft.com/) · [中文](README.md) · [User guide](Docs/GUIDE.md) · [Build](Docs/BUILD.md) · [Privacy](Docs/PRIVACY.md) · [Third-party notices](Docs/THIRD_PARTY.md)

A native macOS paper reader for Apple Silicon. Skim a paper, read the Chinese translation beside the original, then follow citations back to the PDF. The interface and detailed guides are in Chinese.

Search arXiv by title, author, category or ID. Review abstracts, follow topics and add versioned PDFs to your library. Citation previews check the local library first. Chinese queries and abstract translation use your configured reading model.

## Get YuReader

Download the signed `YuReader.dmg` and checksum from [GitHub Releases](https://github.com/creaman/YuReader/releases/latest). Quit YuReader, open the image and drag the app to Applications. Check the installed version and build in About YuReader.

Finish pending tasks and back up your library before upgrading. Version 1.1 can restore 1.0 backups. New backups include followed topics and require a reader that supports the new format.

![Original and Chinese PDFs in YuReader, using a purpose-written example](Docs/images/reading.png)

## First session

1. Drop a PDF into the library. Press ⌘K to switch papers and ⌘F to find text. Select text to highlight or leave a comment. Reading and annotation work offline.
2. For AI features, open Settings with ⌘, and choose OpenAI, Alibaba Cloud Bailian, DeepSeek or a custom OpenAI-compatible service under 模型服务. Verify the endpoint and enter your API key. Choose, test and save models under 模型分配. Your provider may charge for usage.
3. Choose 速读 for a short overview or 精读 for a detailed explanation. Ask SideChat about a selection and follow its citations. Choose 仅当前论文 to restrict retrieval to this paper.
4. Choose 翻译 for a translated PDF. Install the optional components when prompted. Scans may need 高级文档解析 for OCR.

Online services may receive text, images, questions and context. Check automatic indexing and provider terms before importing sensitive documents. Verify equations, quantities and claims against the original.

## Build from source

Building YuReader requires macOS 14 or later on Apple Silicon and Xcode Command Line Tools. If you already have a checkout, run the last two commands from its root.

```sh
git clone https://github.com/creaman/YuReader.git
cd YuReader
./build.sh --app
open build/1.1.0/YuReader.app
```

Local builds use an ad hoc signature. The first build fetches a checksum-verified private runtime archive. No system Python or Docker installation is required to build or use the app. Back up your library before testing. Backups exclude API keys.

## Project

[Report a bug](https://github.com/creaman/YuReader/issues) · [Changes](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Acceptance criteria](Docs/TESTING.md)

YuReader's own code, icon, documentation, website and original screenshots are copyright Hangzhou Xueyou Technology Co., Ltd., authored by Creaman Xu, and released under [AGPL-3.0-only](LICENSE). Third-party packages, fonts and weights have their own terms. See the [distribution checklist](Docs/DISTRIBUTION.md).

Privacy requests · [privacy@xueqiusoft.com](mailto:privacy@xueqiusoft.com)
