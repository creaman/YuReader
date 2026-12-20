# 柚读 YuReader 构建指南

在 YuReader 项目根目录运行下列命令。目标平台为 Apple Silicon 和 macOS 14 或更高版本。安装包含 macOS 14 或更高版本 SDK 的 Xcode Command Line Tools。编译和打包只用 macOS 原生工具，无需 Docker、本机 Python、模型密钥或模型权重。

## 编译与打包

```sh
./build.sh
```

首次构建由 `Tools/runtime.sh` 调用系统 curl 下载 Astral 发布的 CPython 3.12.16 macOS ARM64 压缩包（20261211，install_only_stripped）。优先使用 releases.astral.sh，失败后尝试 GitHub Releases。系统 shasum 校验固定的 SHA-256，验证通过后才替换 `build/engines/Runtime.tgz`。每次构建均会校验缓存，缓存有效时可离线构建开发版。

开发构建直接复制原始压缩包。发布构建由 `Tools/sign-runtime.sh` 在暂存区解压副本，先签署并验证解释器，再批量签署并验证其余 Mach-O 文件，再压缩回应用资源目录。原始缓存保持不变。两种构建都不会在本机安装或执行 Python。用户安装翻译或解析组件时才将归档解压到应用私有目录。更新运行时需核对上游发布的 SHA-256、归档内 python 目录及依赖版本。

脚本使用 Swift 编译应用，生成图标并打包资源和组件清单。版本读取自 Info.plist。

| 命令 | 产物 | 签名与公证 |
| --- | --- | --- |
| `./build.sh` 或 `./build.sh --app` | `build/<版本号>/YuReader.app` | 临时签名，仅供开发，不访问公证服务 |
| `./build.sh --dmg` 或 `./build.sh --release` | `build/<版本号>/YuReader.dmg` | Developer ID 签名，提交 Apple 公证并装订票据 |

两种模式各自重新编译，只替换对应产物。开发构建不会更新已有 DMG，发布时请确认本次命令成功并输出 Published。

### 正式发布

发布前完成[开源发行检查](DISTRIBUTION.md)。带 YuReaderChannel 的测试构建会在签名和公证前退出。冻结正式源码时移除该字段并递增构建号。仅在获准发布安装包后创建正式标签并启动签名。提交审查通过的源码，给同一提交打上与版本号一致的 vX.Y.Z 标签。同版本重新发行时保留原标签，使用 `vX.Y.Z-build.N`，N 必须与 CFBundleVersion 一致。创建正式 Release 时设为最新版本，上传 `YuReader.dmg` 和 `YuReader.dmg.sha256`。在干净检出中运行 bash Tools/release-check.sh，核对清单后再执行正式构建。

仅内置 python3.12 通过 Tools/Python.entitlements 允许载入不同签名的第三方原生扩展，供翻译和 MinerU 使用。此例外允许解释器加载未签名库，因此仅使用可信组件来源。主应用和其他二进制文件保留库验证。

发布机的钥匙串需包含所选团队的一个有效 Developer ID Application 签名身份（含私钥），并已通过 `xcrun notarytool store-credentials "YuReader-Notary"` 配置凭证。不要将凭证写入项目文件。发布需要联网。

首次签名如出现钥匙串提示，请确认请求方是系统工具 `/usr/bin/codesign`，访问的是本团队 Developer ID Application 对应的私钥。在可信的发布机上，可输入登录钥匙串密码并选择「始终允许」。这会让当前用户下其他调用 codesign 的程序也能使用该私钥。选择「允许」只授权本次访问，后续可能再次提示。更换私钥、锁定钥匙串或访问公证凭证时也可能需要重新授权。脚本不会读取密码或更改钥匙串访问权限。

```sh
export YUREADER_TEAM_ID=你的开发者团队ID
./build.sh --dmg
```

Tools/package-dmg.sh 将已签名的应用和指向 /Applications 的快捷方式放入临时可写镜像。Tools/Installer.swift 绘制双分辨率背景，Tools/BackgroundAlias.c 和 Tools/WindowLayout.swift 生成背景引用与访达布局，无需控制访达。脚本卸载临时卷并转换为压缩只读 DMG，整个过程不会向 /Applications 安装文件。

发布机需提供 syspolicy_check。脚本启用 Hardened Runtime，签署应用并添加时间戳，将应用压缩为临时 ZIP 提交 Apple。公证通过后给应用装订票据，并核验签名、Gatekeeper 与分发策略。然后制作 DMG，签名并单独公证、装订，验证镜像完整性。脚本只读挂载最终镜像，再次检查其中的应用、票据与安装布局。全部通过后输出 YuReader.dmg 和 YuReader.dmg.sha256。发布前仍需在全新账户中验证安装和首启。

首次提交开始后，失败时终端显示保留的暂存目录。分别查看 app-submit.json 和 dmg-submit.json 获取提交 ID，公证被拒时查看对应的 app-notary-log.json 或 dmg-notary-log.json。不要分发暂存目录。可运行 bash Tests/release.sh 离线演练两次公证的拒绝和成功路径。模拟演练不会签名、联网或生成真实镜像。

每次分发前递增 Info.plist 中的 CFBundleVersion。测试渠道写入 YuReaderChannel，例如 Beta 1。正式版删除该字段。开发编译使用临时签名，不对外分发。测试渠道与正式渠道不得共用构建号。

```sh
ID="替换为提交 ID"
xcrun notarytool info "$ID" --keychain-profile YuReader-Notary
xcrun notarytool log "$ID" --keychain-profile YuReader-Notary
```

### 构建选项

```sh
# 单独指定输出目录
OUTPUT_DIR=build/preview ./build.sh
# 强制重新获取私有运行时
REBUILD_RUNTIME=1 ./build.sh
```

完全重建前请退出应用，将 build 目录移到废纸篓，再执行编译。清理此目录不影响用户的论文库和组件。

## 目录布局

| 位置 | 职责 |
| --- | --- |
| Tools | 图标生成、运行时下载与校验、发布签名及安装镜像制作 |
| Sources/App | 应用入口、工具栏、SideChat、PDF 搜索、目录和设置界面 |
| Sources/Library | 论文库、偏好设置、存储、阅读窗口和导航 |
| Sources/Reading | 文字提取、图表、检索、解读生成、审校、HTML 排版和出处 |
| Sources/Knowledge | SQLite 索引、全文与向量检索、实验数据 |
| Sources/Chat | 问答检索、跨论文比较、引用定位与回答校验 |
| Sources/Services | 模型客户端、组件管理、任务队列、本地引擎和翻译 |
| Resources | 解读页面、翻译及解析入口、本地化名称 |
| Components | 组件安装器、依赖清单及更新工具 |
| Tests | Docker 测试环境、回归测试和组件清单校验 |
| build | 构建缓存和发行文件，可重新生成 |

修改图标时编辑 `Tools/GenerateIcon.swift`。每次构建按目标尺寸绘制 10 张 PNG，临时存入 `Reader.iconset`，再由 iconutil 合成 `YuReader.app/Contents/Resources/Reader.icns`。构建结束后自动清理临时目录，源码中只保留绘制脚本。

## 回归测试

测试需要 Docker Desktop。先执行默认构建，再启动 Docker 并运行以下命令。测试在无网络容器内运行，首次拉取镜像需联网。

```sh
docker build --target checks -t yureader-checks:local - < Tests/Dockerfile
./Tests/run.sh
```

覆盖论文导入与选中状态、阅读恢复、SideChat 几何布局、知识库检索与问答、解读与证据定位、任务队列、数据目录隔离、设置重置、Chromium 页面交互与导出、组件安装逻辑及打包资源。模拟模型和 PDFKit 边界，不访问个人论文库。涉及内置资源的检查会比对源码和当前版本测试包，更改资源后请先重新执行 `./build.sh --app`。原生窗口、首次安装、模型下载和卸载需在 Mac 验证。

### 可选的全文翻译测试

Dockerfile 的 checks 阶段用于组件和归档校验，translation-test 阶段仅用于翻译回归。单独构建翻译镜像，准备 BabelDOC 模型和字体。首次下载需要网络和磁盘空间。测试脚本会在容器内生成五页 PDF，并启动模拟翻译服务，检查分批处理、断点恢复和离线合并。

```sh
docker build --target translation-test -t yureader-translate:test - < Tests/Dockerfile
docker run --rm -v "$PWD:/reader:ro" -v yureader-assets:/cache yureader-translate:test python -I -B /reader/Components/resources.py Translate auto models
docker run --rm --network none -v "$PWD:/reader:ro" -v yureader-assets:/cache yureader-translate:test sh /reader/Tests/translation.sh
```

## 更新组件

常规构建使用 Components 中的 Translate.json 和 MinerU.json。清单固定了 wheel 文件名、地址、大小和 SHA-256。安装器完成校验和导入检查后才发布组件。

更新版本时，先在 Docker 中为 CPython 3.12、macOS ARM64 解析依赖，更新对应 .in 文件和组件信息、帮助页及许可声明中的版本信息。更改翻译引擎时同步检查 Tests/Dockerfile。以下命令会查询 PyPI、生成清单并联网检查全部依赖包。

```sh
docker build --target checks -t yureader-checks:local - < Tests/Dockerfile
docker run --rm -v "$PWD/Components:/src" yureader-checks:local python /src/lock.py
docker run --rm -v "$PWD:/reader:ro" yureader-checks:local python -B /reader/Tests/wheels.py
./build.sh
```

离线安装时，在组件管理中导入一份含全部匹配 wheel 的目录。安装缓存位于 `~/Library/Caches/com.xueqiusoft.yureader/Wheels/` 下的 Translate 或 MinerU 目录。不要复制整个应用数据目录。模型和字体需另行准备。

## 帮助维护

更改操作入口、快捷键、任务恢复或数据处理方式时，同步维护 `Resources/help.html` 和 README。运行 `Tests/run.sh` 检查离线搜索和导航，编译后从帮助菜单核对实际操作。

## 阅读稳定性测试

在 macOS 上运行 `bash Tests/soak.sh 7200 目录1 目录2 目录3 目录4`。每个目录准备同一篇论文的 `paper.pdf`、`quick.notes.json` 和 `deep.notes.json`。测试在临时论文库中以原文副本模拟译文，前 200 轮快速切换，此后每 5 秒执行一轮。每轮包含切换论文、阅读模式、解读、跳页、缩放和问答开合。SAMPLE 依次记录运行秒数、轮次、进程常驻字节数、存活原文数、滚动观察者数和时间戳。达到 30 亿字节时触发保护断言。结束前检查译文原子替换和视图卸载。

`Tests/run.sh` 中的故障注入在无外网容器内执行。它只终止测试子进程，并通过回环地址模拟服务恢复，不会中断主机网络或调用线上服务。

## 在 macOS 验证私有运行时

先执行 `./build.sh --app`，再运行 `bash Tests/component-runtime.sh`。测试复制应用资源，使用临时主目录，验证空目录导入失败、安装互斥和异常退出后的暂存清理。测试会运行包内解释器，无需安装系统 Python。临时主目录与实际用户目录的隔离检查失败时，测试会在启动组件前退出。

要验证完整的离线安装，可执行 `bash Tests/component-runtime.sh "$HOME/Library/Caches/com.xueqiusoft.yureader/Wheels"`。需要事先备齐 Translate 和 MinerU 两个子目录中的全部锁定依赖。测试只读取输入目录，另外复制到隔离缓存。组件安装后再次从最终路径执行导入检查。模型与字体下载需另行验证。

线上验收时，在隔离用户目录验证首次启动、取消、基础解析、下载和停止。恢复时记录文件长度、HTTP 区间响应及最终摘要。分别核验安装缓存清理、模型加载、卸载后的论文完整性。卸载会移到废纸篓，测试时不得清空用户的废纸篓。

## 产品验收

按 [产品验收与发布条件](TESTING.md) 执行。先运行 `./build.sh --app`，再运行 `./Tests/run.sh`，以便校验包内资源与源文件一致。原生交互测试用 `bash Tests/interaction.sh 目录`，使用与连续阅读测试相同的三个输入文件，选择至少十页的外文论文、至少四节速读和六节精读。可设置 TEST_TRANSLATION 为同一论文已有译文的绝对路径，检查页数和独立导出。不指定时以原文副本模拟译文。损坏与恢复只操作临时库，不访问线上模型。不要将临时签名应用作为正式安装包分发。

## 离线元数据验收

先准备 Node.js 以便对首次快照评分，运行 `bash Tests/metadata.sh 样本目录`。目录内放置 PDF 和 UTF-8 编码的 `manifest.json`，数组每项包含相对路径 `file`、原文件 SHA-256 十六进制小写值 `hash`、页数 `n`、布尔值 `scan`、标准题名 `title` 和首页明确标示的 `arxiv`、`doi`。没有标示时标识符填空字符串。使用互不重复的样本，预先按[元数据验收规则](ACCEPTANCE.md#metadata)固定清单。脚本以两个禁止 IP 联网的原生进程运行，使用临时目录，不安装组件。第一次测量批量导入并保存原始提取快照，第二次检查重启、人工值保护、去重和损坏文件。测试结束删除临时库。

## 论文信息交互

运行 `bash Tests/info.sh 样本目录`，输入要求同元数据验收。使用独立剪贴板和临时论文库，在两个断网进程内逐篇验证编辑、重启、去重、分组搜索、原文校验和链接目标。窗口尺寸检查使用原生 SwiftUI 容器，系统快捷键、窗口焦点与主题外观需另外检查。此流程不打开外部网页。

## 论文库回归

按[论文库验收标准](ACCEPTANCE.md#library)准备同一组 30 篇论文，用 bash Tests/library.sh 样本目录 运行断网临时库测试。先验证逐篇切换、恢复、排序和删除，再复制元数据创建 500、1000 个目录项，测量加载与 40 次操作的 P95。规模测试不复制 PDF，不含界面绘制。另用原生窗口核验快捷键和显示时间。

在可见的 macOS 桌面执行 `bash Tests/quick-switch.sh 样本目录`。脚本会打开独立的临时应用，切换外观与全屏，逐篇通过 ⌘K 搜索原文件名并回车。测试期间请保持窗口焦点。该脚本只向测试应用发送事件。

## PDF 阅读验收

按[阅读验收规则](ACCEPTANCE.md#pdf)准备原文和译文。运行 `bash Tests/find.sh 样本目录 译文目录` 做本地匹配、定位与性能测试。译文目录按原文件名去掉扩展名建子目录，每份放置 result.mono.pdf 和可选的 alignment.json。使用固定顺序的 30 篇原文与 18 份译文，样本目录格式同元数据验收。100 页压力样本由 Language 和 Planck 的页面组合生成。

在 macOS 前台运行 `bash Tests/find-ui.sh 样本目录 译文目录` 验证原生帮助菜单、帮助与阅读窗口的查找焦点、搜索键盘操作及窗口布局。脚本将打开临时应用并进入全屏，使用独立的资料库，测试期间请勿切换窗口。另按连续阅读流程检查恢复与内存。

设置 SCROLL_ONLY=1 运行相同的 find.sh 命令可单独验证双向滚动、缩放、独立位置与后台译文刷新。

## 许可清单与 RC 回归

构建仅读取仓库中的清单。更改组件锁定文件后，将对应的 wheel 放在同一缓存根目录的 Translate 和 MinerU 两个子目录。以下命令在断网容器内逐项校验 SHA-256、包名、版本及目标平台的基础依赖和 MinerU pipeline 约束，不安装依赖。成功后检查清单差异、完整上游版权和许可文本，并更新组件声明。不要把元数据摘要当作发行授权。

```sh
cache="$HOME/Library/Caches/com.xueqiusoft.yureader/Wheels"
docker run --rm --network none -v "$PWD/Tools:/reader/Tools:ro" -v "$PWD/Components:/reader/Components:ro" -v "$cache:/wheels:ro" yureader-checks:local python -IB /reader/Tools/license_inventory.py /wheels > Resources/Dependencies.tsv.tmp &&
    mv Resources/Dependencies.tsv.tmp Resources/Dependencies.tsv
```

- `bash Tests/transport.sh` 使用本地 Node.js 和临时密钥，验证模型端点、存储权限与重定向。不会发起付费请求。
- `bash Tests/release-window.sh /绝对路径/论文.pdf` 使用原生窗口和隔离库测试七个设置页面、新建分组、论文库搜索和翻译进度。可用 TEST_CAPTURE 指定截图目录。测试会短暂打开窗口，切换深浅色并重建工具栏。
- `bash Tests/release.sh` 在临时目录模拟发布流程，检查测试渠道、拒绝和成功分支。不会签名或上传。
- `bash Tests/backup.sh 样本目录` 验证备份导入和损坏保护。每个子目录包含 paper.pdf、quick.notes.json 和 deep.notes.json。可提供对应的 zh.pdf，否则以原文副本模拟译文。

## 官网本地预览

运行 `bash Tools/prepare-site.sh`，打开输出目录的 index.html。此目录可作为独立静态站点根目录，含域名文件、截图、许可及版本索引。源码目录 Website 依赖构建时复制的共享文件。发布前同步核对隐私页和应用内说明。域名为 yureader.xueqiusoft.com，当前不提供下载。构建不修改 DNS 或远程仓库。

## 官方组件锁定

以 macOS 14 arm64、CPython 3.12 为目标，分别解析 `pdf2zh-next==2.10.2` 与 `mineru[pipeline]==3.0.9`。使用官方 wheel 和原始依赖声明，保留已验证且满足约束的间接依赖。更新锁后用两个隔离运行时分别执行 `-IB -m pip check`，并用 `Tools/license_inventory.py` 检查目标平台和 pipeline 附加依赖。重新生成依赖与源码索引，核对模型清单后再编译。

翻译引擎限制 BabelDOC 低于 0.8。解析组件沿用 AGPL 版本线，3.1 起采用单独的 MinerU 许可。4.4.6 还需要仅提供源码包的 jieba，并更换了解析接口。更换许可、引入源码构建或改变运行方式须单独审查。

## 复核内置运行时声明

使用 [SourceArchives.tsv](SourceArchives.tsv) 中的 14 个 rt-*.tarball 原始归档，向脚本传入其所在目录。脚本按清单核对 SHA-256 后输出上游声明，可离线复核。常规构建直接读取已提交的补充文本。更新运行时应同步复查实际链接库、上游构建版本和声明清单。

```bash
notice_file=$(mktemp)
bash Tools/runtime-notices.sh "$archive_dir" > "$notice_file"
cmp Resources/RuntimeLicenses.txt "$notice_file"
```
