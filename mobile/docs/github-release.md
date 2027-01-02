# GitHub Actions → TestFlight

[ios-testflight.yml](../../.github/workflows/ios-testflight.yml) 替代 Codemagic 的 `ios-testflight`。只上传，不提交任何审核。
**本仓库是公开的**：日志任何人可看，所以这条流程不上传任何 artifact（IPA、dSYM、日志都不传）。

## 一次性设置（仓库管理员，三项都必须在第一次推 tag 之前完成）

1. **必须**：Settings → Environments → 新建 `appstore`。Deployment branches and tags 选 **Selected branches and tags**，只添加一条 **tag** 规则 `ios-testflight/*`（不要添加任何分支）。
2. **必须**：在这个 environment 里（不是仓库级 secrets）添加：

| 名字 | 内容 |
| --- | --- |
| `IOS_DIST_P12_BASE64` | Apple Distribution 证书和私钥（`.p12`，base64） |
| `IOS_DIST_P12_PASSWORD` | 该 `.p12` 的密码 |
| `IOS_PROFILE_BASE64` | `com.stl2stp.stl2stpApp` 的 App Store 描述文件（base64） |
| `ASC_API_KEY_P8_BASE64` | App Store Connect API 密钥 `.p8`（base64） |
| `ASC_API_KEY_ID` | 该密钥的 Key ID（首尾不能有空格或换行） |
| `ASC_API_ISSUER_ID` | Issuer ID（同上） |

用 `gh secret set <名字> --env appstore`，值从标准输入读，不写在命令行里。

3. **必须**：Settings → Rules → Rulesets 新建 tag ruleset，目标 `ios-testflight/*`，限制创建、更新和删除，只有发版负责人可绕过。能推 tag 的人能改 workflow，因而能用到这些 secrets。

没有 environment 时，首次运行会自动建一个不设限的 `appstore`，所以顺序不能反。

## 发版

1. `mobile/app/pubspec.yaml` 的 `version: 1.1.0+N`：N 就是构建号，必须大于 App Store Connect 里已有的最大值（已上传 105）。
2. 打 tag 并推送：`git tag <tag> <提交> && git push origin <tag>`。同一个提交可以打两个，由 tag 决定打哪种包：

| tag | 构建号 | 测试信息页 | 用途 |
| --- | --- | --- | --- |
| `ios-testflight/1.1.0-N-test` | N | 有（`STL2STP_TEST_INFO=true`） | 只在 TestFlight 里测试，不要提交审核 |
| `ios-testflight/1.1.0-<N+1>`，没打测试版时也可以用 N | N+1 或 N | 没有（默认） | 正式版 |

   先推测试版，上传成功后再推正式版：构建号必须比 App Store Connect 里的大。其他写法（拼错、号码不对）在第一步就停止。
   打包后会检查编译好的代码里有没有测试信息页，和 tag 不符就不上传。
   修改后重新打包，先把 `+N` 提到已上传的最大号之上。
3. 文件进入默认分支后，也可以在 Actions 页 Run workflow，但 **Use workflow from 必须选这类 tag**。

两个 Linux job 依次跑：先 Dart 分析和测试（无密钥），通过后才做密钥、证书、描述文件、构建号预检；都通过才开 macOS job。macOS job 每次从源码编译 OCCT，不用缓存。上传时遇到 Apple 的 5xx 或超时，用同一个 IPA 重试，最多 3 次，每次间隔 1 分钟；其他错误直接失败。如果重试后报构建号已被使用，先去 App Store Connect 看这个构建是不是已经传上去了。上传成功后仍要等 Apple 处理。
