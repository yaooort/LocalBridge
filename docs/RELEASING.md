# LocalBridge 分发指南

[返回 README](../README.md) · [English README](../README.en.md)

日常开发运行 `./Scripts/build.sh` 即可。下面的流程供维护者使用，包含向 Apple 提交公证的步骤。请在独立的干净工作目录中操作，打包脚本会重写 `dist/` 下的同名产物。

## 1. 检查版本与签名

需要完整的 Xcode、Python 3、已在 Xcode 登录的开发者账号和相应的 Developer ID Application 证书。先在 [Info.plist](../Resources/Info.plist) 中确认版本号及构建号，在本机设置 `TEAM_ID` 与 `SIGNING_IDENTITY` 环境变量。后者应为钥匙串里的完整证书名称。

在项目根目录的同一个终端会话中运行以下命令，每一步成功后再继续。

```bash
swift test
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
ARCHIVE=".build/LocalBridge-$VERSION.xcarchive"

SIGNING_IDENTITY="${SIGNING_IDENTITY:?Set SIGNING_IDENTITY}" ./Scripts/build.sh
python3 Scripts/prepare-xcode-archive.py \
  --team-id "${TEAM_ID:?Set TEAM_ID}" \
  --signing-identity "$SIGNING_IDENTITY"
```

归档工具会核对证书团队、运行时加固和时间戳，并拒绝覆盖已有的同版本归档。归档和导出配置保存在 `.build/` 中。

## 2. 提交公证并导出应用

下面的命令会通过 Xcode 向 Apple 提交归档。

```bash
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist .build/LocalBridge-NotarizationExport.plist \
  -exportPath .build/xcode-notarization-export
```

等公证通过后再导出已附带公证票据的应用。

```bash
xcodebuild -exportNotarizedApp \
  -archivePath "$ARCHIVE" \
  -exportPath .build/notarized-export
ditto .build/notarized-export/LocalBridge.app dist/LocalBridge.app
```

## 3. 打包与验证

`SKIP_BUILD=1` 保留刚导出的应用，避免重新构建覆盖签名和票据。签名和公证应用于镜像内的应用，DMG 本身为未签名的只读容器。

```bash
SKIP_BUILD=1 ./Scripts/package-dmg.sh
DMG="LocalBridge-$VERSION-universal.dmg"
(cd dist && shasum -a 256 -c "$DMG.sha256")
python3 Scripts/verify-dmg.py "dist/$DMG"
```

验证脚本会挂载镜像，检查主程序和认证助手的两种架构、签名及最低系统版本，验证应用公证票据和分发策略，再启动独立配置的界面和临时认证测试。报告和截图保存在本地 `verification/` 目录。

请在实际运行的机器上分别记录 Intel 和 Apple Silicon 的测试结果。当前验证脚本中的硬件描述沿用 Intel 测试环境，双架构检查只能确认二进制包含对应架构。

如需分发，使用同一次打包产生的 `.dmg` 和 `.dmg.sha256`。保留归档和公证记录，避免将签名材料、开发者配置或本地验证报告加入 Git。
