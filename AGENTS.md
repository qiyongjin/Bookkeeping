# 开发约定

- 文档、文案用短句。几个字说清就停。
- 只做当前需求。优先复用，少加依赖。
- 界面跟 Figma，颜色用 `lib/theme.dart`。
- 金额存分。保留历史账，防止重复入账。
- 提交前跑 `flutter analyze`、`flutter test`。
- Android 预览包固定包名，递增版本号。用 `scripts/sign-preview.ps1` 本机签名，勿换密钥。
