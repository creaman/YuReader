# 柚读 YuReader

**1.1.0 · Build 111**　 Apple Silicon · macOS 14+ · AGPL-3.0-only

[官网](https://yureader.xueqiusoft.com/) · [English](README.en.md) · [使用指南](Docs/GUIDE.md) · [构建](Docs/BUILD.md) · [隐私](Docs/PRIVACY.md) · [第三方许可](Docs/THIRD_PARTY.md)

柚读是一款开源的 macOS 论文阅读器。你可以在同一个窗口检索 arXiv、关注研究方向、对照中英文 PDF 阅读，并从解读和问答中的引用回到原文。

## 获取柚读

从 [GitHub Releases](https://github.com/creaman/YuReader/releases/latest) 下载 `YuReader.dmg` 和校验文件。退出柚读，打开镜像，将柚读拖入「应用程序」。在「关于柚读」确认构建号。

升级前请完成后台任务并备份论文库。1.1 可恢复 1.0 的备份。新版备份含关注数据，仅用于 1.1 及支持该格式的后续版本。

## 从检索到核对原文

以下为 macOS 应用实图。论文、检索记录、实验数据和问答均为演示数据。

### 论文搜索 · 先看摘要，再下载

按标题、作者、分类或 arXiv ID 搜索，也可以浏览 Hugging Face Daily Papers 收录的 AI 论文。输入「混合检索」时，解读模型会生成英文检索词。对照中英文摘要后，选择分组，将 PDF 加入论文库。

![论文搜索 · 先看摘要，再下载](Docs/images/discovery.png)

### 领域关注 · 跟进一个研究方向

把检索条件保存为关注主题。下次打开「我的关注」，刷新列表，即可按提交时间查看新论文。同一篇论文只列一次。读过摘要后，其他主题下的已读状态也会同步。

![领域关注 · 跟进一个研究方向](Docs/images/following.png)

### 双语阅读 · 对照原文读译文

首次翻译时按提示安装组件，扫描件可选用高级文档解析。翻译完成后，原文与中文 PDF 并排显示。滚动任意一侧，另一侧同步跟随。核对图表或公式时，可以暂时解除联动。选中文字即可高亮或添加备注。批注保存在本机，不改动原始 PDF。

![双语阅读 · 对照原文读译文](Docs/images/reading.png)

### 速读与精读 · 从研究问题读到实验设计

速读概括研究问题、方法和主要结论。精读按知识点展开，说明实验如何设计、比较了哪些方法，以及结论适用的条件。在两种解读间切换，点击引用，回到 PDF 查看上下文。

![速读与精读 · 从研究问题读到实验设计](Docs/images/explainer.png)

### SideChat · 核对每个数字的出处

“多命中了多少？”选中实验结果提问，再点击回答中的引用，回到原文核对样本数、比较基准和统计口径。选择「仅当前论文」可限定检索范围。

阅读 PDF 时，点击文内引用可定位到参考文献条目。打开可识别的文献链接时，柚读优先匹配本地论文库，再提供 arXiv 检索入口。

![SideChat · 核对每个数字的出处](Docs/images/sidechat.png)

## 本地阅读与模型服务

拖入 PDF 即可离线阅读和批注。按 ⌘K 切换论文，按 ⌘F 查找文字。英文检索和刷新关注需要联网，无需模型密钥。

需要 AI 时，按 ⌘, 打开设置。在「模型服务」添加 OpenAI、阿里云百炼、DeepSeek 或自定义兼容服务，核对地址并填写自己的密钥，在「模型分配」选择、测试并保存所需模型。服务商可能按用量收费。

开启在线功能可能将论文内容、图片、问题或上下文发送到选定服务。敏感文档请先核对服务条款和自动建库设置。译文与回答可能遗漏条件，公式、数值和引用请回看原文。

## 从源码构建

要求 macOS 14 或更高版本、Apple Silicon 和 Xcode 命令行工具。已有源码时，在项目根目录从第三行开始执行。

```sh
git clone https://github.com/creaman/YuReader.git
cd YuReader
./build.sh --app
open build/1.1.0/YuReader.app
```

本地构建使用临时签名。首次构建会下载并校验私有运行时归档。无需安装系统 Python 或 Docker。操作真实论文库前请先从设置备份，备份不含 API 密钥。

## 项目

[问题反馈](https://github.com/creaman/YuReader/issues) · [变更记录](CHANGELOG.md) · [提交问题或贡献](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [验收](Docs/TESTING.md)

自有代码、图标、文档、网站和自制截图归 Hangzhou Xueyou Technology Co., Ltd. 所有，作者为 Creaman Xu，使用 [AGPL-3.0-only](LICENSE) 发布。第三方依赖、字体及模型分别适用其自身条款。[发行检查](Docs/DISTRIBUTION.md)列出了正式分发前的检查项。

隐私请求 · [privacy@xueqiusoft.com](mailto:privacy@xueqiusoft.com)
