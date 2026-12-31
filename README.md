![Hana Banner](Assets/Banner.png)

# 🌸 Hana

Hana 是一款第三方 Hanime1 客户端，面向 iOS、iPadOS、macOS。

## 技术栈

- SwiftUI
- SwiftData
- AVKit
- SwiftSoup
- Nuke

## 许可证

Hana 采用 GNU Affero General Public License v3.0 or later 发布。完整许可证见 [LICENSE](LICENSE)。

Copyright 2026-present Kanscape and contributors.

本项目使用 Swift 编写。部分搜索选项资源、HKeyframes 资源和部分测试样例来自 Han1meViewer，并按 Apache License 2.0 保留原始版权声明和许可证文本。第三方依赖与资源来源见 [NOTICE](NOTICE) 和 [LICENSES](LICENSES)。

## 运行项目

1. 使用 Xcode 打开 `Hana.xcodeproj`
2. 选择 `Hana` scheme
3. 选择运行目标，例如 iPhone Simulator 或 My Mac
4. 直接 Build / Run

也可以使用命令行构建：

```bash
xcodebuild -project Hana.xcodeproj -scheme Hana -destination 'generic/platform=iOS Simulator' build
xcodebuild -project Hana.xcodeproj -scheme Hana -destination 'platform=macOS' build
```

## 免责声明

本项目与 Hanime1 无关联，不提供或托管任何内容。使用时应遵守目标站点的服务条款、当地法律法规和内容访问限制。
