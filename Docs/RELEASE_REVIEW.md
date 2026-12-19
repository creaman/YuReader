# YuReader 1.0.0 第三方发行审查

## 发行范围

本轮核查以当前锁文件和实测缓存为准。源码已公开。首发不代发按需组件、字体和模型，不提供模型代理。以下事项按交付物分别处理。

| 交付物 | 上线前应完成 |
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

- Build 98 的 Resources 中含 Runtime.tgz、适配器和锁清单。未见 OpenCV、PyAV、模型权重或翻译字体随包交付。用户端安装使用清华镜像或 Python 官方文件服务，资源另行获取。正式签名后须复核实际清单。
- 补充声明由 14 份校验过摘要的构建依赖归档提取，涵盖 OpenSSL、libffi、Tcl/Tk、Itcl、Thread 等。见 [RuntimeLicenses.txt](../Resources/RuntimeLicenses.txt)。Build 99 由 Tools/notices.sh 将补充声明写入 ThirdParty.txt。构建依赖集合可能含备选库，最终链接及额外通知义务仍须复核。
- [FFmpeg 许可说明](https://ffmpeg.org/doxygen/trunk/md_LICENSE.html)所列组合风险优先针对相关二进制的再分发。不得把内部资料包当作已获许可的离线安装包。用户直取时应另查适配器是否构成组合、是否实际代发及相关功能是否有使用限制。
- 字体随应用分发、用户下载、输出 PDF 嵌入和字体单独再分发分别核查。[OFL FAQ](https://openfontlicense.org/ofl-faq/)及 [NAVER 说明](https://help.naver.com/service/30048/contents/25663?lang=ko&osType=COMMONOS)供比对。若只有个别资源缺少用途授权，先隔离受影响的资源，不要求整套依赖重构。

发行决定和责任分工统一见[签核表](DISTRIBUTION.md)。


## Build 99 资源分类

资源索引的 license_review 记录来源证据和首发范围。按需直取不代表发行方取得镜像授权。146 份 CMap 转换文件、分词表和 16 份解析资源不纳入应用归档。上游模型卡、转换权重和第三方词表按具体文件保留核查边界。33 份字体有 OFL 相关信息。NAVER 允许个人和企业使用 MaruBuri，禁止单独有偿出售字体，仍需按实际字体版本核对 PDF 嵌入、子集化与声明。重新分发前须重做相应审查。
