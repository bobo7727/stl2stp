# GitHub → Codemagic → TestFlight

Codemagic 额度用完时改用 GitHub Actions，见 [github-release.md](github-release.md)。

源码仓库：https://github.com/bobo7727/stl2stp 。仓库根的 codemagic.yaml 包含的工作流都需手动启动，项目工作目录固定为 mobile/app。

| 工作流 | 用途 | Apple 发布凭据 |
| --- | --- | --- |
| ios-simulator | Mac 上编译真实 OCCT/C++ 核心、运行 Flutter 分析及测试、生成 arm64 模拟器 App ZIP | 不需要签名 |
| ios-testflight | 签名 Release IPA，验证原生 C API 符号后上传 App Store Connect/TestFlight | 需要下述配置 |
| ios-store-screenshots | 一次跑完 RunnerTests 和全部商店、内购审核截图（见第 7 节） | 不需要签名 |

两者都固定 Flutter 3.38.7、最低 iOS 15.0，并将 Xcode 固定为 26.6（此前成功构建实际使用的版本，不再跟随 latest），同时输出实际 `xcodebuild` 版本。首次会从固定 URL 下载并校验 OCCT 8.0.1，再为 iPhone 和模拟器构建。只缓存下载包/pub 缓存，不缓存可能与 Xcode/架构不匹配的原生 build。工作流没有自动 push 触发器，先手动验证。

`ios-simulator` 和 `ios-store-screenshots` 的模拟器固定为 iOS 26.2（`SIM_IOS`），因为 StoreKit 测试在 26.5 模拟器上无法运行。Xcode 26.6 镜像只预装 26.5，所以第一步会先下载 26.2；下载不到就在编译 OCCT 之前停止。这一步还没有在 Codemagic 上跑过。

`Runner/Info.plist` 设置 `ITSAppUsesNonExemptEncryption` 为 false，声明不使用非豁免加密。`Runner/PrivacyInfo.xcprivacy` 声明不追踪、不收集数据，并声明 UserDefaults（CA92.1）以及沙盒内文件大小/是否存在所使用的文件时间戳 API（C617.1）。营销版本保持 1.0.0；build number 的取法见第 4 节。

## 1. 连接 GitHub 仓库

在 Codemagic 用自己的账号登录，添加 GitHub 应用并授权访问 bobo7727/stl2stp。选择 master 和仓库根的 codemagic.yaml。GitHub 私有仓库需要给 Codemagic GitHub 集成相应访问权限；本地的个人 SSH 私钥不需要上传给 Codemagic。

先启动 ios-simulator，确认 Mac 工具链、插件和原生链接真正通过，再启动发布工作流。模拟器 ZIP 不是可安装到 iPhone 的签名 IPA。

## 2. 准备 App Store Connect

在 Apple Developer/App Store Connect 中确认 Bundle ID 为 `com.stl2stp.stl2stpApp`，并创建对应的 App 记录。如果使用自己的 Bundle ID，先同步修改 Xcode Runner 配置和 codemagic.yaml 中的 bundle_identifier。

创建专用于 CI 的 App Store Connect API Key，按官方要求给予 App Manager 权限。在 Codemagic 的 Apple Developer Portal/App Store Connect 集成中保存 Issuer ID、Key ID 和 .p8，集成名称填写：

```text
stl2stp-app-store-connect
```

这些私密值只配置在 Codemagic，不写 YAML、不提交 Git、不发到聊天。要求和流程见 [Codemagic 发布文档](https://docs.codemagic.io/yaml-publishing/app-store-connect/)。

## 3. 配置签名身份

在 Codemagic Team settings → codemagic.yaml settings → Code signing identities 中准备匹配 Bundle ID 的 Apple Distribution 证书及 App Store provisioning profile，可通过已连接的 Apple 集成获取/生成，再确认身份可用。YAML 的 ios_signing 按 app_store 类型和 Bundle ID 取这些身份；仅在 YAML 写 bundle_identifier 不代表证书已经准备好。参见 [官方签名说明](https://docs.codemagic.io/yaml-code-signing/signing-ios/)。

ios-testflight 不需要额外的变量组。不要将 Apple API 私钥明文放进这个仓库。

## 4. 执行 TestFlight 工作流

选择 master 的最新提交，手动启动 ios-testflight。它会先运行符号回归与 Flutter 测试，然后构建真实核心、安装 Pods、应用签名配置，最后生成 IPA。

build number 取以下三者的最大值：Codemagic 的 `PROJECT_BUILD_NUMBER` + 100（`BUILD_NUMBER_OFFSET`）、App Store Connect 已有的最高构建号 + 1、`pubspec.yaml` 的 `+N` + 2（GitHub 会用 N 和 N+1）。GitHub Actions 也会上传（见 [github-release.md](github-release.md)），这样切回 Codemagic 时不会重用它的号；第一步在长时间编译前查 ASC，查不到就停止，最终的号打印在日志里。偏移量不要调低；换账号时要调高。Codemagic 用过号之后，下次走 GitHub 要先把 `+N` 提到它之上（GitHub 预检会拦）。

发布前会对归档中的 Runner 执行实际符号检查，确认包含全部 C API（包括 stl2stp_weld_vertices），避免 App 因缺少真实核心符号而退回演示模式。测试失败、依赖构建失败或符号缺失都会停止工作流。

Codemagic 成功上传 IPA 到 App Store Connect，但不调用 TestFlight 外部测试审核（`submit_to_testflight: false`，避免 POST `/v1/betaAppReviewSubmissions`），也不提交 App Store（`submit_to_app_store: false`）。当前只做内部 TestFlight：上传后在 App Store Connect 等待 Apple 处理完成，再把构建分配给内部测试人员。正式 App Store 审核在功能、商店资料及真机验收就绪后进行。上传成功不等于 Apple 已完成处理或发布。

## 5. 首次构建遇到问题

从失败步骤查看日志；原生库生成在 mobile/app/ios/Stl2StpCore，生成的 xcconfig 已被 Runner 的 Debug/Release 配置包含。证书/描述文件/商店应用不匹配时修正 Codemagic 和 Apple 账号配置。不要为了通过构建开启 DemoEngine 或忽略失败的测试。

如果出现整组 `Undefined symbol: _stl2stp_*`，检查本次构建是否选择了 master 的最新提交。原生构建脚本现在会用 `xcrun nm` 对每个 SDK、每个请求架构检查全部 C API，缺失时在创建 XCFramework 前失败，并显示对应库、架构和缺失函数。验证通过只证明库中有定义；仍需后面的 Xcode 链接和 Runner 导出检查通过。

生成的配置直接按 SDK 指定 `libStl2StpCore.a`，并保留 Dart 动态查找所需的 `-u` 参数。设置 `ENABLE_DEBUG_DYLIB = NO`，使 Debug 与 Release 都把核心符号保留在 Runner 主程序中，与最终二进制检查一致。新版 Xcode 默认可能把 Debug 代码放入单独的 dylib，参见 [Apple 的构建产物布局说明](https://developer.apple.com/documentation/xcode/understanding-build-product-layout-changes)。若仍然链接失败，提供原生步骤中的两个库符号检查结果及 Xcode 完整链接日志，以区分库内容、架构与链接设置问题。

如果完整日志包含 `found architecture 'arm64', required architecture 'x86_64'`，说明 Xcode 正在尝试链接静态库没有提供的切片；接口虽然存在，也会因整个库被忽略而报出整组未定义符号。Flutter 的 `flutter build ios --simulator` 使用通用模拟器目标，不能仅依赖 Debug 的 `ONLY_ACTIVE_ARCH = YES`；[Apple 说明该设置在通用目标下会被忽略](https://developer.apple.com/documentation/xcode/build-settings-reference)。生成脚本现在把 Runner 的 `ARCHS[sdk=iphonesimulator*]` 设置为实际 `SIM_ARCHS` 列表：CI 的 `arm64` 只构建 arm64 Runner，手动选择 `arm64;x86_64` 时则生成双架构配置。修改切片范围后必须重新运行原生构建脚本。

本配置需在真实 Codemagic Mac 上运行后才能确认 iOS 构建通过。WSL 的脚本/单元验证不代替 Swift、CocoaPods、签名、设备和 TestFlight 验证。

参考：[Flutter 工作流](https://docs.codemagic.io/yaml-quick-start/building-a-flutter-app/)、[YAML 工作目录与校验](https://docs.codemagic.io/yaml-basic-configuration/yaml-getting-started/)。

## 6. 转换回归：GitHub Actions，而不是每次 Codemagic

每次 pull request 和 `master` 推送由仓库里的 GitHub Actions 工作流 `.github/workflows/core-regression.yml` 在 Linux 上完成。它缓存 OCCT 8.0.1 安装前缀（缓存未命中时用 `tools/bootstrap-occt.sh` 构建），再配置 `mobile/core` 并运行完整 `ctest`，其中包括 `stl2stp.regression`。公开仓库使用 GitHub 托管 runner，不另加付费服务。夹具、期望和耗时说明见 `mobile/core/tests/fixtures/README.md`。

Codemagic 保持免费额度：`ios-simulator` 和 `ios-testflight` **没有**加上 Flutter `integration_test`。模拟器上的真实 `FfiEngine` 回归是单独的工作流 `ios-fixture-regression`。它的 YAML 没有 `triggering`，因此 push 和 pull request 都不会启动它，只能在 Codemagic 界面里手动开。那一次会编译模拟器核心（这是 macOS 分钟的大头），再跑 `integration_test/fixture_regression_test.dart`：确认引擎不是 `DemoEngine`，用几个已提交的 STL 夹具走 FFI 转 STEP/IGES，并用 `stl2stp_read_step` 回读 STEP。日常不要为了看转换结果去跑它；Linux ctest 已经覆盖同一批夹具的 OCCT 回读。

## 7. RunnerTests 和商店截图：一次手动运行

`ios-store-screenshots` 同样没有 `triggering`，只能手动开，不签名、不上传。它只编译模拟器用的核心（`SIM_ONLY=1`，省掉设备版 OCCT），App 只编译一次，然后跑 RunnerTests、iPhone 截图（1320×2868，含两张内购审核图）和 iPad 截图（2064×2752）。图片和日志都在 Artifacts 里；某一页失败时整个运行会标红，但已拍到的图仍会保留。

页面由 `integration_test/store_screenshots_test.dart` 驱动，走真实 `FfiEngine` 和真实页面；价格来自 `ios/RunnerTests/Products.storekit`（StoreKitTest），改价时要同步改这个文件。流程和目录说明见 `mobile/app/tool/ios/store_screenshots.sh`。
