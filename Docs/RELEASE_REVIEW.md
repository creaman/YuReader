# YuReader 1.2.2 第三方发行审查

## 1.2.2 · Build 121

安装流程使用系统 hdiutil 和访达。未新增第三方组件，沿用 1.2.1 的来源清单。正式制品仍需单独完成签名、公证和安装验证。

## 1.2.1 · Build 120

与 1.2.0 相比，弹窗调整继续使用 AppKit 和 SwiftUI。组件、运行时及许可清单未变，沿用原有来源核查。

## 1.2.0 · Build 119

与 1.1.0 对照，组件清单、运行时准备脚本及许可输入未变。新增的导出、批注检索和更新下载使用系统框架。复用相同输入的来源核查，发行时仍需核对最终归档中的许可、版本与对应源码。

## 1.1.0 · Build 111

本次核对范围为公开源码、静态官网及 macOS 安装包。组件锁、运行时来源、依赖索引和许可输入与 v1.0.0 一致。安装包包含自有应用、适配器、清单与内置运行时。按需组件由用户设备向上游获取。下列旧版核验仅适用于相同输入，签名后须另查归档内容和声明。

- [arXiv API](https://info.arxiv.org/help/api/tou.html) 用于检索和关注。应用内的检索请求串行发送，起始间隔至少 3.1 秒，遇到限流或服务不可用时延后请求。PDF 由用户主动从 arXiv 下载。发行方不提供论文镜像，项目不代表 arXiv。
- [Hugging Face Daily Papers](https://huggingface.co/papers) 提供热门论文数据。客户端在本机缓存榜单并显示来源，遵循[服务条款](https://huggingface.co/terms-of-service)。安装包不预置榜单、用户论文或模型密钥。论文和第三方内容的权利归各自权利人。
- [隐私说明](PRIVACY.md) 覆盖搜索首页联网、中文检索、摘要翻译、关注与备份、引用预览、下载及更新检查。官网的 Adam 示例链接至[原论文](https://arxiv.org/abs/1412.6980)。商标及第三方标识不适用自有代码许可。
- 发行页应提供 v1.1.0 对应源码、[构建说明](BUILD.md)、[第三方声明](THIRD_PARTY.md)及[来源索引](SourceArchives.tsv)。下文的依赖风险不因本次核查而取消。发行范围不包含第三方镜像、离线组件包、模型权重或单独的字体包。

## Build 101 增量审查

与 Build 100（提交 `1bd1f18`）相比，组件锁、内置运行时来源、许可正文及依赖清单未变。新增的供应商预设通过系统网络接口请求，未捆绑供应商 SDK。发行范围仍为应用及内置运行时。按需组件、模型、字体和用户论文均不随 DMG 分发。最终制品须核对随包声明、签名和下载摘要。

## Build 99 冻结审查

**结论：当前交付范围允许冻结源码。** 本次核查对象是公开源码、静态官网和临时签名的 macOS arm64 应用。首发只在用户设备按需取得翻译、解析组件和模型。审查不覆盖自建镜像、离线组件包、随应用分发字体或面向用户托管模型服务。

| 范围 | 复核证据 | 结论 |
| --- | --- | --- |
| 源码与网站 | [版权声明](COPYRIGHT.md)、AGPL-3.0-only 正文、自制示例和公开构建脚本齐备。仓库不含论文、权重或 wheel。 | 可冻结。发布应用时按 [AGPL 第 6(d) 条](https://spdx.org/licenses/AGPL-3.0-only.html)在同一下载位置提供无额外费用的对应源码，明确版本和构建材料。 |
| 内置运行时 | 原始归档摘要与 Tools/runtime.sh 一致。逐一检查 72 个 Mach-O 文件的动态依赖。系统路径以外的库名均在归档内找到，另见两份 Itcl 存根静态库。14 份来源归档重生成的声明与仓库逐字节相同。 | 未发现缺失的随附声明。动态依赖清单无法证明所有静态链接及构建补丁的来源，签名重封装后须复查最终制品。 |
| CPython 与 pip | 应用许可文件含 CPython 正文。ensurepip 内置 wheel 的 42 个许可、版权及作者文件逐一与安装目录比对，正文均出现在 ThirdParty.txt。pip 内置 certifi 2026.10.23 的证书数据与 pip 26.3.1 源码归档一致。 | 保留目录内原文和应用许可页。[源码索引](SourceArchives.tsv)的 files/python.tar.xz、files/pip.tgz 和 files/runtime.tgz 分别对应解释器、pip 和构建工程。按需包 certifi 2026.11.20 另计。 |
| 上游直取 | 重新计算两组锁定清单、240 份 wheel、189 组源码或候选材料、105 份补充归档和 198 份缓存资源的 SHA-256，均与索引一致。统计存在交集。 | 当前源码不代发这些制品。摘要仅验证固定文件，无法证明候选源码可重建所有产物。下文列出的许可冲突不按已解决处理。 |
| 中文 PDF | 逐页检查同一引擎版本的 Adam、Hubble 和 MemRSI 既有译文，共 49 页。检出 Noto 和 LXGW 字体，未检出 MaruBuri。 | [OFL FAQ 1.11–1.13](https://openfontlicense.org/ofl-faq/)区分文档嵌入与单独再分发。结论限于所查字体和当前中文输出，不给用户原始 PDF 的字体重新授权。 |

**放行边界**　正式包需核对目标标签、内置文件清单、签名造成的变化及对应源码可获取性。实际分发或集成方式变化时，重审受影响的组合、模型和字体。不得将下方的候选材料整体作为已获授权的组件包对外提供。

## 发行范围

本轮核查以当前锁文件和实测缓存为准。源码已公开。首发不代发按需组件、字体和模型，不提供模型代理。以下事项按交付物分别处理。

| 交付物 | 各交付范围的核查要求 |
| --- | --- |
| 自有源码、图标、文档和官网 | 核实贡献、品牌、示例图片及文档授权，保留第三方声明，确认公开联系信息。检查仓库实际包含的代码及构建脚本与第三方的组合方式。公开源码时不包含核查归档、用户论文、组件二进制、模型与字体。 |
| 应用及内置运行时 | 核对运行时原生依赖、补丁及声明随包交付，完成对应源码获取测试。验证应用实际下载路径、隐私告知、签名、公证、安装和卸载。 |
| 按需安装 | 当前组件在用户设备下载。须确认实际下载来源和分发主体，并复核下述 PyAV、OpenCV、Gradio 与模型问题。没有把所有按需依赖直接计为安装包内置文件。 |
| 第三方源码包、wheel、权重或字体镜像 | 暂不提供。按实际制品确认来源、适用条款、配套源码、署名、修改记录和授权范围。核查资料中含不同许可的第三方代码，不应整体改标为 AGPL。 |

## 工程核查

### MinerU 与模型

- [MinerU 3.0.9](https://pypi.org/project/mineru/3.0.9/) 的 185 个 Python 文件与[上游提交](https://github.com/opendatalab/MinerU/tree/e16b8582b454e228727f5deb652330dfcf0a09e8)逐字节匹配。wheel 内含 AGPL v3 正文。配套 mineru-vl-utils 0.2.8 的源码快照见补充来源。
- [PDF-Extract-Kit 模型卡](https://huggingface.co/opendatalab/PDF-Extract-Kit-1.0/blob/ed6b654c018d742e65a17671e379c5e6ecc87ec9/README.md)标注 AGPL-3.0。16 个资源逐项匹配，覆盖布局、公式、OCR、方向与表格。UniMERNet 子目录的说明另标 Apache-2.0。需核对转换链、上游许可及权重修改与再分发的具体范围。不可用仓库顶层声明代替全部权重条款。
- [翻译版面 ONNX](https://huggingface.co/wybxc/DocLayout-YOLO-DocStructBench-onnx)与其标注的[基础模型](https://huggingface.co/juliozhao/DocLayout-YOLO-DocStructBench)均标 Apache-2.0。另核对了 146 份 CMap、34 个字体和 o200k_base 词表。198 条资源记录全部匹配 SHA-256。镜像源后续可能变化，发布时需按实际下载重新比对。
- 33 个字体带 OFL 相关信息。MaruBuri-Regular 的 fsType 为 8，字体未内嵌许可网址，另收集[纳韦尔字体说明](https://help.naver.com/service/30048/contents/25663?lang=ko&osType=COMMONOS)。须复核 PDF 嵌入、子集、保留名称及随附署名。Adobe CMap 转换数据与词表也需分别核实，暂不镜像。

### Gradio 与其他 Python 依赖

| 项目 | 结果与缺口 |
| --- | --- |
| Gradio 5.35.0 / client 1.10.4 | 取得发行源码及共同标签提交 655a112，补充客户端 Apache 2.0 文本。 |
| gradio-pdf 0.0.22 | [对应提交](https://github.com/freddyaboulton/gradio-pdf/tree/d436a707212aca492d923e3ca86ffb62f84e5a9a)的两个 Python 文件一致。pyproject.toml 声明 Apache-2.0，仓库和 wheel 的 LICENSE 为 MIT。两项证据均保留，需上游澄清。 |
| 缺少单独声明的 9 组 | 逐项核对 cobble、et-xmlfile、openpyxl、ffmpy、Gradio 客户端、两项腾讯云 SDK、Magika 和 Qwen 工具的源文件头与上游声明。 |

### 原生构建及运行时

- 内置运行时已有 CPython 3.12.16、pip 26.3.1、[独立构建脚本](https://github.com/astral-sh/python-build-standalone/tree/20261211)、14 个构建依赖源码及归档内的声明。另取得 MuPDF 1.28.2 官方源码。尚未对安装归档做逐库重建，须核对最终随包声明、静态依赖和实际补丁。
- **PyAV 19.1.0** 的 libavcodec.63 实际链接 x264.165 和 x265.217。二进制标注 LGPL v3+，配置启用两个编码器。[上游补丁](https://github.com/PyAV-Org/pyav-ffmpeg/blob/9.1-2/patches/ffmpeg.patch)将两者移出 GPL 检查列表。已按构建脚本 SHA-256 获取 FFmpeg 9.1 等 20 份源码。[FFmpeg 许可说明](https://ffmpeg.org/doxygen/trunk/md_LICENSE.html)将两个库列为 GPL。须核实组合授权或改用可验证的构建，不能单凭二进制标注放行。
- **两个 OpenCV 5.0.0.93 wheel** 各自带有另一套 FFmpeg 7.1.1，标注 GPL v3+，动态链接 x264.164 和 x265.215。已取得[Homebrew 配方](https://github.com/Homebrew/homebrew-core/blob/a671b0c7ae230e99a07f541b471a974e3dbfd403/Formula/f/ffmpeg.rb)、两个补丁、FFmpeg、x264 及 x265 来源。编解码器版本与 PyAV 不同。其余传递依赖、组合条款与发行地区的编解码专利问题仍需评估。
- PyTorch 子模块的提交快照已齐。ONNX Runtime、TorchVision、NumPy 等的本地库、Metal 产物及各自构建时的间接下载仍需按实际交付范围复核。未宣称可位对位重建全部 wheel。

## 首发处理

- Build 99 的 Resources 中含 Runtime.tgz、适配器和锁清单。未见 OpenCV、PyAV、模型权重或翻译字体随包交付。用户端安装使用清华镜像或 Python 官方文件服务，资源另行获取。正式签名后须复核实际清单。
- 补充声明由 14 份校验过摘要的构建依赖归档提取，涵盖 OpenSSL、libffi、Tcl/Tk、Itcl、Thread 等。见 [RuntimeLicenses.txt](../Resources/RuntimeLicenses.txt)。Build 99 由 Tools/notices.sh 将补充声明写入 ThirdParty.txt。构建依赖集合可能含备选库，最终链接及额外通知义务仍须复核。
- [FFmpeg 许可说明](https://ffmpeg.org/doxygen/trunk/md_LICENSE.html)所列组合风险优先针对相关二进制的再分发。不得把内部资料包当作已获许可的离线安装包。用户直取时应另查适配器是否构成组合、是否实际代发及相关功能是否有使用限制。
- 字体随应用分发、用户下载、输出 PDF 嵌入和字体单独再分发分别核查。[OFL FAQ](https://openfontlicense.org/ofl-faq/)及 [NAVER 说明](https://help.naver.com/service/30048/contents/25663?lang=ko&osType=COMMONOS)供比对。若只有个别资源缺少用途授权，先隔离受影响的资源，不要求整套依赖重构。

发行决定和责任分工统一见[签核表](DISTRIBUTION.md)。


## Build 99 资源分类

资源索引的 license_review 记录来源证据和首发范围。按需直取不代表发行方取得镜像授权。146 份 CMap 转换文件、分词表和 16 份解析资源不纳入应用归档。上游模型卡、转换权重和第三方词表按具体文件保留核查边界。33 份字体有 OFL 相关信息。NAVER 允许个人和企业使用 MaruBuri，禁止单独有偿出售字体，锁定版本的 BabelDOC 仅在 KR_FONT_FAMILY 中配置该字体。YuReader 目标语言为 zh，扫描件重排显式选用 Noto Sans、Source Han Sans CN 和 GoNotoKurrent。缓存中有字体不代表 PDF 嵌入。变更目标语言、字体选择、子集化或分发方式时重新核查。
