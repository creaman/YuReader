# 柚读 YuReader

**1.0.0 · Build 101**　 Apple Silicon · macOS 14+ · AGPL-3.0-only

[官网](https://yureader.xueqiusoft.com/) · [English](README.en.md) · [使用指南](Docs/GUIDE.md) · [构建](Docs/BUILD.md) · [隐私](Docs/PRIVACY.md) · [第三方许可](Docs/THIRD_PARTY.md)

一款面向 Apple Silicon Mac 的论文阅读器。先看论文在解决什么问题，再对照译文读原文。遇到存疑的结论，可以从解读或对话中的引用回到 PDF。

## 获取柚读

从 [GitHub Releases](https://github.com/creaman/YuReader/releases/latest) 下载 `YuReader.dmg` 和校验文件。退出柚读，打开镜像，将柚读拖入「应用程序」。在「关于柚读」确认构建号。

Build 99 和 100 用户请手动下载。此次沿用 v1.0.0 标签，应用内检查更新可能显示已是最新版。请先完成后台任务，备份论文库并准备好自己的 API 密钥。旧版模型设置不迁移，升级后请重新添加服务、分配模型并核对自动建库等偏好。无需删除论文库。

![柚读原中对照，自制双语示例](Docs/images/reading.png)

## 开始阅读

1. 将 PDF 拖进论文库。用 ⌘K 换论文，⌘F 查找文内文字。选中文字即可高亮或添加备注。阅读和批注可离线使用。
2. 需要 AI 时，按 ⌘, 打开设置。在「模型服务」添加 OpenAI、阿里云百炼、DeepSeek 或自定义兼容服务，核对地址并填写自己的密钥，在「模型分配」选择、测试并保存所需模型。服务商可能按用量收费。
3. 在「解读」中选择速读或精读。选中一段原文向 SideChat 提问，点击引用核对出处。要限制检索范围，请选「仅当前论文」。
4. 需要译文时点击「翻译」，按提示安装组件。完成后切换中文或原中对照。扫描件可按需安装高级文档解析。

开启在线功能可能将论文内容、图片、问题或上下文发送到选定服务。敏感文档请先核对服务条款和自动建库设置。译文与回答可能遗漏条件，公式、数值和引用请回看原文。

## 从源码构建

要求 macOS 14 或更高版本、Apple Silicon 和 Xcode 命令行工具。已有源码时，在项目根目录从第三行开始执行。

```sh
git clone https://github.com/creaman/YuReader.git
cd YuReader
./build.sh --app
open build/1.0.0/YuReader.app
```

本地构建使用临时签名。首次构建会下载并校验私有运行时归档。无需安装系统 Python 或 Docker。操作真实论文库前请先从设置备份，备份不含 API 密钥。

## 项目

[问题反馈](https://github.com/creaman/YuReader/issues) · [变更记录](CHANGELOG.md) · [提交问题或贡献](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [验收](Docs/TESTING.md)

自有代码、图标、文档、网站和自制截图归 Hangzhou Xueyou Technology Co., Ltd. 所有，作者为 Creaman Xu，使用 [AGPL-3.0-only](LICENSE) 发布。第三方依赖、字体及模型分别适用其自身条款。[发行检查](Docs/DISTRIBUTION.md)列出了正式分发前的检查项。

隐私请求 · [privacy@xueqiusoft.com](mailto:privacy@xueqiusoft.com)
