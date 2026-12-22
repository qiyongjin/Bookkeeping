# 小戚记

Flutter 本地账本 · Android / iOS

收支、转账、分组账户、定时模板、年度财报。

「我的」可管理账户和分类。

「我的 → 意见反馈」支持文字与图片。反馈记录仅存本机，不随账本备份。

上传需设置 GitHub Actions 变量 `FEEDBACK_URL` 并重新打包。本地用 `--dart-define=FEEDBACK_URL=https://example.com/feedback`。

接口用 HTTPS POST multipart/form-data。字段为 `id`、`type`（question/request/feature/bug）、`description`、`created_at`（UTC）、`images`（可重复，最多 6 张，每张 5 MB）。按 id 去重，成功返回 2xx。

「我的 → 本地迁移」可加密备份全部账本。请记住密码，无法找回。

恢复 `.qi` 或旧版 `.qingji` 会替换全部账本。导入旧版 JSON 只替换当前账本。

票据图片单独保存，随账本备份。新版备份需用 0.2.12 或更高版本恢复。

定时仅记账，重开自动补记。中国大陆日历支持 2026–2027 年。

运行 `flutter run`。测试 `flutter test`。
