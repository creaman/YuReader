# YuReader · 柚读

**1.2.2 · Build 121**　 Apple Silicon · macOS 14+ · AGPL-3.0-only

YuReader is an open-source PDF reader for Apple silicon Macs. Find papers on arXiv, read the original alongside a Chinese translation, and follow citations back to the PDF. Search your annotations across papers and export notes and references for writing. The interface and user guide are in Chinese.

[Website](https://yureader.xueqiusoft.com/) · [中文](README.md) · [User guide](Docs/GUIDE.md) · [Build](Docs/BUILD.md) · [Privacy](Docs/PRIVACY.md) · [Third-party notices](Docs/THIRD_PARTY.md)

The download link points to the latest stable release. Check the version on GitHub before installing.

## Get YuReader

Download the signed `YuReader.dmg` and checksum from [GitHub Releases](https://github.com/creaman/YuReader/releases/latest). Quit YuReader, open the image and drag the app to Applications. Check the installed version and build in About YuReader.

Finish pending tasks and back up your library before upgrading. Open your existing 1.1 library or restore a 1.1 backup. Keep the pre-upgrade backup and avoid writing to the upgraded library with older versions.

Starting with 1.2, choose **Check for Updates** in the app menu. You can pause and resume downloads. Starting with 1.2.2, finish background tasks and confirm Install Update. YuReader opens the disk image and quits. Drag the app to Applications and launch it there to eject the image and remove the cached download.

## From search to source

These screenshots show the macOS app with a fictional paper, sample search results and simulated data.

### Search arXiv

Search by title, author, category or arXiv ID. YuReader can translate a Chinese query into English and show a Chinese translation below the original abstract. Choose a group to save the PDF, or browse AI papers from Hugging Face Daily Papers.

![Search arXiv](Docs/images/discovery.png)

### Follow a research topic

Save a search or follow an arXiv category. Refresh the feed to see recent submissions, then filter by unread status. A paper that matches several topics appears once in the combined feed.

![Follow a research topic](Docs/images/following.png)

### Plan your reading

Bookmark a result to download it and add it to Read Later. In the library, combine filters to find unread papers from a particular year or papers with a translation. Opening a paper keeps it on the list. Removing it from Read Later leaves the PDF and its annotations in your library.

### Read the original and the translation together

Install the translation component when prompted. Advanced document parsing is available for scanned papers. Scroll both PDFs together, or unlink them to keep a figure in view while reading the discussion. Highlights and comments stay on your Mac without changing the original file.

![Read the original and the translation together](Docs/images/reading.png)

### Move from an overview to the experiment

Start with the research question and main findings. Switch to a detailed explanation to examine the method, baselines and limitations. Follow a citation to check the surrounding text in the PDF.

![Move from an overview to the experiment](Docs/images/explainer.png)

### Check a claim with SideChat

Select a passage and ask about the result. In this example, 78 hits versus 71 across 100 queries means a difference of seven percentage points. Follow the citation to verify the numbers. Choose 仅当前论文 to restrict retrieval to the open paper.

Follow an internal citation to its bibliography entry. For supported external references, YuReader checks the local library first and offers an arXiv search.

![Check a claim with SideChat](Docs/images/sidechat.png)

## From annotations to a draft

In **My Annotations** (我的批注), search paper titles, selected passages and comments together. Filter by language, highlight color or notes, then select a match to reopen the passage.

| What you need | Where to export | Format |
| --- | --- | --- |
| Selected excerpts with notes and page numbers | Filter My Annotations, then export the results | Markdown |
| An overview or detailed reading | Export from the reading toolbar | Interactive HTML or Markdown |
| References for a bibliography | Export one paper or the filtered library list | BibTeX |

Review private comments and check author names, year and venue before sharing.

## Local reading and model services

Drag a PDF into your library and press ⌘K to switch papers or ⌘F to find text. Local reading, annotations and English arXiv searches require no model key. Search and topic refresh need a network connection.

Open Settings (⌘,) to configure OpenAI, Alibaba Cloud Model Studio, DeepSeek or a compatible endpoint. Assign a reading model for Chinese queries and abstract translation. Online features may send text, images or questions to your provider and incur charges. Review automatic indexing before importing sensitive documents. Check numbers and formulas against the original.

## Build from source

Building YuReader requires macOS 14 or later on Apple Silicon and Xcode Command Line Tools. If you already have a checkout, run the last two commands from its root.

```sh
git clone https://github.com/creaman/YuReader.git
cd YuReader
./build.sh --app
open build/1.2.2/YuReader.app
```

Local builds use an ad hoc signature. The first build fetches a checksum-verified private runtime archive. No system Python or Docker installation is required to build or use the app. Back up your library before testing. Backups exclude API keys.

## Project

[Report a bug](https://github.com/creaman/YuReader/issues) · [Changes](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Acceptance criteria](Docs/TESTING.md)

YuReader's own code, icon, documentation, website and original screenshots are copyright Hangzhou Xueyou Technology Co., Ltd., authored by Creaman Xu, and released under [AGPL-3.0-only](LICENSE). Third-party packages, fonts and weights have their own terms. See the [distribution checklist](Docs/DISTRIBUTION.md).

Privacy requests · [privacy@xueqiusoft.com](mailto:privacy@xueqiusoft.com)
