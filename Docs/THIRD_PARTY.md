# 第三方软件与致谢

YuReader 自有代码、图标、文档、网站及自制截图归 **Hangzhou Xueyou Technology Co., Ltd.** 所有，作者为 **Creaman Xu**，使用 [AGPL-3.0-only](../LICENSE) 发布。第三方保留各自权利。应用内打开「帮助 → 开源许可与致谢」查看许可原文与已安装组件目录。

| 用途 | 主要组件 | 交付方式 |
| --- | --- | --- |
| 运行时 | CPython 3.12.16、pip 与原生库 | 应用内置压缩归档 |
| PDF 全文翻译 | PDFMathTranslate-next 2.10.2、BabelDOC 0.7.1、PyMuPDF 1.28.2 | 按需下载，翻译字体和版面模型另取 |
| 高级文档解析 | MinerU 3.0.9、PyTorch、PP-DocLayoutV2 | 按需下载，OCR 和版面识别权重另取 |

[组件声明](../Resources/ComponentLicenses.txt)收录主要许可与部分补充声明。[依赖清单](../Resources/Dependencies.tsv)记录锁文件摘要、版本和上游链接。文件采用机器校验格式，每组首行是组件锁定摘要，后续列依次为包名、版本、许可证和上游链接。peewee 与 tiktoken 的许可原文取自对应 wheel。官方 OpenCV 和 PyAV 还包含 FFmpeg 等原生库，需分别核查。发布前按[发行检查](DISTRIBUTION.md)逐项确认。

内置运行时的[补充声明](../Resources/RuntimeLicenses.txt)已随 Build 99 加入应用许可页，来源和复核步骤见[构建指南](BUILD.md)。

## 1.2.0 与 1.2.1 对应源码核查

组件锁和运行时与 1.1.0 相同，沿用该版本的来源索引。

[组件索引](ComponentSources.tsv)覆盖 189 组锁定版本。按需安装、代为托管和应用内置须分别判断。上游项目保留自己的许可。以下为工程证据，未签核前请勿公开分发核查包。

- 183 组有 PyPI 同版本 sdist。另有 6 组附上游快照或候选源码。发行包名称相同不能证明原生二进制与构建配置一致。
- [补充来源](SourceArchives.tsv)列出源码、构建脚本及补丁的下载地址与 SHA-256。archive 相对于核查包的 supplement 目录。组件索引的 local_evidence 和 notice_evidence 相对于核查包根目录。notice_entries 为 0 的 9 组合并参考上游或源文件声明，不能解释为免署名。原始声明与补查材料分开保存。内置 pip 的依赖与按需安装组件分开核验，详见[冻结审查](RELEASE_REVIEW.md#build-99-冻结审查)。
- [PyTorch 模块树](TorchModules.tsv)中 torch 指构建提交 d0f2af8b66b20da4baa50644c0cd3f887a2eae2e。按 parent 与 path 复原层级，archive 加 .tgz 对应补充来源。36 个直接引用、25 个递归引用，去重后 54 个提交，均已取得快照。上游按构建平台另拉取的文件仍须在重建时核实。
- [原生文件](NativeFiles.tsv)逐项记录锁定 wheel 中的 .so、.dylib、.a 和 .metallib。清单覆盖 655 个文件，未穷举静态链接代码或无扩展名的可执行文件。
- [资源来源](ResourceHashes.tsv)为实测文件匹配了固定版本 URL 或内容摘要。[字体内嵌声明](FontTerms.tsv)按文件读取版权、许可及 fsType。两表不授予镜像或再许可权限。
- 详见[核查结论及待决事项](RELEASE_REVIEW.md)与[发行签核表](DISTRIBUTION.md)。

### 声明来源与覆盖范围

[组件声明](../Resources/ComponentLicenses.txt)补录 et_xmlfile 和 openpyxl 同版本源码包的许可、ffmpy 上游 MIT 声明、cobble 的 README 授权说明及五项 Apache-2.0 依赖的共用正文。notice_entries 仅统计原始 wheel，补录不改变该计数。cobble 的原始版权行待核实。通用正文不能取代各发行版另附的 NOTICE。

gradio-pdf 和 mineru-vl-utils 的源码入口已固定到提交。前者 2 个、后者 33 个 Python 文件与 wheel 一致。未验证前端产物可重建。gradio-pdf 的 MIT 正文及 Apache-2.0 元数据均保留。上游分支链接仅供检索，核查应按索引中的版本与摘要进行。
